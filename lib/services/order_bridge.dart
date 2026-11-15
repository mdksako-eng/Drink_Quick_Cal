// services/order_bridge.dart
import 'package:flutter/material.dart';
import '../models/drink_model.dart';
import '../utils/order_limits.dart';

/// Bridge service to pass orders from AI to Calculator
class OrderBridge {
  static final OrderBridge _instance = OrderBridge._internal();
  factory OrderBridge() => _instance;
  OrderBridge._internal();

  final List<Map<String, dynamic>> _pendingDrinks = [];
  String _customerName = '';

  /// Where the pending order came from: 'ai' (AI assistant) or 'scanner'
  /// (barcode scan). The calculator uses it to show the matching message.
  String _source = 'ai';

  List<Map<String, dynamic>> get pendingDrinks => _pendingDrinks;
  String get customerName => _customerName;
  String get source => _source;
  bool get hasPendingOrder => _pendingDrinks.isNotEmpty;

  /// How many distinct drinks are queued.
  int get lineCount => _pendingDrinks.length;

  /// How many units in total, across every line.
  int get unitCount =>
      _pendingDrinks.fold<int>(0, (sum, item) => sum + (item['quantity'] as int));

  /// True when the queue is a batch the scanner is building, as opposed to an AI order that
  /// was parsed but never handed over. The scanner uses this to decide whether it owns the
  /// queue: a batch must never silently absorb somebody else's order.
  bool get isScannerBatch => _source == 'scanner' && _pendingDrinks.isNotEmpty;

  /// Drops [drink] from the order, whatever quantity it carried.
  void removeDrink(Drink drink) {
    _pendingDrinks.removeWhere((d) => (d['drink'] as Drink).id == drink.id);
  }

  /// Adds [quantity] units of [drink], merging it into the line it already has.
  ///
  /// The quantity is brought into range on the way in, so one line never exceeds
  /// [OrderLimits.maxQuantity] however many times the same drink is queued. That matters more
  /// now that a scan can be added again and again: the cart stores one entry per UNIT (see
  /// utils/order_limits.dart), so an unbounded line is an unbounded request body.
  void addDrink(Drink drink, int quantity) {
    final add = OrderLimits.clampQuantity(quantity);
    final index = _pendingDrinks.indexWhere((d) => d['drink'].id == drink.id);
    if (index != -1) {
      final merged = (_pendingDrinks[index]['quantity'] as int) + add;
      _pendingDrinks[index]['quantity'] = OrderLimits.clampQuantity(merged);
    } else {
      _pendingDrinks.add({'drink': drink, 'quantity': add});
    }
  }

  void setCustomerName(String name) {
    _customerName = name;
  }

  /// Records who queued the order ('ai' or 'scanner').
  void setSource(String source) {
    _source = source;
  }

  double get totalAmount {
    return _pendingDrinks.fold(0.0, (sum, item) {
      final drink = item['drink'] as Drink;
      final quantity = item['quantity'] as int;
      return sum + (drink.price * quantity);
    });
  }

  void clearOrder() {
    _pendingDrinks.clear();
    _customerName = '';
    _source = 'ai';
  }
}