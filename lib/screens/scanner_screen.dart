// screens/scanner_screen.dart
import 'package:flutter/material.dart';
import 'package:drinks_calculator_fixed/providers/plan_provider.dart';
import 'package:drinks_calculator_fixed/providers/auth_provider.dart';
import 'package:drinks_calculator_fixed/services/order_bridge.dart';
import 'calculator_screen.dart';
import '../widgets/upgrade_required.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import '../models/drink_model.dart';
import '../models/inventory_model.dart';
import '../providers/drink_provider.dart';
import '../providers/inventory_provider.dart';
import '../services/barcode_service.dart';
import '../utils/currency_helper.dart';
import '../utils/helpers.dart';
import '../widgets/drink_avatar.dart';
import '../utils/i18n.dart';
import '../utils/qr_label_helper.dart';
import '../utils/scan_sell_helper.dart';
// 🔢 One quantity ceiling for the whole app (this screen already used 999 while the till
// used 99 — see utils/order_limits.dart).
import '../utils/order_limits.dart';
import 'inventory_screen.dart';
import '../theme/app_theme.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({Key? key}) : super(key: key);

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final MobileScannerController _controller = MobileScannerController();
  bool _torchOn = false;
  bool _handling = false;

  /// Quantity chosen in the scan sheet's "send to calculator" stepper.
  int _sendQuantity = 1;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleCode(String raw) async {
    if (_handling) return;
    _handling = true;
    final drinkProvider = Provider.of<DrinkProvider>(context, listen: false);
    final inventoryProvider =
        Provider.of<InventoryProvider>(context, listen: false);
    final match = BarcodeService.resolve(
      raw,
      drinks: drinkProvider.allDrinks,
      inventory: inventoryProvider.inventoryItems,
    );

    if (match != null) {
      await _showMatchSheet(match.drink, match.item, raw);
    } else {
      if (mounted) Helpers.showToast(t('scanNotFound'));
      await Future.delayed(const Duration(seconds: 1));
    }
    _handling = false;
  }

  /// True when this user may manage stock from the scan sheet (managers and
  /// administrators). Staff get the "send to calculator" flow instead.
  bool get _canManageStock {
    try {
      final role = Provider.of<AuthProvider>(context, listen: false)
          .user
          ?.role
          .toLowerCase();
      return role == 'manager' ||
          role == 'administrator' ||
          role == 'admin';
    } catch (_) {
      return false;
    }
  }

  /// Adds the scanned drink to the order being built on this screen, and STAYS here.
  ///
  /// A scan is how a shop prices a delivery shelf by shelf: one barcode after another,
  /// different drinks, one order. That needs the queue to outlive the sheet, so it lives in
  /// [OrderBridge] (a singleton) rather than in this screen's state — leaving the scanner and
  /// coming back must not lose an order that is half built.
  void _addToOrder(Drink drink, int quantity) {
    final bridge = OrderBridge();
    // A queue that is NOT a scanner batch is an AI order that was parsed and never handed
    // over. Starting a batch must not silently absorb it: clear, then take ownership.
    if (!bridge.isScannerBatch) bridge.clearOrder();
    bridge.setSource('scanner');
    bridge.addDrink(drink, quantity);
    if (mounted) setState(() {}); // the batch bar appears, or its totals change
  }

  /// Hands the whole order to the calculator, which reads the queue and clears it.
  void _goToCalculator() {
    if (!mounted) return;
    Navigator.pushReplacement(
        context, MaterialPageRoute(builder: (_) => const CalculatorScreen()));
  }

  /// Pro-plan flow for staff: queue the scanned drink and go straight to the calculator.
  ///
  /// It ADDS to the queue instead of replacing it, so a one-tap send can never wipe a batch
  /// that is already being built — and with an empty queue it behaves exactly as before.
  void _sendToCalculator(BuildContext ctx, Drink drink, int quantity) {
    _addToOrder(drink, quantity);
    Navigator.pop(ctx);
    _goToCalculator();
  }

  /// The bar that shows the order being built, and the two things you can do with it.
  Widget _buildBatchBar(OrderBridge bridge) {
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              // Tapping the summary opens the order. A batch you cannot look into is a
              // batch you cannot trust before it reaches the till.
              Expanded(
                child: InkWell(
                  borderRadius: AppRadius.mediumAll,
                  onTap: _showBatchSheet,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    child: Row(children: [
                      const Icon(Icons.shopping_cart_outlined, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${bridge.lineCount} ${t('items')} · '
                          '${CurrencyHelper.format(bridge.totalAmount)}',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                      ),
                      const Icon(Icons.chevron_right, size: 18),
                    ]),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _goToCalculator,
                icon: const Icon(Icons.point_of_sale, size: 18),
                label: Text(t('scanSendToCalculator')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The order, line by line: what is in it, how many of each, and one tap to drop a line.
  Future<void> _showBatchSheet() async {
    await _controller.stop();
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => _buildBatchSheetBody(ctx, setSheet),
      ),
    );
    if (mounted) {
      setState(() {});
      await _controller.start();
    }
  }

  Widget _buildBatchSheetBody(BuildContext ctx, StateSetter setSheet) {
    final bridge = OrderBridge();
    final lines = List<Map<String, dynamic>>.from(bridge.pendingDrinks);
    // An emptied order leaves nothing to review, so the sheet closes itself.
    if (lines.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (Navigator.canPop(ctx)) Navigator.pop(ctx);
      });
    }
    return SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                    child: Text(t('scanBatchTitle'),
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                  ),
                  TextButton(
                    onPressed: () {
                      bridge.clearOrder();
                      setSheet(() {});
                      if (mounted) setState(() {});
                    },
                    child: Text(t('clear')),
                  ),
                ]),
                ...lines.map((line) {
                  final drink = line['drink'] as Drink;
                  final quantity = line['quantity'] as int;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: DrinkAvatar(drink: drink, size: 32),
                    title: Text(drink.name),
                    subtitle: Text(
                        '$quantity × ${CurrencyHelper.format(drink.price)}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(CurrencyHelper.format(drink.price * quantity),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      IconButton(
                        tooltip: t('recipeRemove'),
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: () {
                          bridge.removeDrink(drink);
                          setSheet(() {});
                          if (mounted) setState(() {});
                        },
                      ),
                    ]),
                  );
                }),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _goToCalculator();
                    },
                    icon: const Icon(Icons.point_of_sale),
                    label: Text('${t('scanSendToCalculator')} — '
                        '${CurrencyHelper.format(OrderBridge().totalAmount)}'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// How many units one Add may carry.
  ///
  /// Deliberately NOT capped by the stock on the shelf. It used to be
  /// `stock > 0 ? stock : 1`, so an item with no stock row — or a shop that does not track
  /// stock at all — was locked to ONE unit, and a batch sale was impossible from the
  /// scanner. A crate of 24 is the ordinary way this business sells a crate. The shelf can
  /// be short; refusing that is the till's and the server's business, not a hidden cap.
  static const int _maxSendQuantity = OrderLimits.maxQuantity;

  /// Quantity + "send to calculator" block (Pro feature).
  ///
  /// Single sell is the default and a batch sell is one tap: the chips come from the
  /// drink's OWN pack size (`ScanSellHelper.options`), and the stepper covers any other
  /// number the customer asks for.
  Widget _sendToCalculatorBlock(BuildContext ctx, Drink drink, int stock) {
    return StatefulBuilder(
      builder: (builderCtx, setSheetState) {
        final qty = _sendQuantity.clamp(1, _maxSendQuantity);
        final shortOnShelf =
            ScanSellHelper.exceedsShelf(quantity: qty, shelf: stock);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text(t('scanSendToCalculator'),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              IconButton(
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: qty <= 1
                    ? null
                    : () => setSheetState(() => _sendQuantity = qty - 1),
              ),
              Text('$qty',
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
              IconButton(
                icon: const Icon(Icons.add_circle_outline),
                onPressed: qty >= _maxSendQuantity
                    ? null
                    : () => setSheetState(() => _sendQuantity = qty + 1),
              ),
            ]),
            // 🔢 The two ways this business sells the same drink: one unit over the
            // counter, or the whole pack. The pack size comes from the DRINK
            // (`unitsPerPack`, set once in the catalogue) instead of a guessed ladder, so
            // a case of 12 no longer offers "24" and a glass no longer offers "48".
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: ScanSellHelper.options(drink)
                  .map((option) => ChoiceChip(
                        label: Text(option.isPack
                            ? '${option.quantity} · ${t('scanSellPack')}'
                            : '1 · ${t('scanSellSingle')}'),
                        selected: qty == option.quantity,
                        onSelected: (_) => setSheetState(
                            () => _sendQuantity = option.quantity),
                      ))
                  .toList(),
            ),
            if (shortOnShelf)
              // ⚠️ Said in words, and only as a NOTE: the shelf can be short and the sale
              // still stands — stock is the server's business, and a shop that does not
              // track stock at all must not be locked to a single unit.
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    const Icon(Icons.inventory_2_outlined,
                        size: 14, color: Colors.orange),
                    const SizedBox(width: 4),
                    Text('${t('scanShortOnShelf')} $stock',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.orange)),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            // Two ways out of the sheet, because both are ordinary work:
            //   Add to Order       — keep scanning; the bar at the bottom collects the order.
            //   Send to calculator — done, or this was the only drink in the sale.
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  _addToOrder(drink, qty);
                  Navigator.pop(ctx);
                  Helpers.showToast('${drink.name} × $qty · '
                      '${OrderBridge().lineCount} ${t('items')}');
                },
                icon: const Icon(Icons.add_shopping_cart),
                label: Text('${t('addToOrder')} — ${CurrencyHelper.format(drink.price * qty)}'),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _sendToCalculator(ctx, drink, qty),
                icon: const Icon(Icons.point_of_sale),
                label: Text(t('scanSendToCalculator')),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!context.read<PlanProvider>().canAccess('scanner')) {
      return const UpgradeRequiredView();
    }
    final primary = Theme.of(context).primaryColor;
    final bridge = OrderBridge();
    return Scaffold(
      backgroundColor: Colors.black,
      // The order being built. Nothing at all while it is empty, so a plain one-drink scan
      // looks exactly as it did before this existed.
      bottomNavigationBar: bridge.isScannerBatch ? _buildBatchBar(bridge) : null,
      appBar: AppBar(
        title: Text(t('scanTitle')),
        backgroundColor: primary,
        foregroundColor: Colors.white,
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: (BarcodeCapture capture) {
              for (final b in capture.barcodes) {
                final raw = b.rawValue ?? b.displayValue;
                if (raw != null && raw.isNotEmpty) {
                  _handleCode(raw);
                  break;
                }
              }
            },
            errorBuilder: (context, error) => _cameraError(error),
          ),
          _buildScanOverlay(primary),
        ],
      ),
    );
  }

  Widget _buildScanOverlay(Color primary) {
    return Stack(
      children: [
        Center(
          child: Container(
            width: 260,
            height: 260,
            decoration: BoxDecoration(
              border: Border.all(color: primary, width: 3),
              borderRadius: AppRadius.largeAll,
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 40,
          child: Center(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.5),
                borderRadius: AppRadius.xlargeAll,
              ),
              child: Text(t('scanHint'),
                  style: const TextStyle(color: Colors.white)),
            ),
          ),
        ),
        Positioned(
          top: 12,
          right: 12,
          child: Column(children: [
            _circleButton(
                _torchOn ? Icons.flash_off : Icons.flash_on, _toggleTorch),
            const SizedBox(height: 12),
            _circleButton(Icons.cameraswitch, _controller.switchCamera),
          ]),
        ),
      ],
    );
  }

  Widget _circleButton(IconData icon, VoidCallback onTap) {
    return Material(
      color: Colors.black.withValues(alpha: 0.5),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Icon(icon, color: Colors.white),
        ),
      ),
    );
  }

  Future<void> _toggleTorch() async {
    await _controller.toggleTorch();
    if (mounted) setState(() => _torchOn = !_torchOn);
  }

  Widget _cameraError(Object error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Icon(Icons.no_photography, size: 60, color: Colors.grey),
          const SizedBox(height: 12),
          Text(t('scanCameraError'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 14)),
        ]),
      ),
    );
  }

  Future<void> _showMatchSheet(
      Drink drink, InventoryItem? item, String raw) async {
    await _controller.stop();
    if (!mounted) return;
    // Each scan starts from one unit again.
    setState(() => _sendQuantity = 1);
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => _buildDetailSheet(ctx, drink, item, raw),
    );
    if (mounted) await _controller.start();
  }

  Widget _buildDetailSheet(
      BuildContext ctx, Drink drink, InventoryItem? item, String raw) {
    final inventoryProvider = Provider.of<InventoryProvider>(ctx, listen: false);
    final qty = item?.quantity ?? drink.currentStock;
    final minLevel = item?.minStockLevel ?? drink.minimumLevel;
    final low = qty <= minLevel;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            DrinkAvatar(drink: drink, size: 44),
            const SizedBox(width: 12),
            Expanded(
                child: Text(drink.name,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.bold))),
            IconButton(
              icon: const Icon(Icons.qr_code_2),
              tooltip: t('qrLabel'),
              onPressed: () => showQrLabelDialog(ctx, drink),
            ),
          ]),
          const SizedBox(height: 8),
          Text(drink.category, style: TextStyle(color: Colors.grey[600])),
          Text(CurrencyHelper.format(drink.price),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: low
                  ? Colors.orange.withValues(alpha: AppAlpha.subtle)
                  : Colors.green.withValues(alpha: AppAlpha.subtle),
              borderRadius: AppRadius.mediumAll,
            ),
            child: Row(children: [
              Icon(low ? Icons.warning : Icons.check_circle,
                  color: low ? Colors.orange : Colors.green),
              const SizedBox(width: 8),
              Text('${t('stock')}: $qty',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: low ? Colors.orange : Colors.green)),
              const Spacer(),
              Text('${t('scanMinLevel')}: $minLevel',
                  style: TextStyle(fontSize: 12, color: Colors.grey[600])),
            ]),
          ),
          if (low)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(t('scanLowStock'),
                  style: const TextStyle(
                      color: Colors.orange, fontWeight: FontWeight.bold)),
            ),
          const SizedBox(height: 8),
          Text('${t('unitsPerPack')}: ${drink.unitsPerPack}',
              style: TextStyle(fontSize: 12, color: Colors.grey[600])),
          const SizedBox(height: 16),
          // 🛒 Turn the scan straight into an order on the calculator. This is
          // the Pro flow staff use, so it is shown to every scanning role.
          _sendToCalculatorBlock(ctx, drink, qty),
          if (_canManageStock) ...[
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _restock(ctx, inventoryProvider, drink, qty),
                  icon: const Icon(Icons.add),
                  label: Text(t('scanRestock')),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(context,
                        MaterialPageRoute(builder: (_) => const InventoryScreen()));
                  },
                  icon: const Icon(Icons.inventory),
                  label: Text(t('scanManage')),
                ),
              ),
            ]),
            if (drink.barcode != raw) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _linkBarcode(ctx, raw, drink),
                  icon: const Icon(Icons.qr_code),
                  label: Text(t('linkBarcode')),
                ),
              ),
            ],
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// Manager flow: ask HOW MANY units to add, instead of silently adding a whole
  /// pack (which could double the stock without the manager realising).
  Future<void> _restock(BuildContext ctx, InventoryProvider provider,
      Drink drink, int currentStock) async {
    final controller = TextEditingController(
      text: '${drink.unitsPerPack > 1 ? drink.unitsPerPack : 1}',
    );
    String? error;

    final quantity = await showDialog<int>(
      context: ctx,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          void submit() {
            final parsed = int.tryParse(controller.text.trim());
            if (parsed == null || parsed <= 0) {
              setDialogState(() => error = t('scanInvalidQuantity'));
              return;
            }
            Navigator.pop(dialogCtx, parsed);
          }

          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: AppRadius.largeAll),
            title: Row(children: [
              const Icon(Icons.add_box_outlined, color: Colors.green),
              const SizedBox(width: 10),
              Expanded(
                child: Text(t('scanAddStockTitle'),
                    style: const TextStyle(fontSize: 18)),
              ),
            ]),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(drink.name,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(
                  '${t('scanCurrentStock')}: $currentStock'
                  '${drink.unitsPerPack > 1 ? ' • ${t('unitsPerPack')}: ${drink.unitsPerPack}' : ''}',
                  style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => submit(),
                  onChanged: (_) {
                    if (error != null) setDialogState(() => error = null);
                  },
                  decoration: InputDecoration(
                    labelText: t('scanQuantityToAdd'),
                    errorText: error,
                    border: const OutlineInputBorder(),
                    suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        icon: const Icon(Icons.remove),
                        onPressed: () {
                          final v = int.tryParse(controller.text.trim()) ?? 1;
                          controller.text = '${v > 1 ? v - 1 : 1}';
                          setDialogState(() => error = null);
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.add),
                        onPressed: () {
                          final v = int.tryParse(controller.text.trim()) ?? 0;
                          controller.text = '${v + 1}';
                          setDialogState(() => error = null);
                        },
                      ),
                    ]),
                  ),
                ),
                if (drink.unitsPerPack > 1) ...[
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, children: [
                    ActionChip(
                      label: Text('+1'),
                      onPressed: () => setDialogState(() {
                        controller.text =
                            '${(int.tryParse(controller.text.trim()) ?? 0) + 1}';
                        error = null;
                      }),
                    ),
                    ActionChip(
                      label: Text('+${drink.unitsPerPack}'),
                      onPressed: () => setDialogState(() {
                        controller.text =
                            '${(int.tryParse(controller.text.trim()) ?? 0) + drink.unitsPerPack}';
                        error = null;
                      }),
                    ),
                  ]),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: Text(t('cancel')),
              ),
              ElevatedButton.icon(
                onPressed: submit,
                icon: const Icon(Icons.check),
                label: Text(t('addStock')),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
              ),
            ],
          );
        },
      ),
    );

    if (quantity == null) return;

    await provider.addStock(
      drinkId: drink.id,
      drinkName: drink.name,
      quantity: quantity,
    );
    if (!ctx.mounted) return;
    Navigator.pop(ctx);
    if (mounted) {
      Helpers.showToast('${drink.name} +$quantity → ${currentStock + quantity}');
    }
  }

  Future<void> _linkBarcode(
      BuildContext ctx, String raw, Drink drink) async {
    final drinkProvider = Provider.of<DrinkProvider>(context, listen: false);
    await drinkProvider.updateDrink(drink.id, drink.copyWith(barcode: raw));
    if (!ctx.mounted) return;
    Navigator.pop(ctx);
    if (mounted) Helpers.showToast(t('barcodeLinked'));
  }
}

