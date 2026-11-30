// test/offline_queue_test.dart
// THE OUTBOX OF A TILL THAT COULD NOT REACH THE SERVER.
//
// A cash sale taken offline is real money: it must not vanish, and it must not be
// pushed twice when the connection returns. These are the rules of that queue.
import 'package:flutter_test/flutter_test.dart';

import 'package:drinks_calculator_fixed/utils/offline_queue.dart';

Map<String, dynamic> sale(String id) => {'id': id, 'total': 1000};
Map<String, dynamic> shift(String ref) => {'clientRef': ref, 'opening_float': 5000};

void main() {
  group('adding', () {
    test('a sale is kept once, even when the push is retried', () {
      var queue = OfflineQueue.add([], sale('a'));
      queue = OfflineQueue.add(queue, sale('a'));
      expect(OfflineQueue.count(queue), 1);
    });

    test('the order of arrival is the order of sending', () {
      var queue = OfflineQueue.add([], sale('first'));
      queue = OfflineQueue.add(queue, sale('second'));
      expect(OfflineQueue.next(queue)!['id'], 'first');
    });

    test('a shift is identified by its client reference', () {
      var queue = OfflineQueue.add([], shift('ref-1'));
      queue = OfflineQueue.add(queue, shift('ref-1'));
      expect(OfflineQueue.count(queue), 1);
      expect(OfflineQueue.keyOf(queue.first), 'ref-1');
    });

    test('an entry with no identity is refused, not queued forever', () {
      // It could never be removed after the server accepted it.
      final queue = OfflineQueue.add([], {'total': 1000});
      expect(queue, isEmpty);
    });

    test('the cap keeps the most recent sales and never grows', () {
      var queue = <Map<String, dynamic>>[];
      for (var i = 0; i < 5; i++) {
        queue = OfflineQueue.add(queue, sale('s$i'), max: 3);
      }
      expect(OfflineQueue.count(queue), 3);
      expect(queue.first['id'], 's2');
      expect(queue.last['id'], 's4');
    });

    test('an empty queue has room; a full one does not', () {
      expect(OfflineQueue.hasRoom([]), isTrue);
      expect(
        OfflineQueue.hasRoom([sale('a'), sale('b')], max: 2),
        isFalse,
      );
    });
  });

  group('removing', () {
    test('what the server accepted is dropped, the rest stays in order', () {
      var queue = OfflineQueue.add([], sale('a'));
      queue = OfflineQueue.add(queue, sale('b'));
      queue = OfflineQueue.add(queue, sale('c'));

      queue = OfflineQueue.remove(queue, 'b');

      expect(queue.map((e) => e['id']).toList(), ['a', 'c']);
    });

    test('removing something absent changes nothing', () {
      var queue = OfflineQueue.add([], sale('a'));
      queue = OfflineQueue.remove(queue, 'not-there');
      expect(OfflineQueue.count(queue), 1);
    });
  });
}
