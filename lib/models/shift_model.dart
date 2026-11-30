// models/shift_model.dart
// One shift (a till session) and its Z-report.
//
// A shift belongs to the staff member who opened it; only one may be open per
// person. The report is computed by the backend from the orders inside the shift
// window and frozen onto the row when it closes, so a printed report never
// changes. The app-side mirror of those rules is utils/shift_helper.dart.
//
// Postgres NUMERIC columns come back as strings ("5000.00") through the backend,
// so every number is parsed tolerantly.

double? _asDouble(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString().trim());
}

int _asInt(Object? value) {
  if (value == null) return 0;
  if (value is int) return value;
  return int.tryParse(value.toString().trim()) ?? 0;
}

Map<String, double> _asMoneyMap(Object? value) {
  final out = <String, double>{};
  if (value is Map) {
    value.forEach((key, amount) {
      final parsed = _asDouble(amount);
      if (parsed != null) out['$key'] = parsed;
    });
  }
  return out;
}

class Shift {
  final int id;
  final int staffUserId;
  final String staffName;

  /// open | closed
  final String status;
  final double openingFloat;
  final double cashPayouts;
  final double? cashCounted;
  final double? cashExpected;
  final double? variance;
  final int orderCount;
  final double totalSales;
  final double collected;
  final double onCredit;
  final Map<String, double> paymentBreakdown;
  final String notes;
  final DateTime? openedAt;
  final DateTime? closedAt;

  /// The till's own name for this shift (backend `client_ref`). A sale taken offline
  /// points at this reference, never at a database id.
  final String clientRef;

  const Shift({
    required this.id,
    this.staffUserId = 0,
    this.staffName = '',
    this.status = 'open',
    this.openingFloat = 0,
    this.cashPayouts = 0,
    this.cashCounted,
    this.cashExpected,
    this.variance,
    this.orderCount = 0,
    this.totalSales = 0,
    this.collected = 0,
    this.onCredit = 0,
    this.paymentBreakdown = const {},
    this.notes = '',
    this.openedAt,
    this.closedAt,
    this.clientRef = '',
  });

  bool get isOpen => status == 'open';

  /// Opened on this device while the server could not be reached: the drawer is real,
  /// the row is not there yet. A local shift cannot be cashed up — the Z-report is the
  /// server's — so `close` refuses until the queue has pushed it.
  bool get isLocal => id <= 0;

  factory Shift.fromJson(Map<String, dynamic> json) => Shift(
        id: _asInt(json['id']),
        staffUserId: _asInt(json['staff_user_id']),
        staffName: (json['staff_name'] ?? '').toString(),
        status: (json['status'] ?? 'open').toString().toLowerCase(),
        openingFloat: _asDouble(json['opening_float']) ?? 0,
        cashPayouts: _asDouble(json['cash_payouts']) ?? 0,
        cashCounted: _asDouble(json['cash_counted']),
        cashExpected: _asDouble(json['cash_expected']),
        variance: _asDouble(json['variance']),
        orderCount: _asInt(json['order_count']),
        totalSales: _asDouble(json['total_sales']) ?? 0,
        collected: _asDouble(json['collected']) ?? 0,
        onCredit: _asDouble(json['on_credit']) ?? 0,
        paymentBreakdown: _asMoneyMap(json['payment_breakdown']),
        notes: (json['notes'] ?? '').toString(),
        openedAt: DateTime.tryParse('${json['opened_at'] ?? ''}'),
        closedAt: DateTime.tryParse('${json['closed_at'] ?? ''}'),
        clientRef: (json['client_ref'] ?? json['clientRef'] ?? '').toString(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'staff_user_id': staffUserId,
        'staff_name': staffName,
        'status': status,
        'opening_float': openingFloat,
        'cash_payouts': cashPayouts,
        'cash_counted': cashCounted,
        'cash_expected': cashExpected,
        'variance': variance,
        'order_count': orderCount,
        'total_sales': totalSales,
        'collected': collected,
        'on_credit': onCredit,
        'payment_breakdown': paymentBreakdown,
        'notes': notes,
        'opened_at': openedAt?.toIso8601String(),
        'closed_at': closedAt?.toIso8601String(),
        if (clientRef.isNotEmpty) 'client_ref': clientRef,
      };
}

/// One pot of money at the end of a shift.
///
/// `cash` is the only pot with a drawer, so it is the only one that is counted and
/// compared. `mtn` / `orange` / `card` are money already on the shop's phone or in the
/// CamerPay settlement; `credit` is a debt, not money at the counter at all.
class ShiftLane {
  final double sales;
  final double repayments;

