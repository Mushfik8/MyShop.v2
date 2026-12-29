import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/rbac_permissions.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../auth/presentation/supervisor_override_dialog.dart';
import 'touch_numpad_dialog.dart';

class CartLineEditResult {
  const CartLineEditResult({
    required this.updatedLine,
    this.supervisorOverrideUserId,
    this.supervisorOverrideReason,
  });

  final CartLineDraft updatedLine;
  final String? supervisorOverrideUserId;
  final String? supervisorOverrideReason;
}

Future<CartLineEditResult?> showCartLineEditDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required CartLineDraft line,
  ProductAggregate? product,
}) {
  return showHishabAdaptiveSheetOrDialog<CartLineEditResult>(
    context: context,
    title: line.productName,
    subtitle: line.isManualItem
        ? 'Manual Item Line'
        : 'SKU: ${line.sku ?? product?.primarySku ?? '-'}',
    desktopMaxWidth: 500,
    bodyBuilder: (modalCtx) => _CartLineEditBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      line: line,
      product: product,
    ),
  );
}

class _CartLineEditBody extends StatefulWidget {
  const _CartLineEditBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    required this.line,
    required this.product,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final CartLineDraft line;
  final ProductAggregate? product;

  @override
  State<_CartLineEditBody> createState() => _CartLineEditBodyState();
}

class _CartLineEditBodyState extends State<_CartLineEditBody> {
  late final _qtyCtrl = TextEditingController(
    text: UnitConversionCalculator.formatScaledQty(widget.line.qtyScaled),
  );
  late final _priceCtrl = TextEditingController(
    text: (widget.line.unitPricePaisa / 100.0).toStringAsFixed(2),
  );
  late DiscountKind _discountKind = widget.line.discountKind;
  late final _discCtrl = TextEditingController(
    text: widget.line.discountKind == DiscountKind.percentBps
        ? (widget.line.discountValue / 100.0).toStringAsFixed(1)
        : (widget.line.discountValue / 100.0).toStringAsFixed(2),
  );
  late final _taxCtrl = TextEditingController(
    text: (widget.line.taxRateBps / 100.0).toStringAsFixed(1),
  );

  late String? _selectedUnitId = widget.line.unitId;
  late String _selectedUnitSymbol = widget.line.unitSymbol;
  late int _selectedUnitMultiplier = widget.line.unitMultiplierScaled;
  late String? _selectedBatchId = widget.line.batchId;
  late String? _selectedBatchNumber = widget.line.batchNumber;

