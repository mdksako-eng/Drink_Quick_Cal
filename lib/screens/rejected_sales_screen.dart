// screens/rejected_sales_screen.dart
// Sales the server would never accept (services/offline_sale_queue.dart keeps them).
//
// They are money the shop took, so they are LISTED and can be sent to the manager in
// one tap. Reconciling them is a human decision — re-entering the sale by hand, or
// writing the loss off — and this screen deliberately does not invent that rule.
import 'package:flutter/material.dart';

import '../services/offline_sale_queue.dart';
import '../services/whatsapp_service.dart';
import '../utils/helpers.dart';
import '../utils/i18n.dart';
import '../utils/price_extension.dart';

class RejectedSalesScreen extends StatefulWidget {
  const RejectedSalesScreen({super.key});

  @override
  State<RejectedSalesScreen> createState() => _RejectedSalesScreenState();
}

class _RejectedSalesScreenState extends State<RejectedSalesScreen> {
  List<Map<String, dynamic>> _sales = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final sales = await OfflineSaleQueue.rejectedOrders();
    if (!mounted) return;
    setState(() {
      _sales = sales;
      _loading = false;
    });
  }

  double _amount(Map<String, dynamic> sale) {
    final raw = sale['total_amount'];
    if (raw is num) return raw.toDouble();
    return double.tryParse('${raw ?? ''}') ?? 0;
  }

  Future<void> _share() async {
    if (_sales.isEmpty) return;
    final message = [
      t('shiftRejectedSales'),
      for (final sale in _sales)
        '• ${sale['date'] ?? ''} · ${_amount(sale).formatted} · '
            '${sale['rejected_code'] ?? ''}',
      '',
      t('shiftRejectedHint'),
    ].join('\n');

    final ok = await WhatsAppService.share(message: message);
    if (!mounted || ok) return;
    Helpers.showToast(t('waUnavailable'), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(t('shiftRejectedSales')),
        actions: [
          IconButton(
            onPressed: _sales.isEmpty ? null : _share,
            icon: const Icon(Icons.send),
            tooltip: t('rejectedSalesShare'),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _sales.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      t('rejectedSalesEmpty'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: Colors.grey[600]),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _sales.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final sale = _sales[index];
                    return ListTile(
                      leading:
                          const Icon(Icons.error_outline, color: Colors.red),
                      title: Text(_amount(sale).formatted),
                      subtitle: Text(
                        '${sale['date'] ?? ''}\n${sale['rejected_code'] ?? ''}',
                      ),
                      isThreeLine: true,
                    );
                  },
                ),
    );
  }
}