  /// Cash refunds paid out of this pot. Null when the backend does not split that
  /// pot's refunds (CamerPay is not split by rail yet) — null means "not reported",
  /// never "none".
  final double? refunds;

  /// What this pot should hold: sales + repayments − refunds where known.
  final double net;

  const ShiftLane({
    this.sales = 0,
    this.repayments = 0,
    this.refunds,
    this.net = 0,
  });

  /// Nothing went through this pot: it is not a line on the report.
  bool get isEmpty =>
      sales == 0 && repayments == 0 && net == 0 && (refunds ?? 0) == 0;

  factory ShiftLane.fromJson(Map<String, dynamic> json) => ShiftLane(
        sales: _asDouble(json['sales']) ?? 0,
        repayments: _asDouble(json['repayments']) ?? 0,
        refunds: _asDouble(json['refunds']),
        net: _asDouble(json['net']) ?? 0,
      );
}

Map<String, ShiftLane> _asLaneMap(Object? value) {
  final out = <String, ShiftLane>{};
  if (value is Map) {
    value.forEach((key, lane) {
      if (lane is Map) {
        out['$key'] = ShiftLane.fromJson(Map<String, dynamic>.from(lane));
      }
    });
  }
  return out;
}

/// The live numbers of a shift (`GET /shifts/:id/summary`) — or the frozen ones
/// of a closed shift.
class ShiftSummary {
  final double openingFloat;
  final double payouts;
  final double expectedCash;
  final double sales;
  final double collected;
  final double onCredit;
  final double? counted;
  final double? variance;
  final int orderCount;
  final Map<String, double> byMethod;

  /// Corrections made after the fact: voids (the stock was put back) and
  /// cancellations (a sale the till rolled back before the stock was committed).
  /// They are already excluded from `sales` above and reported here, so a cash-up
  /// can always be explained rather than quietly rewritten.
  final int voidCount;
  final double voidValue;

  /// Items given back during the window. The sale stays in `sales` (it was
  /// invoiced), so `netSales` is what the shop kept and the refund is what the
  /// drawer is missing — a returned item is a Returns line, not a rewritten
  /// invoice.
  final int returnCount;
  final int returnUnits;
  final double returnValue;
  final double netSales;

  /// Where the money actually is, pot by pot. Only `cash` is a drawer.
  final Map<String, ShiftLane> lanes;

  /// CASH sales only (after change and after any tab) — what a drawer can be asked
  /// to hold. A mobile-money sale is never part of it.
  final double cashSales;

  /// CASH repayments of customers' tabs: money in the drawer that is not a sale.
  final double cashRepayments;

  const ShiftSummary({
    this.openingFloat = 0,
    this.payouts = 0,
    this.expectedCash = 0,
    this.sales = 0,
    this.collected = 0,
    this.onCredit = 0,
    this.counted,
    this.variance,
    this.orderCount = 0,
    this.byMethod = const {},
    this.voidCount = 0,
    this.voidValue = 0,
    this.returnCount = 0,
    this.returnUnits = 0,
    this.returnValue = 0,
    this.netSales = 0,
    this.lanes = const {},
    this.cashSales = 0,
    this.cashRepayments = 0,
  });

  /// True when the drawer matches the expected cash (to the cent).
  bool get balanced => variance != null && variance!.abs() < 0.005;

  /// True when the till is short (money missing).
  bool get isShort => variance != null && variance! < -0.005;

  /// True when there is more cash than expected.
  bool get isOver => variance != null && variance! > 0.005;

  factory ShiftSummary.fromJson(Map<String, dynamic> json) => ShiftSummary(
        openingFloat: _asDouble(json['openingFloat']) ?? 0,
        payouts: _asDouble(json['payouts']) ?? 0,
        expectedCash: _asDouble(json['expectedCash']) ?? 0,
        sales: _asDouble(json['sales']) ?? 0,
        collected: _asDouble(json['collected']) ?? 0,
        onCredit: _asDouble(json['onCredit']) ?? 0,
        counted: _asDouble(json['counted']),
        variance: _asDouble(json['variance']),
        orderCount: _asInt(json['orderCount']),
        byMethod: _asMoneyMap(json['byMethod']),
        voidCount: _asInt(json['voidCount']),
        voidValue: _asDouble(json['voidValue']) ?? 0,
        returnCount: _asInt(json['returnCount']),
        returnUnits: _asInt(json['returnUnits']),
        returnValue: _asDouble(json['returnValue']) ?? 0,
        netSales: _asDouble(json['netSales']) ?? 0,
        lanes: _asLaneMap(json['lanes']),
        cashSales: _asDouble(json['cashSales']) ?? 0,
        cashRepayments: _asDouble(json['cashRepayments']) ?? 0,
      );
}