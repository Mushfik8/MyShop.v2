import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/state/app_database_provider.dart';

class StockAdjustmentSheetBody extends StatefulWidget {
  const StockAdjustmentSheetBody({
    super.key,
    required this.ref,
    required this.session,
    required this.product,
    required this.units,
    this.initialStoreId,
    this.initialBatchNumber,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final ProductAggregate product;
  final List<MeasureUnitEntity> units;
  final String? initialStoreId;
  final String? initialBatchNumber;

  @override
  State<StockAdjustmentSheetBody> createState() =>
      _StockAdjustmentSheetBodyState();
}

class _StockAdjustmentSheetBodyState extends State<StockAdjustmentSheetBody> {
  final _formKey = GlobalKey<FormState>();
  final _qtyCtrl = TextEditingController();
  final _batchCtrl = TextEditingController();
  final _reasonNoteCtrl = TextEditingController();

  late String _storeId;
  late String _variantId;
  late bool _isAddition;
  late StockAdjustmentReason _reason;
  String? _unitId;
  DateTime? _expiryDate;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final assignedStores = widget.product.storeStocks
        .where((s) => s.isAssigned)
        .toList();
    _storeId =
        widget.initialStoreId != null &&
            assignedStores.any((s) => s.storeId == widget.initialStoreId)
        ? widget.initialStoreId!
        : (assignedStores.firstOrNull?.storeId ??
              widget.session.activeStore.id);
    _variantId = widget.product.primaryVariant.id;
    _isAddition = widget.initialBatchNumber == null;
    _reason = widget.initialBatchNumber != null
        ? StockAdjustmentReason.expired
        : StockAdjustmentReason.restock;
    _unitId = widget.product.baseUnit?.id ?? widget.units.firstOrNull?.id;
    if (widget.initialBatchNumber != null) {
      _batchCtrl.text = widget.initialBatchNumber!;
      _reasonNoteCtrl.text = 'Batch expiry/count adjustment';
    }
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _batchCtrl.dispose();
    _reasonNoteCtrl.dispose();
    super.dispose();
  }

  List<StockAdjustmentReason> get _availableReasons => StockAdjustmentReason
      .values
      .where((r) => _isAddition ? r.allowsIncrease : r.allowsDecrease)
      .toList();

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final chosen = await showDatePicker(
      context: context,
      initialDate: _expiryDate ?? now.add(const Duration(days: 365)),
      firstDate: DateTime(2020),
      lastDate: DateTime(2050),
    );
    if (chosen != null && mounted) {
      setState(() => _expiryDate = chosen);
    }
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final qtyScaled = UnitConversionCalculator.parseQtyToScaled(
        _qtyCtrl.text,
      );
      if (qtyScaled <= 0) {
        setState(() {
          _submitting = false;
          _error = 'Enter a quantity greater than 0';
        });
        return;
      }
      final signedDelta = _isAddition ? qtyScaled : -qtyScaled;
      final expiryMs = _expiryDate != null
          ? DateTime.utc(
              _expiryDate!.year,
              _expiryDate!.month,
              _expiryDate!.day,
            ).millisecondsSinceEpoch
          : null;

      final repo = await widget.ref.read(
        catalogInventoryRepositoryProvider.future,
      );
      await repo.adjustStock(
        session: widget.session,
        storeId: _storeId,
        variantId: _variantId,
        inputQtyDeltaScaled: signedDelta,
        inputUnitId: _unitId,
        reason: _reason,
        reasonNote: _reasonNoteCtrl.text,
        batchNumber: widget.product.trackBatchExpiry ? _batchCtrl.text : null,
        expiryDateMs: expiryMs,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = error.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final assignedStores = widget.product.storeStocks
        .where((s) => s.isAssigned)
        .toList();
    final selectableUnits = <MeasureUnitEntity>[
      if (widget.product.baseUnit != null) widget.product.baseUnit!,
      for (final conv in widget.product.unitConversions)
        ...widget.units.where((u) => u.id == conv.unitId),
      for (final u in widget.units)
        if (u.baseUnitId == widget.product.baseUnit?.id ||
            widget.product.baseUnit?.baseUnitId == u.id)
          u,
    ];
    final seenUnitIds = <String>{};
    final uniqueUnits = selectableUnits
        .where((u) => seenUnitIds.add(u.id))
        .toList();

    final currentStoreStock = widget.product.totalOnHandForStore(_storeId);

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${widget.product.name} · Current Stock: '
            '${UnitConversionCalculator.formatScaledQty(currentStoreStock)} '
            '${widget.product.baseUnit?.symbol ?? 'pcs'}',
            style: HishabTypography.bodyStrong,
          ),
          const SizedBox(height: HishabSpacing.xs),
          if (_error != null) ...[
            Text(
              _error!,
              style: HishabTypography.bodyCompact.copyWith(color: colors.error),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          if (assignedStores.isNotEmpty)
            HishabDropdownField<String>(
              label: 'Store',
              value: _storeId,
              items: [
                for (final s in assignedStores)
                  DropdownMenuItem(
                    value: s.storeId,
                    child: Text('${s.storeName} (${s.storeCode})'),
                  ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _storeId = v);
              },
            ),
          const SizedBox(height: HishabSpacing.xs),
          Wrap(
            spacing: HishabSpacing.xs,
            children: [
              ChoiceChip(
                label: const Text('Add Stock (+)'),
                selected: _isAddition,
                selectedColor: colors.successTint,
                onSelected: (_) => setState(() {
                  _isAddition = true;
                  if (!_reason.allowsIncrease) {
                    _reason = _availableReasons.first;
                  }
                }),
              ),
              ChoiceChip(
                label: const Text('Deduct Stock (-)'),
                selected: !_isAddition,
                selectedColor: colors.errorTint,
                onSelected: (_) => setState(() {
                  _isAddition = false;
                  if (!_reason.allowsDecrease) {
                    _reason = _availableReasons.first;
                  }
                }),
              ),
            ],
          ),
          const SizedBox(height: HishabSpacing.xs),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: HishabTextField(
                  label: 'Quantity',
                  controller: _qtyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  tabularNumbers: true,
                  validator: HishabValidators.positiveAmount(),
                ),
              ),
              const SizedBox(width: HishabSpacing.xs),
              if (uniqueUnits.isNotEmpty)
                Expanded(
                  child: HishabDropdownField<String>(
                    label: 'Unit',
                    value: uniqueUnits.any((u) => u.id == _unitId)
                        ? _unitId!
                        : uniqueUnits.first.id,
                    items: [
                      for (final u in uniqueUnits)
                        DropdownMenuItem(value: u.id, child: Text(u.symbol)),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _unitId = v);
                    },
                  ),
                ),
            ],
          ),
          if (widget.product.trackBatchExpiry) ...[
            const SizedBox(height: HishabSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: HishabTextField(
                    label: 'Batch Number',
                    controller: _batchCtrl,
                    validator: HishabValidators.requiredText(
                      'Batch number required',
                    ),
                  ),
                ),
                if (_isAddition) ...[
                  const SizedBox(width: HishabSpacing.xs),
                  Expanded(
                    child: HishabSecondaryButton(
                      label: _expiryDate == null
                          ? 'Expiry Date'
                          : _expiryDate!.toIso8601String().split('T').first,
                      icon: LucideIcons.calendar,
                      onPressed: _pickExpiry,
                    ),
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: HishabSpacing.xs),
          HishabDropdownField<StockAdjustmentReason>(
            label: 'Adjustment Reason Code',
            value: _availableReasons.contains(_reason)
                ? _reason
                : _availableReasons.first,
            items: [
              for (final r in _availableReasons)
                DropdownMenuItem(value: r, child: Text(r.displayName)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _reason = v);
            },
          ),
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(
            label: 'Mandatory Reason Details',
            hintText: 'Explain why stock is changing...',
            controller: _reasonNoteCtrl,
            validator: HishabValidators.requiredText(
              'Detailed adjustment reason is mandatory',
            ),
          ),
          const SizedBox(height: HishabSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Commit Adjustment',
                isLoading: _submitting,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
