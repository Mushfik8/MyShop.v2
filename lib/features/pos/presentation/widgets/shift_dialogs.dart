import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../../core/state/app_database_provider.dart';

class CartDiscountVatResult {
  const CartDiscountVatResult({
    required this.discountKind,
    required this.discountValue,
    required this.taxRateBps,
    required this.taxInclusive,
  });

  final DiscountKind discountKind;
  final int discountValue;
  final int taxRateBps;
  final bool taxInclusive;
}

Future<CartDiscountVatResult?> showCartDiscountVatDialog({
  required BuildContext context,
  required RegionalCurrency currency,
  required DiscountKind initialKind,
  required int initialValue,
  required int initialTaxRateBps,
  required bool initialTaxInclusive,
  required int roleMaxDiscountBps,
}) {
  return showHishabAdaptiveSheetOrDialog<CartDiscountVatResult>(
    context: context,
    title: 'Cart Discount & VAT',
    subtitle:
        'Your role discount limit: ${(roleMaxDiscountBps / 100.0).toStringAsFixed(1)}% (higher discounts require Supervisor PIN at checkout).',
    desktopMaxWidth: 440,
    bodyBuilder: (modalCtx) => _CartDiscountVatBody(
      modalCtx: modalCtx,
      currency: currency,
      initialKind: initialKind,
      initialValue: initialValue,
      initialTaxRateBps: initialTaxRateBps,
      initialTaxInclusive: initialTaxInclusive,
    ),
  );
}

class _CartDiscountVatBody extends StatefulWidget {
  const _CartDiscountVatBody({
    required this.modalCtx,
    required this.currency,
    required this.initialKind,
    required this.initialValue,
    required this.initialTaxRateBps,
    required this.initialTaxInclusive,
  });

  final BuildContext modalCtx;
  final RegionalCurrency currency;
  final DiscountKind initialKind;
  final int initialValue;
  final int initialTaxRateBps;
  final bool initialTaxInclusive;

  @override
  State<_CartDiscountVatBody> createState() => _CartDiscountVatBodyState();
}

class _CartDiscountVatBodyState extends State<_CartDiscountVatBody> {
  late DiscountKind _kind = widget.initialKind;
  late final _discCtrl = TextEditingController(
    text: widget.initialKind == DiscountKind.percentBps
        ? (widget.initialValue / 100.0).toStringAsFixed(1)
        : (widget.initialValue / 100.0).toStringAsFixed(2),
  );
  late final _taxCtrl = TextEditingController(
    text: (widget.initialTaxRateBps / 100.0).toStringAsFixed(1),
  );
  late bool _taxInclusive = widget.initialTaxInclusive;

