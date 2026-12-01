// screens/shift_screen.dart
// The till session: open a shift with the float in the drawer, watch the live
// Z-report, then close it with the cash you counted.
//
// A staff member closes their own shift; a manager may close anyone's (the
// backend enforces the rule, see utils/shiftMath.js).
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/shift_model.dart';
import '../providers/auth_provider.dart';
import '../providers/shift_provider.dart';
import '../services/offline_sale_queue.dart';
import '../services/supabase_service.dart';
import '../services/whatsapp_service.dart';
import '../utils/company_name_helper.dart';
import '../utils/helpers.dart';
import '../utils/i18n.dart';
import '../utils/price_extension.dart';
import '../utils/shift_helper.dart';
import '../utils/whatsapp_helper.dart';
import '../widgets/custom_drawer.dart';
import '../widgets/drawer_menu_button.dart';
import '../utils/drawer_navigation.dart';
import '../theme/app_theme.dart';
import 'rejected_sales_screen.dart';

class ShiftScreen extends StatefulWidget {
  const ShiftScreen({super.key});

  @override
  State<ShiftScreen> createState() => _ShiftScreenState();
}

class _ShiftScreenState extends State<ShiftScreen> {
  /// Sales the server refused while the till was offline (services/offline_sale_queue).
  /// They are KEPT, so they are shown: a sale that disappears is worse than a sale that
  /// needs a decision.
  List<Map<String, dynamic>> _rejected = const [];

