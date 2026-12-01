// utils/shift_helper.dart
// Pure shift / cash-up rules for the Z-report, mirroring
// drinks-calculator-backend/utils/shiftMath.js so the screen can hide what the
// server would refuse anyway (the server stays the authority).
//
// A staff member opens a shift with the float in the drawer, closes it with the
// cash they counted, and the backend freezes the report onto the row.

import '../models/shift_model.dart';

class ShiftHelper {
  ShiftHelper._();

  /// The open shifts that are not [currentId] — somebody else's drawer on this shop.
  ///
  /// With no shift of your own, every open shift is somebody else's; in shop mode the
  /// company's single shift IS yours, so the list is empty.
  static List<Shift> otherOpenShifts(List<Shift> history, int? currentId) =>
      history.where((shift) => shift.isOpen && shift.id != currentId).toList();

  /// Should the till ask the one question that decides how many drawers a shop keeps?
  ///
  /// Only when the company has never opened a shift at all and the person can change the
  /// setting: asking later would change a shop that is already counting, and asking a
  /// cashier would offer a lever they cannot pull.
  static bool shouldAskShiftMode({
    required int shiftCount,
    required bool canManage,
  }) =>
      canManage && shiftCount == 0;

  /// i18n key for a shift mode (`shop` | `per_staff`).
  static String modeLabelKey(String mode) =>
      mode.trim().toLowerCase() == 'per_staff'
          ? 'shiftModePerStaff'
          : 'shiftModeShop';

  /// The float to suggest when a shift is opened: what the LAST cash-up counted, since
  /// that is what is physically in the drawer this morning. 0 when there is nothing to
  /// go on — never a made-up number.
  static double suggestedFloat(List<Shift> history) {
    for (final shift in history) {
      if (shift.isOpen) continue;
      final counted = shift.cashCounted;
      if (counted != null && counted >= 0) return money(counted);
    }
    return 0;
  }

  /// The pots a shift's money can be in, in the order a cash-up reads them: the
  /// drawer first, then the money already at the phone/bank, then the debt.
  static const List<String> laneOrder = [
    'cash',
    'mtn',
    'orange',
    'card',
    'other',
    'credit',
  ];

  /// i18n key for a lane name. An unknown lane still gets words, never a raw code —
  /// `t()` falls back to the key, which would read like a bug on screen.
  static String laneLabelKey(String lane) {
    switch (lane) {
      case 'cash':
        return 'shiftLaneCash';
      case 'mtn':
        return 'shiftLaneMtn';
      case 'orange':
        return 'shiftLaneOrange';
      case 'card':
        return 'shiftLaneCard';
      case 'credit':
        return 'shiftLaneCredit';
      default:
        return 'shiftLaneOther';
    }
  }

  /// The lanes that actually hold something, in [laneOrder]. A pot nothing went
  /// through is not a line on the report — an absent pot is not a zero to explain.
  static List<String> visibleLanes(Map<String, ShiftLane> lanes) {
    final visible = <String>[];
    for (final lane in laneOrder) {
      final pot = lanes[lane];
      if (pot != null && !pot.isEmpty) visible.add(lane);
    }
    // A lane a newer backend adds is still shown, after the ones we know.
    for (final lane in lanes.keys) {
      if (!laneOrder.contains(lane) && !(lanes[lane]?.isEmpty ?? true)) {
        visible.add(lane);
      }
    }
    return visible;
  }

  /// Two decimals, so float noise never shows up as a variance.
  static double money(double value) => (value * 100).roundToDouble() / 100;

  /// What should be in the drawer: float + cash collected − payouts.
  static double expectedCash({
    required double openingFloat,
    required double collected,
    double payouts = 0,
  }) =>
      money(openingFloat + collected - payouts);

  /// Counted − expected: negative means the till is short.
  static double variance({
    required double counted,
    required double expectedCash,
  }) =>
      money(counted - expectedCash);

  /// True when the drawer matches the expected cash (to the cent).
  static bool balanced(double? variance) =>
      variance != null && variance.abs() < 0.005;

  static bool isShort(double? variance) => variance != null && variance < -0.005;

  static bool isOver(double? variance) => variance != null && variance > 0.005;

  /// Who may close a shift: the staff member who opened it, or any manager
  /// (an Administrator / the owner always may).
  static bool canClose({
    required String? role,
    required int? userId,
    required int? shiftStaffUserId,
    bool isOwner = false,
  }) {
    if (isOwner) return true;
    final r = (role ?? '').trim().toLowerCase();
    if (r == 'manager' || r == 'administrator' || r == 'admin') return true;
    if (userId == null || shiftStaffUserId == null) return false;
    return userId == shiftStaffUserId;
  }

  /// A float or a counted amount is a real, non-negative number.
  static bool isValidAmount(double? value) => value != null && value >= 0;

  /// i18n key for a shift status badge.
  static String statusKey(String? status) =>
      (status ?? '').trim().toLowerCase() == 'closed'
          ? 'shiftStatusClosed'
          : 'shiftStatusOpen';

  /// i18n key describing the variance: balanced, short or over.
  static String varianceKey(double? variance) {
    if (variance == null || balanced(variance)) return 'shiftBalanced';
    return variance < 0 ? 'shiftShort' : 'shiftOver';
  }

  /// "3h 25m" for a closed shift, or the elapsed time while it runs.
  static String durationLabel(DateTime? openedAt, {DateTime? closedAt}) {
    if (openedAt == null) return '-';
    final end = closedAt ?? DateTime.now();
    final minutes = end.difference(openedAt).inMinutes;
    if (minutes < 0) return '-';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    if (hours <= 0) return '${rest}m';
    return '${hours}h ${rest}m';
  }

  /// The shift a new order belongs to: the one open on this device, if any.
  /// (The Z-report covers the shift window, so an order only counts once.)
  static bool coversOrder({
    required DateTime? openedAt,
    DateTime? closedAt,
    required DateTime? orderTime,
  }) {
    if (openedAt == null || orderTime == null) return false;
    if (orderTime.isBefore(openedAt)) return false;
    if (closedAt != null && orderTime.isAfter(closedAt)) return false;
    return true;
  }
}
