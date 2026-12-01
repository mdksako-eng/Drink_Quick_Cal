// providers/shift_provider.dart
import 'package:flutter/foundation.dart';

import '../models/shift_model.dart';
import '../services/offline_sale_queue.dart';
import '../services/supabase_service.dart';
import '../utils/shift_helper.dart';

/// The till session of this device: the shift that is open, its live Z-report
/// and the past shifts.
///
/// STAFF open a shift with the float in the drawer and close it with the cash
/// they counted; a MANAGER may close anyone's (the backend enforces the rule —
/// utils/shiftMath.js — this only surfaces what it decides).
///
/// 🕒 A shift can also be opened with NO network: the money is in the drawer whether or
/// not the server has heard about it, so it is opened locally under a client reference,
/// the sales it takes name that reference, and `services/offline_sale_queue.dart` pushes
/// both when the connection returns. Such a shift cannot be CASHED UP locally — the
/// Z-report is the server's.
class ShiftProvider extends ChangeNotifier {
  Shift? _current;
  ShiftSummary? _summary;
  List<Shift> _history = const [];
  bool _loading = false;
  bool _offline = false;

  /// Why the last close was refused, as an i18n key — null when it closed or was not
  /// attempted. The screen shows this instead of a generic failure.
  String? _closeBlockerKey;

  /// The open shift of the signed-in user, or null when the till is closed.
  Shift? get current => _current;

  /// Live numbers of the current shift (null while no shift is open).
  ShiftSummary? get summary => _summary;

  /// Past shifts, newest first.
  List<Shift> get history => _history;

  bool get loading => _loading;

  /// True when the last load had to give up (offline / not signed in).
  bool get offline => _offline;

  bool get isOpen => _current != null && _current!.isOpen;

  /// The open shift of somebody ELSE on this shop, when this person has none.
  ///
  /// The till shows it, because opening a second drawer into the same box without a
  /// count is how a shortage becomes impossible to explain. In `shop` mode this is
  /// always null: the company's open shift IS this person's shift.
  Shift? get otherOpenShift {
    if (isOpen) return null;
    for (final shift in _history) {
      if (shift.isOpen) return shift;
    }
    return null;
  }

  String? get closeBlockerKey => _closeBlockerKey;

  /// The reference a sale taken now must carry, so it lands in THIS shift when it
  /// syncs. Null when no shift is open.
  String? get currentRef {
    final ref = _current?.clientRef ?? '';
    return ref.isEmpty ? null : ref;
  }

  /// Open shifts that are NOT the drawer this person is selling into.
  ///
  /// A manager sees every ongoing shift of the shop here — and may close any of them,
  /// which the backend already allows (`canCloseShift`); until now the screen had no way
  /// to show or reach them. A cashier sees nothing: in per-staff mode their own shift is
  /// [current], and in shop mode there is only one shift for everybody.
  List<Shift> get otherOpenShifts =>
      ShiftHelper.otherOpenShifts(_history, _current?.id);

  /// The live numbers of ANY shift of this company — what a manager reads before
  /// closing somebody else's drawer.
  Future<ShiftSummary?> summaryFor(int shiftId) => refreshSummary(shiftId);

  /// Closes a shift that is not [current].
  ///
  /// The same cash-up guard as [close]: sales still waiting in this phone's outbox would
  /// be left out of the frozen report, so the close is refused until they land.
  Future<ShiftSummary?> closeOtherShift(
    int shiftId, {
    required double cashCounted,
    double? cashPayouts,
    String? notes,
  }) async {
    _closeBlockerKey = null;
    if (await OfflineSaleQueue.pendingOrderCount() > 0) {
      _closeBlockerKey = 'shiftPendingSales';
      notifyListeners();
      return null;
    }

    final result = await SupabaseService.closeShift(
      shiftId,
      cashCounted: cashCounted,
      cashPayouts: cashPayouts,
      notes: notes,
    );
    if (result == null) return null;

    final summaryRow = result['summary'];
    final frozen = summaryRow is Map
        ? ShiftSummary.fromJson(Map<String, dynamic>.from(summaryRow))
        : null;

    await load();
    return frozen;
  }

  /// Forget the drawer of the session that just ended — a logout, another user, or
  /// another COMPANY on the same device.
  ///
  /// THE BUG THIS EXISTS FOR: the provider is app-lifetime, so after a sign-out the
  /// previous person's per-staff shift (or the previous company's shop shift) kept
  /// showing on the till until the shift screen happened to reload it. The plan provider
  /// already follows the session the same way.
  void reset() {
    if (_current == null && _history.isEmpty && _summary == null) return;
    _current = null;
    _summary = null;
    _history = const [];
    _closeBlockerKey = null;
    notifyListeners();
  }

