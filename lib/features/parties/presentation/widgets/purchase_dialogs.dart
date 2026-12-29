import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/finance_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../../core/state/app_database_provider.dart';

Future<PurchaseRecord?> showPurchaseCreateDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required List<SupplierEntity> suppliers,
  required List<ProductAggregate> products,
}) {
  return showHishabAdaptiveSheetOrDialog<PurchaseRecord>(
    context: context,
    title: 'New Purchase Invoice / GRN',
    subtitle: 'Updates store inventory via Moving Weighted Average Cost while keeping historical sales profit untouched.',
    desktopMaxWidth: 740,
    bodyBuilder: (modalCtx) => _PurchaseCreateBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      suppliers: suppliers,
      products: products,
    ),
  );
}

class _DraftPurLine {
  _DraftPurLine({
    required this.product,
    required this.variant,
    required this.qtyCtrl,
    required this.costCtrl,
    required this.batchCtrl,
  });

  ProductAggregate product;
  ProductVariantEntity variant;
  final TextEditingController qtyCtrl;
  final TextEditingController costCtrl;
  final TextEditingController batchCtrl;
  DateTime? expiryDate;

  void dispose() {
    qtyCtrl.dispose();
    costCtrl.dispose();
    batchCtrl.dispose();
  }
}

class _PurchaseCreateBody extends StatefulWidget {
  const _PurchaseCreateBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    required this.suppliers,
    required this.products,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final List<SupplierEntity> suppliers;
  final List<ProductAggregate> products;

  @override
  State<_PurchaseCreateBody> createState() => _PurchaseCreateBodyState();
}

class _PurchaseCreateBodyState extends State<_PurchaseCreateBody> {
  late String _supplierId = widget.suppliers.first.id;
  late String _storeId = widget.session.activeStore.id;
  final _supInvCtrl = TextEditingController();
  final _billDiscCtrl = TextEditingController(text: '0');
  final _paidCtrl = TextEditingController(text: '0');
  final _notesCtrl = TextEditingController();
  PosPaymentMethod _method = PosPaymentMethod.cash;
  bool _paidFromCashDrawer = false;
  bool _saving = false;
  String? _error;
  late final String _idempKey = const Uuid().v7();

  late final List<_DraftPurLine> _lines = [
    if (widget.products.isNotEmpty)
      _DraftPurLine(
        product: widget.products.first,
        variant: widget.products.first.primaryVariant,
        qtyCtrl: TextEditingController(text: '1'),
        costCtrl: TextEditingController(
          text:
              ((widget.products.first.primaryVariant.purchasePricePaisa ?? 0) /
                      100.0)
                  .toStringAsFixed(2),
        ),
        batchCtrl: TextEditingController(),
      ),
  ];