  @override
  void dispose() {
    _discCtrl.dispose();
    _taxCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HishabDropdownField<DiscountKind>(
          label: 'Cart Discount Type',
          value: _kind,
          items: [
            DropdownMenuItem(
              value: DiscountKind.fixedPaisa,
              child: Text('Fixed Amount (${widget.currency.symbol})'),
            ),
            const DropdownMenuItem(
              value: DiscountKind.percentBps,
              child: Text('Percentage (%)'),
            ),
          ],
          onChanged: (k) {
            if (k != null) setState(() => _kind = k);
          },
        ),
        const SizedBox(height: HishabSpacing.sm),
        HishabCurrencyField(
          label: _kind == DiscountKind.percentBps
              ? 'Discount (%)'
              : 'Discount Amount (${widget.currency.symbol})',
          controller: _discCtrl,
        ),
        const SizedBox(height: HishabSpacing.sm),
        HishabTextField(
          label: 'Default Cart VAT / Tax (%)',
          controller: _taxCtrl,
          tabularNumbers: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        SwitchListTile.adaptive(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Tax Inclusive Pricing (VAT included in selling price)',
          ),
          value: _taxInclusive,
          onChanged: (v) => setState(() => _taxInclusive = v),
        ),
        const SizedBox(height: HishabSpacing.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            HishabSecondaryButton(
              label: 'Cancel',
              onPressed: () => Navigator.of(widget.modalCtx).pop(),
            ),
            const SizedBox(width: HishabSpacing.xs),
            HishabPrimaryButton(
              label: 'Apply',
              icon: LucideIcons.check,
              onPressed: () {
                final val = _kind == DiscountKind.percentBps
                    ? ((double.tryParse(_discCtrl.text.trim()) ?? 0) * 100)
                          .round()
                          .clamp(0, 10000)
                    : UnitConversionCalculator.parseMoneyToPaisa(
                        _discCtrl.text,
                      );
                final taxBps =
                    ((double.tryParse(_taxCtrl.text.trim()) ?? 0) * 100)
                        .round()
                        .clamp(0, 10000);
                Navigator.of(widget.modalCtx).pop(
                  CartDiscountVatResult(
                    discountKind: _kind,
                    discountValue: val,
                    taxRateBps: taxBps,
                    taxInclusive: _taxInclusive,
                  ),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

Future<CashShiftEntity?> showOpenShiftDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
}) {
  final curr = RegionalCurrency.fromCode(session.business.currencyCode);
  final floatCtrl = TextEditingController(text: '0');
  final noteCtrl = TextEditingController();
  return showHishabAdaptiveSheetOrDialog<CashShiftEntity>(
    context: context,
    title: 'Open Cash Shift',
    subtitle: 'Store: ${session.activeStore.name}',
    desktopMaxWidth: 420,
    bodyBuilder: (modalCtx) => _AsyncActionSheetBody(
      modalCtx: modalCtx,
      confirmLabel: 'Open Shift',
      child: Column(
        children: [
          HishabCurrencyField(
            label: 'Opening Cash Float (${curr.symbol})',
            controller: floatCtrl,
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Opening Note (Optional)',
            controller: noteCtrl,
          ),
        ],
      ),
      onExecute: () async {
        final repo = await ref.read(posRepositoryProvider.future);
        return repo.openCashShift(
          session: session,
          openingCashPaisa: UnitConversionCalculator.parseMoneyToPaisa(
            floatCtrl.text,
          ),
          notes: noteCtrl.text,
        );
      },
    ),
  );
}

Future<CashShiftEntity?> showCloseShiftDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required CashShiftEntity shift,
}) {
  final curr = RegionalCurrency.fromCode(session.business.currencyCode);
  final countedCtrl = TextEditingController(
    text: (shift.expectedCashPaisa / 100.0).toStringAsFixed(2),
  );
  final noteCtrl = TextEditingController();
  return showHishabAdaptiveSheetOrDialog<CashShiftEntity>(
    context: context,
    title: 'Close Cash Shift',
    subtitle:
        'Expected Drawer Cash: ${curr.symbol}${(shift.expectedCashPaisa / 100.0).toStringAsFixed(2)}',
    desktopMaxWidth: 440,
    bodyBuilder: (modalCtx) => _AsyncActionSheetBody(
      modalCtx: modalCtx,
      confirmLabel: 'Close & Reconcile Shift',
      child: Column(
        children: [
          HishabCurrencyField(
            label: 'Counted Physical Cash (${curr.symbol})',
            controller: countedCtrl,
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Closing Note / Variance Explanation',
            controller: noteCtrl,
          ),
        ],
      ),
      onExecute: () async {
        final repo = await ref.read(posRepositoryProvider.future);
        return repo.closeCashShift(
          session: session,
          shiftId: shift.id,
          countedCashPaisa: UnitConversionCalculator.parseMoneyToPaisa(
            countedCtrl.text,
          ),
          notes: noteCtrl.text,
        );
      },
    ),
  );
}

Future<CashShiftEntity?> showDrawerMovementDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required CashShiftEntity shift,
  required CashDrawerMovementType type,
}) {
  final curr = RegionalCurrency.fromCode(session.business.currencyCode);
  final amtCtrl = TextEditingController();
  final reasonCtrl = TextEditingController();
  return showHishabAdaptiveSheetOrDialog<CashShiftEntity>(
    context: context,
    title: type == CashDrawerMovementType.payIn
        ? 'Cash Drawer Pay-In'
        : 'Cash Drawer Pay-Out',
    desktopMaxWidth: 420,
    bodyBuilder: (modalCtx) => _AsyncActionSheetBody(
      modalCtx: modalCtx,
      confirmLabel: 'Record Movement',
      child: Column(
        children: [
          HishabCurrencyField(
            label: 'Amount (${curr.symbol})',
            controller: amtCtrl,
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Reason (Required)',
            hintText: type == CashDrawerMovementType.payIn
                ? 'e.g. Change float added'
                : 'e.g. Petty tea/cleaning drop',
            controller: reasonCtrl,
          ),
        ],
      ),
      onExecute: () async {
        final repo = await ref.read(posRepositoryProvider.future);
        return repo.recordCashDrawerMovement(
          session: session,
          shiftId: shift.id,
          type: type,
          amountPaisa: UnitConversionCalculator.parseMoneyToPaisa(amtCtrl.text),
          reason: reasonCtrl.text,
        );
      },
    ),
  );
}

class _AsyncActionSheetBody<T> extends StatefulWidget {
  const _AsyncActionSheetBody({
    required this.modalCtx,
    required this.confirmLabel,
    required this.child,
    required this.onExecute,
  });

  final BuildContext modalCtx;
  final String confirmLabel;
  final Widget child;
  final Future<T> Function() onExecute;

  @override
  State<_AsyncActionSheetBody<T>> createState() =>
      _AsyncActionSheetBodyState<T>();
}

class _AsyncActionSheetBodyState<T> extends State<_AsyncActionSheetBody<T>> {
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          Text(
            _error!,
            style: HishabTypography.bodyCompact.copyWith(color: colors.error),
          ),
          const SizedBox(height: HishabSpacing.sm),
        ],
        widget.child,
        const SizedBox(height: HishabSpacing.lg),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            HishabSecondaryButton(
              label: 'Cancel',
              onPressed: _busy
                  ? null
                  : () => Navigator.of(widget.modalCtx).pop(),
            ),
            const SizedBox(width: HishabSpacing.xs),
            HishabPrimaryButton(
              label: widget.confirmLabel,
              icon: LucideIcons.check,
              isLoading: _busy,
              onPressed: () async {
                setState(() {
                  _busy = true;
                  _error = null;
                });
                try {
                  final result = await widget.onExecute();
                  if (widget.modalCtx.mounted) {
                    Navigator.of(widget.modalCtx).pop(result);
                  }
                } on Object catch (e) {
                  if (mounted) {
                    setState(() {
                      _busy = false;
                      _error = e.toString();
                    });
                  }
                }
              },
            ),
          ],
        ),
      ],
    );
  }
}