  /// Loads the current shift + history, then the live Z-report of the shift.
  Future<void> load() async {
    if (_loading) return;
    _loading = true;
    notifyListeners();

    final currentRow = await SupabaseService.getCurrentShift();
    final historyRows = await SupabaseService.getShifts();

    _offline = historyRows == null;
    if (historyRows != null) {
      _history = historyRows.map(Shift.fromJson).toList();
    }

    if (currentRow != null) {
      _current = Shift.fromJson(currentRow);
      // Remember the drawer on the device: a cold start with no network still knows
      // which shift the next sale belongs to.
      await OfflineSaleQueue.cacheCurrentShift(currentRow);
    } else {
      _current = null;
      final cached = await OfflineSaleQueue.cachedCurrentShift();
      if (cached != null) {
        final local = Shift.fromJson(cached);
        // A shift the server has never seen stays (it was opened offline). One the
        // server knew and no longer has open was closed elsewhere, so it is dropped.
        if (local.isLocal) {
          _current = local;
        } else {
          await OfflineSaleQueue.cacheCurrentShift(null);
        }
      }
    }

    _summary = _current == null ? null : await refreshSummary(_current!.id);

    _loading = false;
    notifyListeners();
  }

  /// The live Z-report of a shift (preview before closing, or the frozen one).
  /// A local shift (opened offline) has none until it reaches the server.
  Future<ShiftSummary?> refreshSummary(int shiftId) async {
    if (shiftId <= 0) return null;
    final row = await SupabaseService.getShiftSummary(shiftId);
    return row == null ? null : ShiftSummary.fromJson(row);
  }

  /// Opens a shift with [openingFloat].
  ///
  /// Returns false only when the SERVER refused (e.g. a shift is already open). With no
  /// answer the shift is opened locally and pushed later — the shop keeps selling.
  Future<bool> open({required double openingFloat}) async {
    _closeBlockerKey = null;
    final ref = OfflineSaleQueue.newClientRef();
    final result = await SupabaseService.openShift(
      openingFloat: openingFloat,
      clientRef: ref,
    );

    if (result.ok) {
      await OfflineSaleQueue.cacheCurrentShift(result.row);
      _current = Shift.fromJson(result.row!);
      await load();
      return true;
    }

    if (!result.offline) {
      // The server said NO (already open, not your staff member…). A local drawer here
      // would be a phantom shift, so the refusal stands.
      _current = null;
      notifyListeners();
      return false;
    }

    // 📴 No answer: open the drawer on the device, named by its client reference, and
    // let the outbox push it. The sales taken now carry that reference, so they land in
    // this shift when the queue drains.
    final local = Shift(
      id: -DateTime.now().millisecondsSinceEpoch,
      staffName: '',
      status: 'open',
      openingFloat: openingFloat,
      openedAt: DateTime.now(),
      clientRef: ref,
    );
    await OfflineSaleQueue.enqueueShift({
      'clientRef': ref,
      'opening_float': openingFloat,
    });
    await OfflineSaleQueue.cacheCurrentShift(local.toJson());
    _current = local;
    _summary = null;
    notifyListeners();
    return true;
  }

  /// Closes the current shift and returns its frozen Z-report, or null when the
  /// server refused (already closed, not your shift, offline…).
  Future<ShiftSummary?> close({
    required double cashCounted,
    double? cashPayouts,
    String? notes,
  }) async {
    _closeBlockerKey = null;
    final shift = _current;
    if (shift == null) return null;

    // 🕒 Two things would make the cash-up dishonest, and both are refused here:
    //   • a shift the server has never seen (opened offline) — the Z-report is the
    //     server's, and there is nothing to reconcile a local one against;
    //   • sales still waiting in the outbox — freezing the report now would leave them
    //     out of it for ever.
    if (shift.isLocal) {
      _closeBlockerKey = 'shiftOfflineCashUp';
      notifyListeners();
      return null;
    }
    if (await OfflineSaleQueue.pendingOrderCount() > 0) {
      _closeBlockerKey = 'shiftPendingSales';
      notifyListeners();
      return null;
    }

    final result = await SupabaseService.closeShift(
      shift.id,
      cashCounted: cashCounted,
      cashPayouts: cashPayouts,
      notes: notes,
    );
    if (result == null) return null;

    final summaryRow = result['summary'];
    final frozen = summaryRow is Map
        ? ShiftSummary.fromJson(Map<String, dynamic>.from(summaryRow))
        : null;

    await OfflineSaleQueue.cacheCurrentShift(null);
    // Re-read the state: the current shift is now closed, so the next load
    // returns no open shift and the closed one lands in the history.
    await load();
    return frozen;
  }
}