  @override
  void dispose() {
    _supInvCtrl.dispose();
    _billDiscCtrl.dispose();
    _paidCtrl.dispose();
    _notesCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  int _computePreviewTotalPaisa() {
    var sum = 0;
    for (final l in _lines) {
      try {
        final q = DecimalMoneyMath.parseDecimalToScaledQty(l.qtyCtrl.text);
        final c = DecimalMoneyMath.parseDecimalToPaisa(l.costCtrl.text);
        sum += DecimalMoneyMath.lineValuePaisa(
          qtyScaled: q,
          unitAmountPaisa: c,
        );
      } on FormatException {
        // Skip invalid preview row until submit validation
      }
    }
    try {
      final disc = DecimalMoneyMath.parseDecimalToPaisa(_billDiscCtrl.text);
      sum = (sum - disc).clamp(0, sum);
    } on FormatException {
      // Ignore invalid preview discount
    }
    return sum;
  }

  void _addRow() {
    if (widget.products.isEmpty) return;
    final p = widget.products.first;
    setState(() {
      _lines.add(
        _DraftPurLine(
          product: p,
          variant: p.primaryVariant,
          qtyCtrl: TextEditingController(text: '1'),
          costCtrl: TextEditingController(
            text: ((p.primaryVariant.purchasePricePaisa ?? 0) / 100.0)
                .toStringAsFixed(2),
          ),
          batchCtrl: TextEditingController(),
        ),
      );
    });
  }

  Future<void> _submit() async {
    if (_lines.isEmpty) {
      setState(() => _error = 'Add at least one item line.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final purLines = <PurchaseLineInput>[];
      for (final l in _lines) {
        final q = DecimalMoneyMath.parseDecimalToScaledQty(l.qtyCtrl.text);
        final c = DecimalMoneyMath.parseDecimalToPaisa(l.costCtrl.text);
        purLines.add(
          PurchaseLineInput(
            variantId: l.variant.id,
            qtyScaled: q,
            unitId: l.product.baseUnit?.id,
            unitCostPaisa: c,
            batchNumber: l.batchCtrl.text,
            expiryDateMs: l.expiryDate?.toUtc().millisecondsSinceEpoch,
          ),
        );
      }

      final repo = await widget.ref.read(
        financePurchasingRepositoryProvider.future,
      );
      final saved = await repo.createPurchase(
        session: widget.session,
        input: PurchaseCreateInput(
          idempotencyKey: _idempKey,
          storeId: _storeId,
          supplierId: _supplierId,
          items: purLines,
          supplierInvoiceNo: _supInvCtrl.text,
          billDiscountPaisa: DecimalMoneyMath.parseDecimalToPaisa(
            _billDiscCtrl.text,
          ),
          paidPaisa: DecimalMoneyMath.parseDecimalToPaisa(_paidCtrl.text),
          paymentMethod: _method,
          paidFromCashDrawer: _paidFromCashDrawer,
          notes: _notesCtrl.text,
        ),
      );
      if (widget.modalCtx.mounted) {
        Navigator.of(widget.modalCtx).pop(saved);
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
    final totalPreview = _computePreviewTotalPaisa();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          HishabErrorState(title: 'Purchase Error', message: _error!),
          const SizedBox(height: HishabSpacing.sm),
        ],
        Row(
          children: [
            Expanded(
              child: HishabDropdownField<String>(
                label: 'Supplier',
                value: _supplierId,
                items: widget.suppliers
                    .map(
                      (s) => DropdownMenuItem(value: s.id, child: Text(s.name)),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _supplierId = v);
                },
              ),
            ),
            const SizedBox(width: HishabSpacing.sm),
            Expanded(
              child: HishabDropdownField<String>(
                label: 'Destination Store',
                value: _storeId,
                items: widget.session.accessibleStores
                    .map(
                      (s) => DropdownMenuItem(value: s.id, child: Text(s.name)),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _storeId = v);
                },
              ),
            ),
            const SizedBox(width: HishabSpacing.sm),
            Expanded(
              child: HishabTextField(
                label: 'Supplier Inv #',
                controller: _supInvCtrl,
              ),
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Received Items', style: HishabTypography.bodyStrong),
            HishabSecondaryButton(
              label: 'Add Item Row',
              icon: LucideIcons.plus,
              compact: true,
              onPressed: _addRow,
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.xs),
        for (var i = 0; i < _lines.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: HishabSpacing.xs),
            child: Container(
              padding: const EdgeInsets.all(HishabSpacing.xs),
              decoration: BoxDecoration(
                border: Border.all(color: colors.borderSubtle),
                borderRadius: BorderRadius.circular(HishabRadius.sm),
              ),
              child: Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        flex: 3,
                        child: HishabDropdownField<String>(
                          label: 'Product #${i + 1}',
                          value: _lines[i].product.id,
                          items: widget.products
                              .map(
                                (p) => DropdownMenuItem(
                                  value: p.id,
                                  child: Text(
                                    '${p.name} (${p.primarySku})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (pid) {
                            if (pid == null) return;
                            final p = widget.products.firstWhere(
                              (x) => x.id == pid,
                            );
                            setState(() {
                              _lines[i].product = p;
                              _lines[i].variant = p.primaryVariant;
                              _lines[i].costCtrl.text =
                                  ((p.primaryVariant.purchasePricePaisa ?? 0) /
                                          100.0)
                                      .toStringAsFixed(2);
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: HishabSpacing.xs),
                      Expanded(
                        flex: 1,
                        child: HishabTextField(
                          label: 'Qty',
                          controller: _lines[i].qtyCtrl,
                          tabularNumbers: true,
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: HishabSpacing.xs),
                      Expanded(
                        flex: 2,
                        child: HishabCurrencyField(
                          label: 'Unit Cost (${curr.symbol})',
                          controller: _lines[i].costCtrl,
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      if (_lines.length > 1) ...[
                        const SizedBox(width: 4),
                        HishabIconButton(
                          icon: LucideIcons.trash2,
                          tooltip: 'Remove line',
                          onPressed: () {
                            setState(() {
                              _lines[i].dispose();
                              _lines.removeAt(i);
                            });
                          },
                        ),
                      ],
                    ],
                  ),
                  if (_lines[i].product.trackBatchExpiry) ...[
                    const SizedBox(height: HishabSpacing.xs),
                    Row(
                      children: [
                        Expanded(
                          child: HishabTextField(
                            label: 'Batch Number (Required)',
                            controller: _lines[i].batchCtrl,
                          ),
                        ),
                        const SizedBox(width: HishabSpacing.xs),
                        HishabSecondaryButton(
                          label: _lines[i].expiryDate == null
                              ? 'Pick Expiry Date'
                              : 'Exp: ${_lines[i].expiryDate!.year}-${_lines[i].expiryDate!.month.toString().padLeft(2, '0')}-${_lines[i].expiryDate!.day.toString().padLeft(2, '0')}',
                          compact: true,
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate:
                                  _lines[i].expiryDate ??
                                  DateTime.now().add(const Duration(days: 365)),
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2050),
                            );
                            if (picked != null && mounted) {
                              setState(() => _lines[i].expiryDate = picked);
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

        const SizedBox(height: HishabSpacing.sm),
        Row(
          children: [
            Expanded(
              child: HishabCurrencyField(
                label: 'Bill Discount (${curr.symbol})',
                controller: _billDiscCtrl,
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: HishabSpacing.sm),
            Expanded(
              child: HishabCurrencyField(
                label: 'Paid Now (${curr.symbol})',
                controller: _paidCtrl,
              ),
            ),
            const SizedBox(width: HishabSpacing.sm),
            Expanded(
              child: HishabDropdownField<PosPaymentMethod>(
                label: 'Method',
                value: _method,
                items: PosPaymentMethod.values
                    .where((m) => m.isImmediateTender)
                    .map(
                      (m) => DropdownMenuItem(
                        value: m,
                        child: Text(m.displayName),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) {
                    setState(() {
                      _method = v;
                      if (v != PosPaymentMethod.cash) {
                        _paidFromCashDrawer = false;
                      }
                    });
                  }
                },
              ),
            ),
          ],
        ),
        if (_method == PosPaymentMethod.cash)
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Deduct initial cash payment from Cash Drawer Shift',
            ),
            value: _paidFromCashDrawer,
            onChanged: (v) => setState(() => _paidFromCashDrawer = v ?? false),
          ),
        HishabTextField(label: 'Notes (Optional)', controller: _notesCtrl),
        const SizedBox(height: HishabSpacing.md),
        Container(
          padding: const EdgeInsets.all(HishabSpacing.sm),
          decoration: BoxDecoration(
            color: colors.canvas,
            borderRadius: BorderRadius.circular(HishabRadius.sm),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Estimated Purchase Total',
                style: HishabTypography.bodyStrong,
              ),
              Text(
                DecimalMoneyMath.formatPaisa(totalPreview, symbol: curr.symbol),
                style: HishabTypography.sectionHeader.copyWith(
                  color: colors.primary,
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
              label: 'Receive Purchase (GRN)',
              icon: LucideIcons.packageCheck,
              isLoading: _saving,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}

Future<PurchaseReturnRecord?> showPurchaseReturnDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required PurchaseRecord purchase,
}) {
  return showHishabAdaptiveSheetOrDialog<PurchaseReturnRecord>(
    context: context,
    title: 'Purchase Return · ${purchase.purchaseNumber}',
    subtitle: 'Supplier: ${purchase.supplierName}',
    desktopMaxWidth: 580,
    bodyBuilder: (modalCtx) => _PurchaseReturnBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      purchase: purchase,
    ),
  );
}

class _PurchaseReturnBody extends StatefulWidget {
  const _PurchaseReturnBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    required this.purchase,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final PurchaseRecord purchase;

  @override
  State<_PurchaseReturnBody> createState() => _PurchaseReturnBodyState();
}

class _PurchaseReturnBodyState extends State<_PurchaseReturnBody> {
  final _reasonCtrl = TextEditingController();
  String _settlement = 'supplier_credit';
  bool _paidToDrawer = false;
  final Map<String, TextEditingController> _qtyCtrls = {};
  bool _submitting = false;
  String? _error;
  late final String _idempKey = const Uuid().v7();

  @override
  void initState() {
    super.initState();
    for (final item in widget.purchase.items) {
      _qtyCtrls[item.id] = TextEditingController(
        text: item.returnableQtyScaled > 0
            ? UnitConversionCalculator.formatScaledQty(item.returnableQtyScaled)
            : '0',
      );
    }
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    for (final c in _qtyCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final retLines = <PurchaseReturnLineInput>[];
      for (final item in widget.purchase.items) {
        if (item.returnableQtyScaled <= 0) continue;
        final raw = _qtyCtrls[item.id]?.text.trim() ?? '0';
        final scaled = raw.isEmpty
            ? 0
            : DecimalMoneyMath.parseDecimalToScaledQty(raw);
        if (scaled > 0) {
          retLines.add(
            PurchaseReturnLineInput(purchaseItemId: item.id, qtyScaled: scaled),
          );
        }
      }
      final repo = await widget.ref.read(
        financePurchasingRepositoryProvider.future,
      );
      final rec = await repo.createPurchaseReturn(
        session: widget.session,
        input: PurchaseReturnCreateInput(
          idempotencyKey: _idempKey,
          purchaseId: widget.purchase.id,
          items: retLines,
          settlementMethod: _settlement,
          paidToCashDrawer: _paidToDrawer,
          reason: _reasonCtrl.text,
        ),
      );
      if (widget.modalCtx.mounted) {
        Navigator.of(widget.modalCtx).pop(rec);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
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
        for (final item in widget.purchase.items)
          if (item.returnableQtyScaled > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: HishabSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${item.productNameSnapshot} (Max ${UnitConversionCalculator.formatScaledQty(item.returnableQtyScaled)} ${item.unitSymbolSnapshot} · ${DecimalMoneyMath.formatPaisa(item.unitCostPaisa, symbol: curr.symbol)})',
                    ),
                  ),
                  const SizedBox(width: HishabSpacing.xs),
                  SizedBox(
                    width: 90,
                    child: HishabTextField(
                      label: 'Return Qty',
                      controller: _qtyCtrls[item.id],
                      tabularNumbers: true,
                    ),
                  ),
                ],
              ),
            ),
        const SizedBox(height: HishabSpacing.sm),
        HishabDropdownField<String>(
          label: 'Settlement',
          value: _settlement,
          items: const [
            DropdownMenuItem(
              value: 'supplier_credit',
              child: Text('Reduce Supplier Payable Balance'),
            ),
            DropdownMenuItem(
              value: 'cash',
              child: Text('Cash Refund Received'),
            ),
            DropdownMenuItem(
              value: 'bank_transfer',
              child: Text('Bank Refund Received'),
            ),
          ],
          onChanged: (v) {
            if (v != null) {
              setState(() {
                _settlement = v;
                if (v != 'cash') _paidToDrawer = false;
              });
            }
          },
        ),
        if (_settlement == 'cash')
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Deposit cash refund into open Cash Drawer Shift',
            ),
            value: _paidToDrawer,
            onChanged: (v) => setState(() => _paidToDrawer = v ?? false),
          ),
        const SizedBox(height: HishabSpacing.sm),
        HishabTextField(
          label: 'Return Reason (Required)',
          controller: _reasonCtrl,
        ),
        const SizedBox(height: HishabSpacing.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            HishabSecondaryButton(
              label: 'Cancel',
              onPressed: _submitting
                  ? null
                  : () => Navigator.of(widget.modalCtx).pop(),
            ),
            const SizedBox(width: HishabSpacing.xs),
            HishabDangerButton(
              label: 'Confirm Return',
              icon: LucideIcons.rotateCcw,
              isLoading: _submitting,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}
