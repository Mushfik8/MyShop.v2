import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/finance_models.dart';
import '../../../../core/domain/rbac_permissions.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../../core/state/app_database_provider.dart';

Future<StockAuditRecord?> showStockAuditDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required List<ProductAggregate> products,
  String? initialStoreId,
}) {
  return showHishabAdaptiveSheetOrDialog<StockAuditRecord>(
    context: context,
    title: 'New Physical Stock Audit',
    subtitle: 'Count actual shelf quantities to post inventory shrinkage or surplus adjustments.',
    desktopMaxWidth: 760,
    bodyBuilder: (modalCtx) => _StockAuditDialogBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      products: products,
      initialStoreId: initialStoreId,
    ),
  );
}

class _AuditRowDraft {
  _AuditRowDraft({
    required this.product,
    required this.variant,
    this.batchId,
    this.batchNumber,
    required this.systemQtyScaled,
    required this.unitCostPaisa,
    required this.qtyCtrl,
    required this.noteCtrl,
  });

  final ProductAggregate product;
  final ProductVariantEntity variant;
  final String? batchId;
  final String? batchNumber;
  final int systemQtyScaled;
  final int unitCostPaisa;
  final TextEditingController qtyCtrl;
  final TextEditingController noteCtrl;

  void dispose() {
    qtyCtrl.dispose();
    noteCtrl.dispose();
  }
}

class _StockAuditDialogBody extends StatefulWidget {
  const _StockAuditDialogBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    required this.products,
    this.initialStoreId,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final List<ProductAggregate> products;
  final String? initialStoreId;

  @override
  State<_StockAuditDialogBody> createState() => _StockAuditDialogBodyState();
}

class _StockAuditDialogBodyState extends State<_StockAuditDialogBody> {
  late String _storeId = widget.initialStoreId ?? widget.session.activeStore.id;
  final _notesCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  final List<_AuditRowDraft> _rows = <_AuditRowDraft>[];
  late final String _idempKey = const Uuid().v7();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _rebuildRowsForStore();
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    _searchCtrl.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _rebuildRowsForStore() {
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();

    for (final product in widget.products) {
      if (!product.trackInventory || !product.isActive) continue;
      final storeStock = product.storeStocks
          .where((s) => s.storeId == _storeId && s.isAssigned)
          .firstOrNull;
      if (storeStock == null) continue;
      final variant = product.primaryVariant;
      final fallbackCost = (storeStock.avgCostPaisa ?? 0) > 0
          ? storeStock.avgCostPaisa!
          : (variant.purchasePricePaisa ?? 0);

      if (product.trackBatchExpiry && storeStock.batches.isNotEmpty) {
        for (final b in storeStock.batches) {
          _rows.add(
            _AuditRowDraft(
              product: product,
              variant: variant,
              batchId: b.batchId,
              batchNumber: b.batchNumber,
              systemQtyScaled: b.onHandQtyScaled,
              unitCostPaisa: b.purchasePricePaisa ?? fallbackCost,
              qtyCtrl: TextEditingController(
                text: UnitConversionCalculator.formatScaledQty(
                  b.onHandQtyScaled,
                ),
              ),
              noteCtrl: TextEditingController(),
            ),
          );
        }
      } else {
        _rows.add(
          _AuditRowDraft(
            product: product,
            variant: variant,
            systemQtyScaled: storeStock.onHandQtyScaled,
            unitCostPaisa: fallbackCost,
            qtyCtrl: TextEditingController(
              text: UnitConversionCalculator.formatScaledQty(
                storeStock.onHandQtyScaled,
              ),
            ),
            noteCtrl: TextEditingController(),
          ),
        );
      }
    }
  }

