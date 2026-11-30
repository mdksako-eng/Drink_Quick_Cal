// utils/offline_queue.dart
// The outbox of a till that could not reach the server.
//
// A cash sale is ALLOWED offline (utils/offline_gate.dart), so it must not be lost —
// and it must not be invented either: the sale is kept with its own time and the
// reference of the shift it was taken in, and pushed when the connection returns.
// Pure list maths, so every rule is unit tested without a device or a network.
class OfflineQueue {
  OfflineQueue._();

  /// How many sales may wait before the till stops accepting new offline ones. A
  /// queue with no ceiling is a server that will never catch up (and a body that keeps
  /// growing), so the till stops before that rather than promising a sync it cannot do.
  static const int maxOrders = 200;

  /// What identifies an entry: an order's own id, or a shift's client reference.
  /// An empty key is never valid — an entry that cannot be identified cannot be
  /// removed after it is accepted, so it would be pushed twice.
  static String keyOf(Map<String, dynamic> item) =>
      (item['id'] ?? item['clientRef'] ?? '').toString().trim();

  /// Append a payload, never twice: a retry (or a double tap) must not duplicate a
  /// sale. When the queue is full the OLDEST entries are kept and the cap holds.
  static List<Map<String, dynamic>> add(
    List<Map<String, dynamic>> queue,
    Map<String, dynamic> item, {
    int max = maxOrders,
  }) {
    final key = keyOf(item);
    if (key.isEmpty) return List<Map<String, dynamic>>.of(queue);
    if (queue.any((entry) => keyOf(entry) == key)) {
      return List<Map<String, dynamic>>.of(queue);
    }
    final next = List<Map<String, dynamic>>.of(queue)..add(item);
    if (next.length <= max) return next;
    return next.sublist(next.length - max);
  }

  /// The oldest waiting entry — the queue drains in order, so a shift opened before
  /// the sales it holds is sent first.
  static Map<String, dynamic>? next(List<Map<String, dynamic>> queue) =>
      queue.isEmpty ? null : queue.first;

  /// Drop what the server accepted, keeping the order of everything else.
  static List<Map<String, dynamic>> remove(
    List<Map<String, dynamic>> queue,
    String key,
  ) =>
      queue
          .where((entry) => keyOf(entry) != key)
          .map((entry) => Map<String, dynamic>.from(entry))
          .toList();

  static int count(List<Map<String, dynamic>> queue) => queue.length;

  /// Is there room for one more offline sale?
  static bool hasRoom(List<Map<String, dynamic>> queue, {int max = maxOrders}) =>
      queue.length < max;
}
