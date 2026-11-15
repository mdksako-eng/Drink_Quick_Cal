// test/order_bridge_test.dart
// The queue between a scan and the till: many drinks, one order.
//
// The gap this pins: the scanner's "Add to Order" button cleared the queue and jumped to the
// calculator on every scan, so a second drink could never join the first. The bridge could
// always hold several drinks — nothing ever put a second one in.
import 'package:flutter_test/flutter_test.dart';

import 'package:drinks_calculator_fixed/models/drink_model.dart';
import 'package:drinks_calculator_fixed/services/order_bridge.dart';
import 'package:drinks_calculator_fixed/utils/order_limits.dart';

Drink drink(String id, {double price = 1000}) => Drink(
      id: id,
      name: 'Drink $id',
      price: price,
      imageUrl: '',
    );

void main() {
  // OrderBridge is a singleton (the calculator reads the same instance), so each test starts
  // from an empty queue instead of inheriting the previous test's order.
  setUp(() => OrderBridge().clearOrder());

  group('adding drinks', () {
    test('the same drink is merged into one line, not duplicated', () {
      final bridge = OrderBridge();
      final beer = drink('beer');
      bridge.addDrink(beer, 1);
      bridge.addDrink(beer, 24);

      expect(bridge.lineCount, 1);
      expect(bridge.unitCount, 25);
      expect(bridge.pendingDrinks.single['quantity'], 25);
    });

    test('different drinks make different lines, and the total adds up', () {
      final bridge = OrderBridge();
      bridge.addDrink(drink('beer', price: 1000), 2);
      bridge.addDrink(drink('water', price: 500), 6);

      expect(bridge.lineCount, 2);
      expect(bridge.unitCount, 8);
      expect(bridge.totalAmount, 2 * 1000.0 + 6 * 500.0);
    });

    test('an unreadable quantity becomes one, never zero', () {
      final bridge = OrderBridge();
      bridge.addDrink(drink('beer'), 0);
      bridge.addDrink(drink('water'), -5);

      expect(bridge.pendingDrinks.map((l) => l['quantity']).toList(), [1, 1]);
    });

    test('repeated adds cannot push one line past the ceiling', () {
      final bridge = OrderBridge();
      final beer = drink('beer');
      // Three scans of a whole crate on the same line would be 2997 units, and the cart
      // stores one entry per unit — see utils/order_limits.dart.
      for (var i = 0; i < 3; i++) {
        bridge.addDrink(beer, OrderLimits.maxQuantity);
      }
      bridge.addDrink(beer, 500);

      expect(bridge.pendingDrinks.single['quantity'], OrderLimits.maxQuantity);
    });
  });

  group('who owns the queue', () {
    test('an empty queue is not a scanner batch', () {
      expect(OrderBridge().isScannerBatch, isFalse);
    });

    test('an AI order is not a scanner batch', () {
      final bridge = OrderBridge();
      bridge.setSource('ai');
      bridge.addDrink(drink('beer'), 1);

      expect(bridge.isScannerBatch, isFalse);
    });

    test('a scanner batch says so, and clearing resets the source', () {
      final bridge = OrderBridge()
        ..setSource('scanner')
        ..addDrink(drink('beer'), 1);
      expect(bridge.isScannerBatch, isTrue);

      bridge.clearOrder();
      expect(bridge.isScannerBatch, isFalse);
      expect(bridge.hasPendingOrder, isFalse);
      expect(bridge.source, 'ai');
    });
  });

  group('reviewing the order', () {
    test('removing a line leaves the others alone', () {
      final bridge = OrderBridge();
      final beer = drink('beer');
      bridge.addDrink(beer, 3);
      bridge.addDrink(drink('water'), 2);

      bridge.removeDrink(beer);

      expect(bridge.lineCount, 1);
      expect(bridge.unitCount, 2);
      expect((bridge.pendingDrinks.single['drink'] as Drink).id, 'water');
    });

    test('removing a drink that is not in the order changes nothing', () {
      final bridge = OrderBridge()..addDrink(drink('beer'), 1);
      bridge.removeDrink(drink('ghost'));

      expect(bridge.lineCount, 1);
    });

    test('clearOrder empties the lines, the customer and the total', () {
      final bridge = OrderBridge()
        ..addDrink(drink('beer'), 2)
        ..setCustomerName('Chez Paul');
      bridge.clearOrder();

      expect(bridge.hasPendingOrder, isFalse);
      expect(bridge.customerName, isEmpty);
      expect(bridge.totalAmount, 0.0);
    });
  });
}
