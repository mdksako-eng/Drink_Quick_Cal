// test/shift_helper_test.dart
// The cash-up rules behind the Z-report, mirroring the backend's
// utils/shiftMath.js. No widgets are pumped here.
import 'package:flutter_test/flutter_test.dart';
import 'package:drinks_calculator_fixed/models/shift_model.dart';
import 'package:drinks_calculator_fixed/utils/i18n.dart';
import 'package:drinks_calculator_fixed/utils/shift_helper.dart';

void main() {
  group('expected cash', () {
    test('is float + collected - payouts', () {
      expect(
        ShiftHelper.expectedCash(openingFloat: 5000, collected: 3000),
        8000,
      );
      expect(
        ShiftHelper.expectedCash(
          openingFloat: 5000,
          collected: 3000,
          payouts: 1000,
        ),
        7000,
      );
    });

    test('rounds away floating point noise', () {
      expect(ShiftHelper.expectedCash(openingFloat: 0.1, collected: 0.2), 0.3);
    });
  });

  group('variance', () {
    test('negative when the till is short, positive when it is over', () {
      expect(ShiftHelper.variance(counted: 8000, expectedCash: 10000), -2000);
      expect(ShiftHelper.isShort(-2000), isTrue);
      expect(ShiftHelper.isOver(500), isTrue);
      expect(ShiftHelper.isOver(-2000), isFalse);
    });

    test('a cent-level difference still counts as balanced', () {
      expect(ShiftHelper.balanced(0), isTrue);
      expect(ShiftHelper.balanced(-0.001), isTrue);
      expect(ShiftHelper.balanced(-0.02), isFalse);
      expect(ShiftHelper.balanced(null), isFalse);
    });
  });

  group('who may close a shift', () {
    test('the staff member who opened it', () {
      expect(
        ShiftHelper.canClose(role: 'Staff', userId: 11, shiftStaffUserId: 11),
        isTrue,
      );
    });

    test('not another staff member', () {
      expect(
        ShiftHelper.canClose(role: 'Staff', userId: 12, shiftStaffUserId: 11),
        isFalse,
      );
    });

    test('a manager or administrator closes anyone', () {
      expect(
        ShiftHelper.canClose(role: 'Manager', userId: 9, shiftStaffUserId: 11),
        isTrue,
      );
      expect(
        ShiftHelper.canClose(
          role: 'Administrator',
          userId: 1,
          shiftStaffUserId: 11,
        ),
        isTrue,
      );
    });

    test('the owner always may', () {
      expect(
        ShiftHelper.canClose(
          role: 'Staff',
          userId: 12,
          shiftStaffUserId: 11,
          isOwner: true,
        ),
        isTrue,
      );
    });
  });

  group('labels', () {
    test('shift status', () {
      expect(ShiftHelper.statusKey('open'), 'shiftStatusOpen');
      expect(ShiftHelper.statusKey('closed'), 'shiftStatusClosed');
      expect(ShiftHelper.statusKey(null), 'shiftStatusOpen');
    });

    test('variance wording', () {
      expect(ShiftHelper.varianceKey(0), 'shiftBalanced');
      expect(ShiftHelper.varianceKey(-500), 'shiftShort');
      expect(ShiftHelper.varianceKey(500), 'shiftOver');
      expect(ShiftHelper.varianceKey(null), 'shiftBalanced');
    });

    test('durations', () {
      final opened = DateTime(2026, 1, 1, 8);
      expect(
        ShiftHelper.durationLabel(
          opened,
          closedAt: DateTime(2026, 1, 1, 11, 25),
        ),
        '3h 25m',
      );
      expect(
        ShiftHelper.durationLabel(opened, closedAt: DateTime(2026, 1, 1, 8, 40)),
        '40m',
      );
      expect(ShiftHelper.durationLabel(null), '-');
    });
  });

  group('the shift window', () {
    final opened = DateTime(2026, 1, 1, 8);
    final closed = DateTime(2026, 1, 1, 16);

    test('an order inside the window belongs to the shift', () {
      expect(
        ShiftHelper.coversOrder(
          openedAt: opened,
          closedAt: closed,
          orderTime: DateTime(2026, 1, 1, 12),
        ),
        isTrue,
      );
    });

    test('an order after the close does not', () {
      expect(
        ShiftHelper.coversOrder(
          openedAt: opened,
          closedAt: closed,
          orderTime: DateTime(2026, 1, 1, 16, 1),
        ),
        isFalse,
      );
    });

    test('a running shift covers everything after it opened', () {
      expect(
        ShiftHelper.coversOrder(openedAt: opened, orderTime: DateTime(2026, 1, 2)),
        isTrue,
      );
      expect(ShiftHelper.coversOrder(openedAt: null, orderTime: opened), isFalse);
    });
  });

  group('parsing server rows', () {
    test('NUMERIC strings and the method breakdown are read', () {
      final shift = Shift.fromJson(const {
        'id': 5,
        'staff_user_id': 11,
        'staff_name': 'Bih',
        'status': 'closed',
        'opening_float': '5000.00',
        'cash_counted': '23000.00',
        'cash_expected': '25000.00',
        'variance': '-2000.00',
        'order_count': 4,
        'payment_breakdown': {'MTN': '4000.00'},
        'closed_at': '2026-01-01T16:00:00.000Z',
      });
      expect(shift.id, 5);
      expect(shift.isOpen, isFalse);
      expect(shift.openingFloat, 5000);
      expect(shift.variance, -2000);
      expect(shift.orderCount, 4);
      expect(shift.paymentBreakdown['MTN'], 4000);
      expect(shift.closedAt, isNotNull);
    });

    test('a summary reports short, balanced and over', () {
      final short = ShiftSummary.fromJson(const {
        'expectedCash': 25000,
        'counted': 23000,
        'variance': -2000,
      });
      expect(short.isShort, isTrue);
      expect(short.balanced, isFalse);

      final balanced = ShiftSummary.fromJson(const {
        'expectedCash': 1000,
        'counted': 1000,
        'variance': 0,
      });
      expect(balanced.balanced, isTrue);

      final over = ShiftSummary.fromJson(const {
        'expectedCash': 1000,
        'counted': 1300,
        'variance': 300,
      });
      expect(over.isOver, isTrue);
    });

    test('an open shift has no count or variance yet', () {
      final summary = ShiftSummary.fromJson(const {'expectedCash': 5000});
      expect(summary.counted, isNull);
      expect(summary.variance, isNull);
      expect(summary.balanced, isFalse);
    });

    test('corrections (voids / cancellations) are read off the report', () {
      // The backend has always sent these; the app used to drop them, so a
      // rolled-back sale was excluded from `sales` with nothing to explain it.
      final summary = ShiftSummary.fromJson(const {
        'expectedCash': 10000,
        'sales': 10000,
        'voidCount': 2,
        'voidValue': 5000,
      });
      expect(summary.voidCount, 2);
      expect(summary.voidValue, 5000);
    });

    test('a shift with no corrections reports zero, never null', () {
      final summary = ShiftSummary.fromJson(const {'expectedCash': 1000});
      expect(summary.voidCount, 0);
      expect(summary.voidValue, 0);
    });
  });

  group('a shift opened with no network', () {
    test('a negative id means "not on the server yet"', () {
      const local = Shift(id: -1, openingFloat: 5000, clientRef: 'ref-abc');
      expect(local.isLocal, isTrue);
      expect(const Shift(id: 7).isLocal, isFalse);
    });

    test('the client reference survives the cache round-trip', () {
      // The device cache is what a cold start offline reads, and the reference is what
      // the queued sales name — losing it would strand every sale in that shift.
      final local = Shift(
        id: -1,
        status: 'open',
        openingFloat: 5000,
        openedAt: DateTime(2026, 11, 29, 8),
        clientRef: 'ref-abc',
      );
      final restored = Shift.fromJson(local.toJson());
      expect(restored.clientRef, 'ref-abc');
      expect(restored.isLocal, isTrue);
      expect(restored.openingFloat, 5000);
      expect(restored.isOpen, isTrue);
      expect(restored.openedAt, isNotNull);
    });
  });

  group('other open shifts (manager view)', () {
    test('lists every open shift that is not the one being sold into', () {
      final history = [
        Shift(id: 3, status: 'open', staffName: 'Marie'),
        Shift(id: 2, status: 'open', staffName: 'Awa'),
        Shift(id: 1, status: 'closed', staffName: 'Marie'),
      ];
      expect(
        ShiftHelper.otherOpenShifts(history, 3).map((s) => s.id).toList(),
        [2],
      );
    });

    test('with no shift of my own, every open shift is somebody else\'s', () {
      final history = [
        Shift(id: 3, status: 'open'),
        Shift(id: 1, status: 'closed'),
      ];
      expect(
        ShiftHelper.otherOpenShifts(history, null).map((s) => s.id).toList(),
        [3],
      );
      expect(ShiftHelper.otherOpenShifts(const [], null), isEmpty);
    });
  });

  group('opening a shift', () {
    test('the float is suggested from the last cash-up', () {
      // What is physically in the drawer this morning is what was counted last night.
      expect(ShiftHelper.suggestedFloat(const []), 0);
      final history = [
        Shift(id: 3, status: 'open', openedAt: DateTime(2026, 11, 29, 8)),
        Shift(id: 2, status: 'closed', cashCounted: 23000),
        Shift(id: 1, status: 'closed', cashCounted: 18000),
      ];
      expect(ShiftHelper.suggestedFloat(history), 23000);
    });

    test('a closed shift with no count is skipped, not read as zero', () {
      final history = [
        Shift(id: 2, status: 'closed'),
        Shift(id: 1, status: 'closed', cashCounted: 18000),
      ];
      expect(ShiftHelper.suggestedFloat(history), 18000);
    });
  });

  group('where the money is (the five pots)', () {
    test('the server lanes are parsed, and a refund can be "not reported"', () {
      final summary = ShiftSummary.fromJson(const {
        'expectedCash': 15000,
        'cashSales': 10000,
        'lanes': {
          'cash': {'sales': 10000, 'repayments': 0, 'refunds': 0, 'net': 10000},
          'mtn': {'sales': 20000, 'repayments': 0, 'refunds': null, 'net': 20000},
          'credit': {'sales': 2000, 'repayments': 0, 'refunds': 0, 'net': 2000},
        },
      });
      expect(summary.cashSales, 10000);
      expect(summary.lanes['cash']!.net, 10000);
      expect(summary.lanes['mtn']!.net, 20000);
      expect(summary.lanes['mtn']!.refunds, isNull,
          reason: 'null means "not reported", never "no refunds"');
      expect(summary.lanes['credit']!.net, 2000);
    });

    test('only the pots that hold something are shown, cash first', () {
      final lanes = {
        'credit': const ShiftLane(sales: 2000, net: 2000),
        'mtn': const ShiftLane(sales: 5000, net: 5000),
        'cash': const ShiftLane(sales: 10000, net: 10000),
        'orange': const ShiftLane(),
        'card': const ShiftLane(),
      };
      expect(ShiftHelper.visibleLanes(lanes), ['cash', 'mtn', 'credit']);
    });

    test('a pot with sales and a full refund is still shown', () {
      final lanes = {
        'cash': const ShiftLane(sales: 1000, refunds: 1000, net: 0),
      };
      expect(ShiftHelper.visibleLanes(lanes), ['cash']);
    });

    test('the mode question is asked once, of somebody who can answer it', () {
      // A brand-new company is asked; a shop that already counts is not; a cashier is
      // never offered a lever they cannot pull.
      expect(
        ShiftHelper.shouldAskShiftMode(shiftCount: 0, canManage: true),
        isTrue,
      );
      expect(
        ShiftHelper.shouldAskShiftMode(shiftCount: 0, canManage: false),
        isFalse,
      );
      expect(
        ShiftHelper.shouldAskShiftMode(shiftCount: 3, canManage: true),
        isFalse,
      );
    });

    test('every lane has a label that exists in i18n', () {
      // t() falls back to the key, so a typo would print "shiftLaneMtn" on screen.
      for (final lane in ShiftHelper.laneOrder) {
        final key = ShiftHelper.laneLabelKey(lane);
        expect(t(key), isNot(key), reason: 'missing translation for $key');
      }
      expect(ShiftHelper.laneLabelKey('paypal'), 'shiftLaneOther');
      expect(t('shiftLanesTitle'), isNot('shiftLanesTitle'));
      expect(t('shiftLanesHint'), isNot('shiftLanesHint'));
    });
  });
}