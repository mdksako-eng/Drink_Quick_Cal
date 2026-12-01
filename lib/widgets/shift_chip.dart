// widgets/shift_chip.dart
// The till's drawer, in one line: is a shift open, how long has it been running, and
// what should be in the box — or one tap to open it.
//
// WHY IT IS ON THE CALCULATOR: a sale with no open shift is refused by the server
// (409 SHIFT_REQUIRED). Without this chip the cashier finds out at the end of the sale
// and has to go hunting in the drawer menu; with it, the missing shift is one tap away
// and the float is prefilled with what the last cash-up counted.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/shift_provider.dart';
import '../screens/shift_screen.dart';
import '../theme/app_theme.dart';
import '../utils/helpers.dart';
import '../utils/i18n.dart';
import '../utils/price_extension.dart';
import '../utils/shift_helper.dart';

class ShiftChip extends StatefulWidget {
  const ShiftChip({super.key});

  @override
  State<ShiftChip> createState() => _ShiftChipState();
}

class _ShiftChipState extends State<ShiftChip> {
  @override
  void initState() {
    super.initState();
    // A cold start with no network still needs the chip, so the state is read once off
    // the frame (the provider notifies synchronously, which must not happen in build).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final provider = context.read<ShiftProvider>();
      if (!provider.loading && provider.current == null) {
        provider.load();
      }
    });
  }

  Future<void> _openShift() async {
    final provider = context.read<ShiftProvider>();
    final controller = TextEditingController(
      text: ShiftHelper.suggestedFloat(provider.history).toStringAsFixed(0),
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('shiftOpen')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: t('shiftOpeningFloat'),
                helperText: t('shiftFloatHint'),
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
            child: Text(t('shiftOpen')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final amount = double.tryParse(controller.text.trim()) ?? 0;
    final opened = await provider.open(openingFloat: amount);
    if (!mounted) return;
    if (!opened) {
      // A refusal (already open, someone else's shift…) has a sentence of its own.
      Helpers.showToast(
        t(provider.closeBlockerKey ?? 'shiftOpenFailed'),
        isError: true,
      );
    }
  }

  void _goToShift() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ShiftScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ShiftProvider>();
    final shift = provider.current;
    final open = provider.isOpen;
    final summary = provider.summary;
    final theme = Theme.of(context);
    final myId = context.read<AuthProvider>().currentUser?.id ?? '';

    // In shop mode the shift may be a colleague's: naming them is the honest label, and
    // it stops a second cashier thinking the drawer is theirs alone.
    final owner = shift?.staffName ?? '';
    final someoneElse = open &&
        owner.isNotEmpty &&
        shift != null &&
        '${shift.staffUserId}' != myId;

    final color = open ? Colors.green.shade700 : Colors.orange.shade800;
    final label = open
        ? '${someoneElse ? owner : t('shiftStatusOpen')} · '
            '${ShiftHelper.durationLabel(shift?.openedAt)}'
            '${summary == null ? '' : ' · ${summary.expectedCash.formatted}'}'
        // The drawer is closed: say what that means for the next sale.
        : '${t('shiftNoShift')} · ${t('shiftRequiredToSell')}';

    return Material(
      color: color.withValues(alpha: AppAlpha.subtle),
      borderRadius: AppRadius.mediumAll,
      child: InkWell(
        borderRadius: AppRadius.mediumAll,
        onTap: open ? _goToShift : _openShift,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                open ? Icons.schedule : Icons.warning_amber_rounded,
                size: 18,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: theme.brightness == Brightness.dark
                        ? Colors.white
                        : color,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                open ? t('shiftTitle') : t('shiftOpen'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: color),
            ],
          ),
        ),
      ),
    );
  }
}
