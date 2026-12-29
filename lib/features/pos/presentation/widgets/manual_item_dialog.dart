import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/value_objects.dart';

/// Prompts cashier/manager to add a non-catalog manual/service line item.
Future<CartLineDraft?> showManualItemDialog({
  required BuildContext context,
  required RegionalCurrency currency,
}) {
  return showHishabAdaptiveSheetOrDialog<CartLineDraft>(
    context: context,
    title: 'Add Manual / Service Item',
    subtitle: 'Manual items commit as non-inventory lines cleanly even in Strict Stock mode.',
    desktopMaxWidth: 460,
    bodyBuilder: (modalCtx) =>
        _ManualItemFormBody(modalCtx: modalCtx, currency: currency),
  );
}

class _ManualItemFormBody extends StatefulWidget {
  const _ManualItemFormBody({required this.modalCtx, required this.currency});

  final BuildContext modalCtx;
  final RegionalCurrency currency;

  @override
  State<_ManualItemFormBody> createState() => _ManualItemFormBodyState();
}

class _ManualItemFormBodyState extends State<_ManualItemFormBody> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController(text: '1');
  final _unitCtrl = TextEditingController(text: 'pcs');
  final _priceCtrl = TextEditingController();
  final _discountCtrl = TextEditingController(text: '0');
  final _taxPctCtrl = TextEditingController(text: '0');

  @override
  void dispose() {
    _nameCtrl.dispose();
    _qtyCtrl.dispose();
    _unitCtrl.dispose();
    _priceCtrl.dispose();
    _discountCtrl.dispose();
    _taxPctCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final qtyScaled = UnitConversionCalculator.parseQtyToScaled(_qtyCtrl.text);
    final unitPricePaisa = UnitConversionCalculator.parseMoneyToPaisa(
      _priceCtrl.text,
    );
    final discPaisa = UnitConversionCalculator.parseMoneyToPaisa(
      _discountCtrl.text,
    );
    final taxPct = double.tryParse(_taxPctCtrl.text.trim()) ?? 0;
    final taxBps = (taxPct * 100).round().clamp(0, 10000);
    final unitSym = _unitCtrl.text.trim().isEmpty
        ? 'pcs'
        : _unitCtrl.text.trim();

    Navigator.of(widget.modalCtx).pop(
      CartLineDraft(
        lineKey: 'manual_${const Uuid().v4()}',
        productName: _nameCtrl.text.trim(),
        variantName: 'Manual Item',
        unitSymbol: unitSym,
        qtyScaled: qtyScaled,
        unitPricePaisa: unitPricePaisa,
        originalUnitPricePaisa: unitPricePaisa,
        discountKind: DiscountKind.fixedPaisa,
        discountValue: discPaisa,
        taxRateBps: taxBps,
        trackInventory: false,
        isManualItem: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HishabTextField(
            label: 'Item / Service Description',
            hintText: 'e.g. Delivery Charge, Custom Stitching, Loose Rice',
            controller: _nameCtrl,
            prefixIcon: LucideIcons.penLine,
            validator: HishabValidators.requiredText('Description is required'),
          ),
          const SizedBox(height: HishabSpacing.sm),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: HishabTextField(
                  label: 'Qty',
                  controller: _qtyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  tabularNumbers: true,
                  validator: HishabValidators.positiveAmount(
                    requiredMessage: 'Qty required',
                    invalidMessage: 'Qty > 0',
                  ),
                ),
              ),
              const SizedBox(width: HishabSpacing.sm),
              Expanded(
                child: HishabTextField(label: 'Unit', controller: _unitCtrl),
              ),
              const SizedBox(width: HishabSpacing.sm),
              Expanded(
                flex: 2,
                child: HishabCurrencyField(
                  label: 'Unit Price (${widget.currency.symbol})',
                  controller: _priceCtrl,
                  validator: HishabValidators.positiveAmount(
                    requiredMessage: 'Price required',
                    invalidMessage: 'Price > 0',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: HishabSpacing.sm),
          Row(
            children: [
              Expanded(
                child: HishabCurrencyField(
                  label: 'Line Discount (${widget.currency.symbol})',
                  controller: _discountCtrl,
                ),
              ),
              const SizedBox(width: HishabSpacing.sm),
              Expanded(
                child: HishabTextField(
                  label: 'VAT / Tax (%)',
                  controller: _taxPctCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  tabularNumbers: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: HishabSpacing.lg),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(widget.modalCtx).pop(),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Add to Cart',
                icon: LucideIcons.plus,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