  Future<void> _submit() async {
    if (_rows.isEmpty) {
      setState(() => _error = 'No inventory-tracked products found for store.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final lines = <StockAuditCountLineInput>[];
      for (final row in _rows) {
        final counted = DecimalMoneyMath.parseDecimalToScaledQty(
          row.qtyCtrl.text,
        );
        if (counted < 0) {
          throw FormatException(
            'Counted quantity for ${row.product.name} cannot be negative.',
          );
        }
        lines.add(
          StockAuditCountLineInput(
            variantId: row.variant.id,
            batchId: row.batchId,
            countedQtyScaled: counted,
            notes: row.noteCtrl.text.trim().isEmpty
                ? null
                : row.noteCtrl.text.trim(),
          ),
        );
      }

      final repo = await widget.ref.read(
        financePurchasingRepositoryProvider.future,
      );
      final record = await repo.createAndPostStockAudit(
        session: widget.session,
        idempotencyKey: _idempKey,
        storeId: _storeId,
        lines: lines,
        notes: _notesCtrl.text,
      );
      if (widget.modalCtx.mounted) {
        Navigator.of(widget.modalCtx).pop(record);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final curr = RegionalCurrency.fromCode(
      widget.session.business.currencyCode,
    );
    final canViewCost = widget.session.hasPermission(
      HishabPermission.catalogViewCost,
    );
    final query = _searchCtrl.text.trim().toLowerCase();
    final filtered = _rows.where((r) {
      if (query.isEmpty) return true;
      return r.product.name.toLowerCase().contains(query) ||
          r.product.primarySku.toLowerCase().contains(query) ||
          (r.batchNumber?.toLowerCase().contains(query) ?? false);
    }).toList();

    var netVarianceQty = 0;
    var netVarianceCost = 0;
    for (final r in _rows) {
      final counted = DecimalMoneyMath.parseDecimalToScaledQty(r.qtyCtrl.text);
      final diff = counted - r.systemQtyScaled;
      netVarianceQty += diff;
      netVarianceCost += DecimalMoneyMath.lineValuePaisa(
        qtyScaled: diff,
        unitAmountPaisa: r.unitCostPaisa,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          HishabErrorState(title: 'Audit Error', message: _error!),
          const SizedBox(height: HishabSpacing.sm),
        ],
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            SizedBox(
              width: 240,
              child: HishabDropdownField<String>(
                label: 'Audit Store',
                value: _storeId,
                items: widget.session.accessibleStores
                    .map(
                      (s) => DropdownMenuItem(value: s.id, child: Text(s.name)),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null && v != _storeId) {
                    setState(() {
                      _storeId = v;
                      _rebuildRowsForStore();
                    });
                  }
                },
              ),
            ),
            SizedBox(
              width: 240,
              child: HishabSearchField(
                hintText: 'Filter product or SKU...',
                controller: _searchCtrl,
                onChanged: (_) => setState(() {}),
                onClear: () => setState(() => _searchCtrl.clear()),
              ),
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.sm),
        HishabTextField(
          label: 'Audit Session Note (Optional)',
          hintText: 'e.g. Year-end physical count',
          controller: _notesCtrl,
        ),
        const SizedBox(height: HishabSpacing.md),
        if (filtered.isEmpty)
          const HishabEmptyState(
            title: 'No auditable items',
            message: 'Assign inventory-tracked products to this store first.',
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 300),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: filtered.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, idx) {
                final row = filtered[idx];
                final counted = DecimalMoneyMath.parseDecimalToScaledQty(
                  row.qtyCtrl.text,
                );
                final varScaled = counted - row.systemQtyScaled;
                final unitSym = row.product.baseUnit?.symbol ?? 'pcs';
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: HishabSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              row.product.name,
                              style: HishabTypography.bodyCompact.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              'SKU: ${row.product.primarySku}${row.batchNumber != null ? ' · Batch ${row.batchNumber}' : ''} · System: ${UnitConversionCalculator.formatScaledQty(row.systemQtyScaled)} $unitSym',
                              style: HishabTypography.captionMeta.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: HishabSpacing.sm),
                      SizedBox(
                        width: 110,
                        child: HishabTextField(
                          label: 'Counted ($unitSym)',
                          controller: row.qtyCtrl,
                          tabularNumbers: true,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: HishabSpacing.sm),
                      SizedBox(
                        width: 100,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: HishabStatusBadge(
                            label:
                                '${varScaled > 0 ? '+' : ''}${UnitConversionCalculator.formatScaledQty(varScaled)}',
                            tone: varScaled == 0
                                ? HishabStatusTone.neutral
                                : (varScaled > 0
                                      ? HishabStatusTone.success
                                      : HishabStatusTone.error),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: HishabSpacing.md),
        Container(
          padding: const EdgeInsets.all(HishabSpacing.sm),
          decoration: BoxDecoration(
            color: colors.canvas,
            borderRadius: BorderRadius.circular(HishabRadius.sm),
            border: Border.all(color: colors.borderSubtle),
          ),
          child: Wrap(
            spacing: HishabSpacing.md,
            runSpacing: HishabSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                'Net Variance Qty: ${netVarianceQty > 0 ? '+' : ''}${UnitConversionCalculator.formatScaledQty(netVarianceQty)}',
                style: HishabTypography.bodyStrong,
              ),
              if (canViewCost)
                Text(
                  'Cost Impact: ${DecimalMoneyMath.formatPaisa(netVarianceCost, symbol: curr.symbol, showSign: true)}',
                  style: HishabTypography.bodyStrong.copyWith(
                    color: netVarianceCost < 0
                        ? colors.error
                        : (netVarianceCost > 0
                              ? colors.success
                              : colors.textDark),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            HishabSecondaryButton(
              label: 'Cancel',
              onPressed: _saving
                  ? null
                  : () => Navigator.of(widget.modalCtx).pop(),
            ),
            const SizedBox(width: HishabSpacing.xs),
            HishabPrimaryButton(
              label: 'Post Stock Audit',
              icon: LucideIcons.clipboardCheck,
              isLoading: _saving,
              onPressed: _rows.isEmpty ? null : _submit,
            ),
          ],
        ),
      ],
    );
  }
}