  String? _supervisorId;
  String? _supervisorReason;
  String? _error;

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _priceCtrl.dispose();
    _discCtrl.dispose();
    _taxCtrl.dispose();
    super.dispose();
  }

  List<_UnitChoice> _unitChoices() {
    final p = widget.product;
    if (p == null) {
      return [
        _UnitChoice(
          unitId: widget.line.unitId,
          symbol: widget.line.unitSymbol,
          factorScaled: widget.line.unitMultiplierScaled,
        ),
      ];
    }
    final list = <_UnitChoice>[
      _UnitChoice(
        unitId: p.baseUnit?.id,
        symbol: p.baseUnit?.symbol ?? 'pcs',
        factorScaled: ScaledQty.scale,
      ),
    ];
    for (final conv in p.unitConversions) {
      if (conv.unitId != p.baseUnit?.id) {
        list.add(
          _UnitChoice(
            unitId: conv.unitId,
            symbol: conv.unitSymbol,
            factorScaled: conv.factorToBaseScaled,
          ),
        );
      }
    }
    return list;
  }

  List<ProductBatchBalanceEntity> _batches() {
    final p = widget.product;
    if (p == null) return const [];
    final ss = p.storeStocks
        .where((s) => s.storeId == widget.session.activeStore.id)
        .firstOrNull;
    if (ss == null) return const [];
    return ss.batches
        .where(
          (b) => b.variantId == widget.line.variantId && b.onHandQtyScaled > 0,
        )
        .toList();
  }

  Future<void> _save() async {
    try {
      final qtyScaled = UnitConversionCalculator.parseQtyToScaled(
        _qtyCtrl.text,
      );
      if (qtyScaled <= 0) {
        setState(() => _error = 'Quantity must be greater than zero');
        return;
      }
      final newUnitPrice = UnitConversionCalculator.parseMoneyToPaisa(
        _priceCtrl.text,
      );
      final discVal = _discountKind == DiscountKind.percentBps
          ? ((double.tryParse(_discCtrl.text.trim()) ?? 0) * 100).round().clamp(
              0,
              10000,
            )
          : UnitConversionCalculator.parseMoneyToPaisa(_discCtrl.text);
      final taxBps = ((double.tryParse(_taxCtrl.text.trim()) ?? 0) * 100)
          .round()
          .clamp(0, 10000);

      final expectedOrigPrice =
          (!widget.line.isManualItem && widget.product != null)
          ? (((widget.product!.variants
                            .firstWhere(
                              (v) => v.id == widget.line.variantId,
                              orElse: () => widget.product!.primaryVariant,
                            )
                            .sellingPricePaisa *
                        _selectedUnitMultiplier) +
                    (ScaledQty.scale ~/ 2)) ~/
                ScaledQty.scale)
          : widget.line.originalUnitPricePaisa;

      if (!widget.line.isManualItem &&
          newUnitPrice != expectedOrigPrice &&
          !widget.session.hasPermission(HishabPermission.posPriceOverride) &&
          _supervisorId == null) {
        final sup = await showSupervisorOverrideDialog(
          context: context,
          ref: widget.ref,
          currentSession: widget.session,
          requiredPermission: HishabPermission.posPriceOverride,
          actionTitle: 'Price Override for ${widget.line.productName}',
        );
        if (sup == null) return;
        _supervisorId = sup.id;
        _supervisorReason = 'POS line price override';
      }

      final updated = CartLineDraft(
        lineKey: widget.line.lineKey,
        productId: widget.line.productId,
        variantId: widget.line.variantId,
        batchId: _selectedBatchId,
        batchNumber: _selectedBatchNumber,
        unitId: _selectedUnitId,
        unitSymbol: _selectedUnitSymbol,
        unitMultiplierScaled: _selectedUnitMultiplier,
        productName: widget.line.productName,
        variantName: widget.line.variantName,
        sku: widget.line.sku,
        qtyScaled: qtyScaled,
        unitPricePaisa: newUnitPrice,
        originalUnitPricePaisa: expectedOrigPrice,
        discountKind: _discountKind,
        discountValue: discVal,
        taxRateBps: taxBps,
        trackInventory: widget.line.trackInventory,
        isManualItem: widget.line.isManualItem,
      );

      if (widget.modalCtx.mounted) {
        Navigator.of(widget.modalCtx).pop(
          CartLineEditResult(
            updatedLine: updated,
            supervisorOverrideUserId: _supervisorId,
            supervisorOverrideReason: _supervisorReason,
          ),
        );
      }
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final curr = RegionalCurrency.fromCode(
      widget.session.business.currencyCode,
    );
    final units = _unitChoices();
    final batches = _batches();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          Text(
            _error!,
            style: HishabTypography.bodyCompact.copyWith(color: colors.error),
          ),
          const SizedBox(height: HishabSpacing.xs),
        ],
        Row(
          children: [
            Expanded(
              child: HishabTextField(
                label: 'Quantity',
                controller: _qtyCtrl,
                tabularNumbers: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                suffixIcon: IconButton(
                  icon: const Icon(LucideIcons.grid2x2, size: 16),
                  tooltip: 'Touch Numpad',
                  onPressed: () async {
                    final v = await showTouchNumpadModal(
                      context: context,
                      title: 'Enter Quantity',
                      initialValue: _qtyCtrl.text,
                      unitSuffix: _selectedUnitSymbol,
                    );
                    if (v != null && mounted) {
                      setState(() => _qtyCtrl.text = v);
                    }
                  },
                ),
              ),
            ),
            if (units.length > 1) ...[
              const SizedBox(width: HishabSpacing.sm),
              Expanded(
                child: HishabDropdownField<String?>(
                  label: 'Sell Unit',
                  value: _selectedUnitId,
                  items: units
                      .map(
                        (u) => DropdownMenuItem<String?>(
                          value: u.unitId,
                          child: Text(u.symbol),
                        ),
                      )
                      .toList(),
                  onChanged: (uid) {
                    final match = units.firstWhere((u) => u.unitId == uid);
                    setState(() {
                      _selectedUnitId = match.unitId;
                      _selectedUnitSymbol = match.symbol;
                      _selectedUnitMultiplier = match.factorScaled;
                      if (!widget.line.isManualItem && widget.product != null) {
                        final basePrice = widget.product!.variants
                            .firstWhere(
                              (v) => v.id == widget.line.variantId,
                              orElse: () => widget.product!.primaryVariant,
                            )
                            .sellingPricePaisa;
                        final converted =
                            ((basePrice * match.factorScaled) +
                                (ScaledQty.scale ~/ 2)) ~/
                            ScaledQty.scale;
                        _priceCtrl.text = (converted / 100.0).toStringAsFixed(
                          2,
                        );
                      }
                    });
                  },
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: HishabSpacing.sm),
        Row(
          children: [
            Expanded(
              child: HishabCurrencyField(
                label: 'Unit Price (${curr.symbol})',
                controller: _priceCtrl,
              ),
            ),
            const SizedBox(width: HishabSpacing.sm),
            Expanded(
              child: HishabTextField(
                label: 'VAT (%)',
                controller: _taxCtrl,
                tabularNumbers: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: HishabDropdownField<DiscountKind>(
                label: 'Discount Type',
                value: _discountKind,
                items: [
                  DropdownMenuItem(
                    value: DiscountKind.fixedPaisa,
                    child: Text('Fixed (${curr.symbol})'),
                  ),
                  const DropdownMenuItem(
                    value: DiscountKind.percentBps,
                    child: Text('Percentage (%)'),
                  ),
                ],
                onChanged: (k) {
                  if (k != null) setState(() => _discountKind = k);
                },
              ),
            ),
            const SizedBox(width: HishabSpacing.sm),
            Expanded(
              child: HishabCurrencyField(
                label: _discountKind == DiscountKind.percentBps
                    ? 'Discount (%)'
                    : 'Discount (${curr.symbol})',
                controller: _discCtrl,
              ),
            ),
          ],
        ),
        if (batches.isNotEmpty) ...[
          const SizedBox(height: HishabSpacing.sm),
          HishabDropdownField<String?>(
            label: 'Batch (FEFO)',
            value: _selectedBatchId,
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('Auto FEFO (Nearest Expiry First)'),
              ),
              for (final b in batches)
                DropdownMenuItem<String?>(
                  value: b.batchId,
                  child: Text(
                    '${b.batchNumber} (${UnitConversionCalculator.formatScaledQty(b.onHandQtyScaled)})'
                    '${b.expiryDateMs != null ? ' · Exp ${DateFormat('MMM yy').format(DateTime.fromMillisecondsSinceEpoch(b.expiryDateMs!, isUtc: true))}' : ''}',
                  ),
                ),
            ],
            onChanged: (id) {
              setState(() {
                _selectedBatchId = id;
                _selectedBatchNumber = id == null
                    ? null
                    : batches.firstWhere((b) => b.batchId == id).batchNumber;
              });
            },
          ),
        ],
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
              label: 'Apply Line',
              icon: LucideIcons.check,
              onPressed: _save,
            ),
          ],
        ),
      ],
    );
  }
}

class _UnitChoice {
  const _UnitChoice({
    required this.unitId,
    required this.symbol,
    required this.factorScaled,
  });

  final String? unitId;
  final String symbol;
  final int factorScaled;
}