  @override
  void initState() {
    super.initState();
    // Defer the load: the provider notifies its listeners synchronously, which
    // must not happen during this screen's first build.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      context.read<ShiftProvider>().load();
      final rejected = await OfflineSaleQueue.rejectedOrders();
      if (mounted && rejected.isNotEmpty) setState(() => _rejected = rejected);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.primaryColor;
    final provider = context.watch<ShiftProvider>();
    final past = provider.history.where((s) => !s.isOpen).toList();

    return Scaffold(
      // 🧭 Reachable from every top-level screen: getting from here to another one no
      // longer means going back to the till first.
      drawer: const CustomDrawer(currentScreen: DrawerScreen.shift),
      appBar: AppBar(
        // An EXPLICIT leading keeps the back arrow: with a drawer on the Scaffold,
        // Flutter's AppBar would otherwise place its own drawer button here
        // (app_bar.dart: `if (hasDrawer) leading = DrawerButton()`), and the menu
        // button in `actions` opens the drawer instead.
        leading: const BackButton(color: Colors.white),
        title: Text(t('shiftTitle')),
        backgroundColor: primary,
        foregroundColor: Colors.white,
        elevation: 4,
        actions: const [
          // Opens the drawer WITHOUT taking the leading slot, so the back arrow stays.
          DrawerMenuButton(color: Colors.white),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => context.read<ShiftProvider>().load(),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (provider.offline) _offlineNote(),
            if (_rejected.isNotEmpty) _rejectedNote(),
            // 🕒 The one question that prevents a wrong choice: a shop that pools two
            // cash boxes into one shift can never have a correct cash-up. Asked only
            // when the company has never opened a shift, and only of somebody who can
            // change the setting.
            if (!provider.isOpen &&
                ShiftHelper.shouldAskShiftMode(
                  shiftCount: provider.history.length,
                  canManage: _canManageShifts(),
                ))
              _modeQuestionCard(),
            if (provider.isOpen)
              _openCard(provider, primary)
            else
              _closedState(provider, primary),
            // 🕒 Other drawers still open on this shop: a manager sees them and may close
            // any of them (the backend already allowed it — the screen had no way to).
            if (_canManageShifts() && provider.otherOpenShifts.isNotEmpty) ...[
              const SizedBox(height: 16),
              _otherShiftsSection(provider),
            ],
            const SizedBox(height: 20),
            Text(
              t('shiftHistory'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            if (past.isEmpty)
              Text(
                t('shiftNoHistory'),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              )
            else
              ...past.take(30).map(_historyTile),
            const SizedBox(height: 20),
            // 🕒 Owner/manager only: how many drawers the shop keeps. Refused while a
            // shift is open, and recorded in the audit log (backend).
            if (_canManageShifts()) _shiftModeTile(),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _offlineNote() => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.orange.withValues(alpha: AppAlpha.subtle),
          borderRadius: AppRadius.mediumAll,
        ),
        child: Row(children: [
          const Icon(Icons.cloud_off, size: 16, color: Colors.orange),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              t('shiftOffline'),
              style: const TextStyle(fontSize: 12, color: Colors.orange),
            ),
          ),
        ]),
      );

  /// The onboarding question. Two plain answers instead of the words "shop" and
  /// "per staff", because the answer is about a cash box, not about software.
  Widget _modeQuestionCard() => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t('shiftModeAskTitle'),
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _answerMode('shop'),
                    child: Text(
                      t('shiftModeAskShared'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _answerMode('per_staff'),
                    child: Text(
                      t('shiftModeAskSeparate'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              Text(
                t('shiftModeAskHint'),
                style: TextStyle(fontSize: 11, color: Colors.grey[600]),
              ),
            ],
          ),
        ),
      );

  Future<void> _answerMode(String mode) async {
    final error = await SupabaseService.setShiftMode(mode);
    if (!mounted) return;
    if (error == null) {
      Helpers.showToast(t('shiftModeChanged'));
      await context.read<ShiftProvider>().load();
      return;
    }
    Helpers.showToast(
      t(error == 'locked' ? 'shiftModeLocked' : 'shiftModeFailed'),
      isError: true,
    );
  }

  /// Sales the server would never accept (a validation error, a shift it could not
  /// resolve). They are kept in the outbox's `rejected` list, so the shop can see them
  /// instead of a sale quietly disappearing.
  Widget _rejectedNote() => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.red.withValues(alpha: AppAlpha.subtle),
          borderRadius: AppRadius.mediumAll,
        ),
        child: Row(children: [
          const Icon(Icons.error_outline, size: 16, color: Colors.red),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${t('shiftRejectedSales')} (${_rejected.length})',
              style: const TextStyle(fontSize: 12, color: Colors.red),
            ),
          ),
          TextButton(
            onPressed: _showRejected,
            child: Text(t('shiftRejectedView')),
          ),
        ]),
      );

  void _showRejected() {
    // A list of the sales the server refused, with one tap to send it to the manager:
    // reconciling them is a human decision this screen must not fake.
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const RejectedSalesScreen()),
    );
  }

  /// Only a manager / administrator / the owner changes how the shop holds its drawer:
  /// it is a money-control decision, not a preference.
  bool _canManageShifts() {
    final auth = context.read<AuthProvider>();
    final user = auth.currentUser;
    final role = (user?.role ?? '').toLowerCase().trim();
    return auth.isAdmin ||
        (user?.isOwner ?? false) ||
        role == 'manager' ||
        role == 'administrator' ||
        role == 'admin';
  }

  Widget _shiftModeTile() => Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.tune, size: 20),
          title: Text(t('shiftModeTitle')),
          subtitle: FutureBuilder<String?>(
            future: SupabaseService.getShiftMode(),
            builder: (ctx, snapshot) {
              final mode = snapshot.data;
              return Text(
                mode == null
                    ? t('shiftModeUnknown')
                    : t(ShiftHelper.modeLabelKey(mode)),
                style: const TextStyle(fontSize: 12),
              );
            },
          ),
          trailing: const Icon(Icons.chevron_right, size: 18),
          onTap: _chooseShiftMode,
        ),
      );

  Future<void> _chooseShiftMode() async {
    final current = await SupabaseService.getShiftMode();
    if (!mounted) return;

    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(t('shiftModeTitle')),
        children: [
          for (final mode in const ['shop', 'per_staff'])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, mode),
              child: Row(children: [
                Icon(
                  current == mode
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(t(ShiftHelper.modeLabelKey(mode)))),
              ]),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Text(
              t('shiftModeHint'),
              style: TextStyle(fontSize: 11, color: Colors.grey[600]),
            ),
          ),
        ],
      ),
    );
    if (chosen == null || chosen == current || !mounted) return;

    final error = await SupabaseService.setShiftMode(chosen);
    if (!mounted) return;
    if (error == null) {
      Helpers.showToast(t('shiftModeChanged'));
      await context.read<ShiftProvider>().load();
      return;
    }
    final key = error == 'locked'
        ? 'shiftModeLocked'
        : error == 'forbidden'
            ? 'shiftModeForbidden'
            : 'shiftModeFailed';
    Helpers.showToast(t(key), isError: true);
  }

  /// Nothing open yet: the staff member starts the till.
  Widget _closedState(ShiftProvider provider, Color primary) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.lock_open, color: primary),
              const SizedBox(width: 8),
              Text(
                t('shiftNoShift'),
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ]),
            const SizedBox(height: 8),
            Text(
              t('shiftNoShiftHint'),
              style: TextStyle(fontSize: 13, color: Colors.grey[600]),
            ),
            // 🕒 Somebody else's drawer is still open on this phone: opening a second
            // one into the same box without a count is how a shortage becomes
            // impossible to explain.
            if (provider.otherOpenShift != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: AppAlpha.subtle),
                  borderRadius: AppRadius.mediumAll,
                ),
                child: Row(children: [
                  const Icon(Icons.info_outline, size: 16, color: Colors.orange),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${provider.otherOpenShift!.staffName.isEmpty ? t('shiftTitle') : provider.otherOpenShift!.staffName}'
                      ' · ${_time(provider.otherOpenShift!.openedAt)} — '
                      '${t('shiftOtherOpenHint')}',
                      style: const TextStyle(fontSize: 12, color: Colors.orange),
                    ),
                  ),
                ]),
              ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _openDialog(provider),
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: Text(t('shiftOpen')),
                style: ElevatedButton.styleFrom(
                  backgroundColor: primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openDialog(ShiftProvider provider) async {
    final controller = TextEditingController(text: '0');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('shiftOpen')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: t('shiftOpeningFloat')),
          ),
          const SizedBox(height: 8),
          Text(
            t('shiftFloatHint'),
            style: TextStyle(fontSize: 11, color: Colors.grey[600]),
          ),
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('save')),
          ),
        ],
      ),
    );

    final floatValue =
        double.tryParse(controller.text.trim().replaceAll(',', ''));
    controller.dispose();
    if (saved != true || !mounted) return;
    if (!ShiftHelper.isValidAmount(floatValue)) {
      Helpers.showToast(t('shiftOpenFailed'), isError: true);
      return;
    }

    final ok = await provider.open(openingFloat: floatValue!);
    if (!mounted) return;
    Helpers.showToast(
      ok ? t('shiftOpened') : t('shiftAlreadyOpen'),
      isError: !ok,
    );
  }

  /// The open shift: the live Z-report plus the cash-up button.
  Widget _openCard(ShiftProvider provider, Color primary) {
    final shift = provider.current!;
    final summary = provider.summary;
    return Card(
      color: primary.withValues(alpha: AppAlpha.faint),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.timer_outlined, color: primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  t('shiftStatusOpen'),
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              _chip(t(ShiftHelper.statusKey(shift.status)), primary),
            ]),
            const SizedBox(height: 6),
            Text(
              '${t('shiftOpenedAt')}: ${_time(shift.openedAt)} · '
              '${ShiftHelper.durationLabel(shift.openedAt)}',
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
            const SizedBox(height: 14),
            if (summary != null) ...[
              Row(children: [
                Expanded(child: _metric(t('shiftSales'), summary.sales.formatted)),
                Expanded(
                    child: _metric(t('shiftCollected'), summary.collected.formatted)),
                Expanded(child: _metric(t('shiftExpectedCash'),
                    summary.expectedCash.formatted, highlight: true)),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                    child: _metric(t('shiftOnCredit'), summary.onCredit.formatted)),
                Expanded(child: _metric(t('shiftOrders'), '${summary.orderCount}')),
                // Items given back over the counter show up here too: the refund
                // is money the drawer no longer holds.
                if (summary.returnCount > 0)
                  Expanded(
                    child: _metric(t('shiftReturns'), summary.returnValue.formatted),
                  )
                else
                  const Spacer(),
              ]),
              const SizedBox(height: 8),
              Text(
                t('shiftCreditHint'),
                style: TextStyle(fontSize: 11, color: Colors.grey[600]),
              ),
              const SizedBox(height: 10),
              _lanesBlock(summary),
            ] else
              Text(
                t('shiftNoNumbers'),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: provider.loading
                      ? null
                      : () => _closeDialog(provider, summary),
                  icon: const Icon(Icons.lock_outline, size: 20),
                  label: Text(t('shiftClose')),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade600,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              // The owner's copy: send the current numbers before cashing up.
              OutlinedButton(
                onPressed:
                    summary == null ? null : () => _sendReport(summary),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                      vertical: 14, horizontal: 14),
                ),
                child: const Icon(Icons.chat_outlined, size: 20),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Future<void> _closeDialog(
    ShiftProvider provider,
    ShiftSummary? summary,
  ) async {
    final countedController = TextEditingController(
      text: summary == null ? '' : summary.expectedCash.toStringAsFixed(0),
    );
    final payoutController = TextEditingController();
    final notesController = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('shiftClose')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
            t('shiftCountHint'),
            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: countedController,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: t('shiftCounted')),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: payoutController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: t('shiftPayouts')),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: notesController,
            decoration: InputDecoration(labelText: t('shiftNotes')),
          ),
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('shiftClose')),
          ),
        ],
      ),
    );

    double? parse(TextEditingController c) {
      final text = c.text.trim().replaceAll(',', '');
      return text.isEmpty ? null : double.tryParse(text);
    }

    final counted = parse(countedController);
    final payout = parse(payoutController);
    final notes = notesController.text.trim();
    countedController.dispose();
    payoutController.dispose();
    notesController.dispose();

    if (confirmed != true || !mounted) return;
    if (!ShiftHelper.isValidAmount(counted)) {
      Helpers.showToast(t('shiftCloseFailed'), isError: true);
      return;
    }

    final frozen = await provider.close(
      cashCounted: counted!,
      cashPayouts: payout,
      notes: notes.isEmpty ? null : notes,
    );
    if (!mounted) return;
    if (frozen == null) {
      // The provider knows WHY it refused (a shift opened offline, or sales still on
      // the phone) — showing "could not close" alone would leave the cashier guessing.
      Helpers.showToast(
        t(provider.closeBlockerKey ?? 'shiftCloseFailed'),
        isError: true,
      );
      return;
    }
    Helpers.showToast(t('shiftClosed'));
    _showZReport(frozen);
  }

  /// The frozen report of the shift that was just closed.
  void _showZReport(ShiftSummary s) {
    final varianceColor = _varianceColor(s.variance);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('shiftZReport')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row(t('shiftSales'), s.sales.formatted),
            _row(t('shiftCollected'), s.collected.formatted),
            _row(t('shiftOnCredit'), s.onCredit.formatted),
            _row(t('shiftPayouts'), s.payouts.formatted),
            if (s.voidCount > 0)
              _row(
                t('shiftCorrections'),
                '${s.voidCount} · ${s.voidValue.formatted}',
              ),
            // The sale stays in `sales` (it was invoiced); what came back is its
            // own line, and the net is what the shop actually kept.
            if (s.returnCount > 0) ...[
              _row(
                t('shiftReturns'),
                '${s.returnCount} · ${s.returnUnits} · ${s.returnValue.formatted}',
              ),
              _row(t('netSales'), s.netSales.formatted),
            ],
            // Where the money is: the drawer, then the phone/bank, then the debt.
            if (ShiftHelper.visibleLanes(s.lanes).isNotEmpty) ...[
              const Divider(),
              ..._laneRows(s),
            ],
            const Divider(),
            _row(t('shiftExpectedCash'), s.expectedCash.formatted),
            _row(t('shiftCounted'), (s.counted ?? 0).formatted),
            _row(
              t('shiftVariance'),
              (s.variance ?? 0).formatted,
              color: varianceColor,
            ),
            if (s.byMethod.isNotEmpty) ...[
              const Divider(),
              ...s.byMethod.entries.map((e) => _row(e.key, e.value.formatted)),
            ],
            const SizedBox(height: 8),
            Text(
              t(ShiftHelper.varianceKey(s.variance)),
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: varianceColor,
              ),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () => _sendReport(s),
            icon: const Icon(Icons.chat_outlined, size: 18),
            label: Text(t('waSendZReport')),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('ok'))),
        ],
      ),
    );
  }

  /// Sends the Z-report on WhatsApp: to the shop's own number when it is on
  /// file, otherwise WhatsApp asks which contact to send it to.
  Future<void> _sendReport(ShiftSummary summary) async {
    final shift = context.read<ShiftProvider>().current;
    final company = await CompanyNameHelper.resolve();
    final prefs = await SharedPreferences.getInstance();
    final shopPhone = prefs.getString('company_phone');

    final message = WhatsAppHelper.message(
      title: t('waTitleZReport'),
      subtitle: shift == null
          ? company
          : '${company == null ? '' : '$company · '}'
              '${shift.staffName} · ${_time(shift.openedAt)} → '
              '${_time(shift.closedAt)}',
      rows: WhatsAppHelper.rows([
        WhatsAppHelper.row(t('shiftSales'), summary.sales.formatted),
        WhatsAppHelper.row(t('shiftCollected'), summary.collected.formatted),
        WhatsAppHelper.row(t('shiftOnCredit'), summary.onCredit.formatted),
        WhatsAppHelper.row(t('shiftPayouts'), summary.payouts.formatted),
        WhatsAppHelper.row(t('shiftOrders'), '${summary.orderCount}'),
        WhatsAppHelper.row(t('shiftCounted'), (summary.counted ?? 0).formatted),
        if (summary.voidCount > 0)
          WhatsAppHelper.row(
            t('shiftCorrections'),
            '${summary.voidCount} · ${summary.voidValue.formatted}',
          ),
        if (summary.returnCount > 0)
          WhatsAppHelper.row(
            t('shiftReturns'),
            '${summary.returnCount} · ${summary.returnUnits} · '
                '${summary.returnValue.formatted}',
          ),
        // The pots, so the owner sees the drawer is only part of the money.
        for (final lane in ShiftHelper.visibleLanes(summary.lanes))
          WhatsAppHelper.row(
            t(ShiftHelper.laneLabelKey(lane)),
            summary.lanes[lane]!.net.formatted,
          ),
      ]),
      totalLabel: t('shiftExpectedCash'),
      totalValue: summary.expectedCash.formatted,
      notes: [
        '${t('shiftVariance')}: ${(summary.variance ?? 0).formatted}'
            ' (${t(ShiftHelper.varianceKey(summary.variance))})',
      ],
      footer: '${t('waSentBy')} ${company ?? 'Drink Quick Cal'}',
    );

    final ok = WhatsAppService.hasNumber(shopPhone)
        ? await WhatsAppService.send(phone: shopPhone, message: message)
        : await WhatsAppService.share(message: message);
    if (!mounted || ok) return;
    Helpers.showToast(t('waUnavailable'), isError: true);
  }

  Widget _row(String label, String value, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ]),
      );

  Color _varianceColor(double? variance) {
    if (ShiftHelper.balanced(variance)) return Colors.green;
    return ShiftHelper.isShort(variance) ? Colors.red : Colors.orange;
  }

  /// The pots of money, one row each: the drawer plus the money already at the
  /// phone/bank, plus what went on credit. Only the cash row is ever counted — the
  /// others carry no variance and are never added to the expected cash.
  List<Widget> _laneRows(ShiftSummary summary) => [
        for (final lane in ShiftHelper.visibleLanes(summary.lanes))
          _row(
            t(ShiftHelper.laneLabelKey(lane)),
            summary.lanes[lane]!.net.formatted,
          ),
      ];

  Widget _lanesBlock(ShiftSummary summary) {
    final rows = _laneRows(summary);
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t('shiftLanesTitle'),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: Colors.grey[700],
          ),
        ),
        const SizedBox(height: 4),
        ...rows,
        const SizedBox(height: 4),
        Text(
          t('shiftLanesHint'),
          style: TextStyle(fontSize: 10, color: Colors.grey[600]),
        ),
      ],
    );
  }

  Widget _chip(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: AppAlpha.subtle),
          borderRadius: AppRadius.mediumAll,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
      );

  /// Other open drawers on this shop, for a manager: the numbers before closing one.
  Widget _otherShiftsSection(ShiftProvider provider) {
    final shifts = provider.otherOpenShifts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t('shiftOthersTitle'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        for (final shift in shifts)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.point_of_sale, size: 20),
              title: Text(
                shift.staffName.isEmpty ? t('shiftTitle') : shift.staffName,
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                '${_time(shift.openedAt)} · '
                '${ShiftHelper.durationLabel(shift.openedAt)}',
                style: TextStyle(fontSize: 11, color: Colors.grey[600]),
              ),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: () => _closeOtherShift(provider, shift),
            ),
          ),
      ],
    );
  }

  /// Close somebody else's drawer: show its live numbers, count the cash, then close.
  /// The server re-checks the permission (a cashier may only close their own).
  Future<void> _closeOtherShift(ShiftProvider provider, Shift shift) async {
    final summary = await provider.summaryFor(shift.id);
    if (!mounted) return;

    final countedController = TextEditingController(
      text: summary == null ? '' : summary.expectedCash.toStringAsFixed(0),
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          '${t('shiftClose')} · '
          '${shift.staffName.isEmpty ? t('shiftTitle') : shift.staffName}',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (summary != null) ...[
              _row(t('shiftSales'), summary.sales.formatted),
              _row(t('shiftExpectedCash'), summary.expectedCash.formatted),
              const Divider(),
            ],
            TextField(
              controller: countedController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: t('shiftCounted'),
                helperText: t('shiftCountHint'),
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('shiftClose')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final counted = double.tryParse(countedController.text.trim());
    if (!ShiftHelper.isValidAmount(counted)) {
      Helpers.showToast(t('shiftCloseFailed'), isError: true);
      return;
    }

    final frozen =
        await provider.closeOtherShift(shift.id, cashCounted: counted!);
    if (!mounted) return;
    if (frozen == null) {
      Helpers.showToast(
        t(provider.closeBlockerKey ?? 'shiftCloseFailed'),
        isError: true,
      );
      return;
    }
    Helpers.showToast(t('shiftClosed'));
    _showZReport(frozen);
  }

  Widget _historyTile(Shift shift) {
    final variance = shift.variance;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        dense: true,
        leading:
            Icon(Icons.check_circle_outline, color: _varianceColor(variance)),
        title: Text(
          shift.staffName.isEmpty ? t('shiftTitle') : shift.staffName,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          '${_time(shift.openedAt)} → ${_time(shift.closedAt)} · '
          '${ShiftHelper.durationLabel(shift.openedAt, closedAt: shift.closedAt)}',
          style: TextStyle(fontSize: 11, color: Colors.grey[600]),
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              shift.totalSales.formatted,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
            ),
            Text(
              '${t(ShiftHelper.varianceKey(variance))} '
              '${variance == null ? '' : variance.formatted}',
              style: TextStyle(fontSize: 11, color: _varianceColor(variance)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metric(String label, String value, {bool highlight = false}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 11, color: Colors.grey[600])),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: highlight ? Colors.red : null,
            ),
          ),
        ],
      );

  String _time(DateTime? value) =>
      value == null ? '-' : DateFormat('MMM d, HH:mm').format(value);
}