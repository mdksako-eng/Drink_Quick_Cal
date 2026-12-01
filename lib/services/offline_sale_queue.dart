// services/offline_sale_queue.dart
// The outbox of a till that could not reach the server.
//
// A cash sale is allowed offline (utils/offline_gate.dart), so it is kept here with its
// OWN time and the reference of the shift it was taken in, and pushed when the
// connection returns. Two rules matter more than the code:
//
//   • nothing is sent twice  — the shift carries a client reference the server treats
//     idempotently, and a sale keeps its own id (its primary key);
//   • nothing disappears silently — a sale the server will never accept is moved to a
//     `rejected` list with its code, instead of being dropped or blocking the queue.
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/offline_queue.dart';
import 'supabase_service.dart';

class OfflineSaleQueue {
  OfflineSaleQueue._();

  static const String ordersKey = 'offline_pending_orders';
  static const String shiftsKey = 'offline_pending_shifts';
  static const String rejectedKey = 'offline_rejected_orders';
  static const String currentShiftKey = 'offline_current_shift';

  /// An unguessable name for a shift this device opens: 32 hex chars from
  /// `Random.secure()`. No new dependency, and it only has to be unique per company —
  /// the server enforces that with a unique index on `(company_id, client_ref)`.
  static String newClientRef() {
    final random = Random.secure();
    return List<int>.generate(16, (_) => random.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static Future<List<Map<String, dynamic>>> _load(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(key) ?? const <String>[];
    final out = <Map<String, dynamic>>[];
    for (final line in raw) {
      try {
        final decoded = jsonDecode(line);
        if (decoded is Map<String, dynamic>) out.add(decoded);
      } catch (_) {
        // A corrupt line is skipped rather than losing the whole queue.
      }
    }
    return out;
  }

  static Future<void> _save(
    String key,
    List<Map<String, dynamic>> items,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(key, items.map((item) => jsonEncode(item)).toList());
  }

  static Future<List<Map<String, dynamic>>> pendingOrders() => _load(ordersKey);

  static Future<List<Map<String, dynamic>>> pendingShifts() => _load(shiftsKey);

  static Future<List<Map<String, dynamic>>> rejectedOrders() =>
      _load(rejectedKey);

  /// How many sales are still only on this phone — what the till shows, and what stops
  /// a cash-up that would freeze a report without them.
  static Future<int> pendingOrderCount() async => (await pendingOrders()).length;

  static Future<void> enqueueOrder(Map<String, dynamic> payload) async {
    final queue = await pendingOrders();
    await _save(ordersKey, OfflineQueue.add(queue, payload));
  }

  static Future<void> enqueueShift(Map<String, dynamic> payload) async {
    final queue = await pendingShifts();
    await _save(shiftsKey, OfflineQueue.add(queue, payload));
  }

  /// Keep the open shift on the device: a cold start with no network still knows which
  /// drawer the next sale belongs to.
  ///
  /// 🏢 The cache is per DEVICE, so it records WHOSE company it belongs to: after a
  /// company switch the previous shop's drawer must not be read as this one's.
  static Future<void> cacheCurrentShift(Map<String, dynamic>? row) async {
    final prefs = await SharedPreferences.getInstance();
    if (row == null) {
      await prefs.remove(currentShiftKey);
      return;
    }
    final withCompany = {
      ...row,
      'company_id': row['company_id'] ?? SupabaseService.currentCompanyId,
    };
    await prefs.setString(currentShiftKey, jsonEncode(withCompany));
  }

  static Future<Map<String, dynamic>?> cachedCurrentShift() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(currentShiftKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      // Another company's drawer: kept (that company may sign in again), never used here.
      final cachedCompany = decoded['company_id'];
      final currentCompany = SupabaseService.currentCompanyId;
      if (cachedCompany != null &&
          currentCompany != null &&
          cachedCompany.toString() != currentCompany.toString()) {
        return null;
      }
      return decoded;
    } catch (_) {
      return null;
    }
  }

  /// Push what is waiting: the SHIFTS first (a sale needs its drawer to exist), then
  /// the sales oldest-first. Returns how many sales are still waiting.
  ///
  /// The queue stops at the first entry that could not be sent, so a sale is never
  /// pushed out of order and a later attempt cannot overtake it.
  static Future<int> flush() async {
    if (!SupabaseService.canUseSupabase) return pendingOrderCount();

    var shifts = await pendingShifts();
    for (final shift in List<Map<String, dynamic>>.of(shifts)) {
      final ref = (shift['clientRef'] ?? shift['client_ref'] ?? '').toString();
      final result = await SupabaseService.openShift(
        openingFloat: (shift['opening_float'] as num?)?.toDouble() ?? 0,
        clientRef: ref,
      );
      if (result.ok) {
        shifts = OfflineQueue.remove(shifts, ref);
        await _save(shiftsKey, shifts);
        await cacheCurrentShift(result.row);
        continue;
      }
      if (result.offline) break; // still no connection: keep everything
      // The server REFUSED this shift (already open, not an active user…). It will
      // never be accepted here, so it leaves the queue — the sales that named it are
      // handled individually below, never silently.
      debugPrint('⚠️ queued shift refused and dropped: ${result.code}');
      shifts = OfflineQueue.remove(shifts, ref);
      await _save(shiftsKey, shifts);
    }

    var orders = await pendingOrders();
    while (orders.isNotEmpty) {
      final head = orders.first;
      final result = await SupabaseService.saveOrder(head);
      if (result.ok) {
        orders = OfflineQueue.remove(orders, OfflineQueue.keyOf(head));
        await _save(ordersKey, orders);
        continue;
      }
      if (result.retryable) break; // no answer / server fault: try again later
      // A permanent refusal: the record is kept, out of the queue's way, so a manager
      // can see what the server would not take instead of the sale vanishing.
      final rejected = await rejectedOrders();
      await _save(rejectedKey, [
        ...rejected.take(19),
        {...head, 'rejected_code': result.code ?? 'unknown'},
      ]);
      debugPrint('⚠️ offline sale rejected and kept: ${result.code}');
      orders = OfflineQueue.remove(orders, OfflineQueue.keyOf(head));
      await _save(ordersKey, orders);
    }
    return orders.length;
  }
}
