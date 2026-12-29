import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/rbac_permissions.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../../core/state/app_database_provider.dart';
import 'camera_barcode_scanner_sheet.dart';

class ProductEditorSheetBody extends StatefulWidget {
  const ProductEditorSheetBody({
    super.key,
    required this.ref,
    required this.session,
    required this.stores,
    required this.units,
    required this.categories,
    required this.brands,
    required this.suppliers,
    this.existing,
    this.initialBarcode,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final List<StoreEntity> stores;
  final List<MeasureUnitEntity> units;
  final List<CategoryEntity> categories;
  final List<BrandEntity> brands;
  final List<SupplierSummary> suppliers;
  final ProductAggregate? existing;
  final String? initialBarcode;

  @override
  State<ProductEditorSheetBody> createState() => _ProductEditorSheetBodyState();
}

class _ProductEditorSheetBodyState extends State<ProductEditorSheetBody> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _brandCtrl;
  late final TextEditingController _categoryCtrl;
  late final TextEditingController _supplierCtrl;
  late final TextEditingController _genericCtrl;
  late final TextEditingController _skuCtrl;
  late final TextEditingController _variantNameCtrl;
  late final TextEditingController _purchasePriceCtrl;
  late final TextEditingController _sellingPriceCtrl;
  late final TextEditingController _minStockCtrl;
  late final TextEditingController _initialQtyCtrl;
  late final TextEditingController _batchNumberCtrl;
  late final TextEditingController _barcodeInputCtrl;
  final _conversionFactorCtrl = TextEditingController();

  late ProductVerticalType _verticalType;
  late bool _trackInventory;
  late bool _trackBatchExpiry;
  late bool _isActive;
  String? _baseUnitId;
  String? _conversionUnitId;
  String? _imagePath;
  DateTime? _initialExpiryDate;
  late Set<String> _assignedStoreIds;
  late List<BarcodeAliasInput> _barcodes;
  late List<ProductUnitConversionInput> _unitConversions;

  bool _submitting = false;
  String? _modalError;

  bool get _isEditing => widget.existing != null;
  bool get _canViewCost =>
      widget.session.hasPermission(HishabPermission.catalogViewCost);

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final defaultVertical =
        existing?.verticalType ??
        (widget.session.business.categories.isNotEmpty
            ? ProductVerticalType.fromBusinessCategory(
                widget.session.business.categories.first,
              )
            : ProductVerticalType.general);
    _verticalType = defaultVertical;
    _trackInventory = existing?.trackInventory ?? true;
    _trackBatchExpiry =
        existing?.trackBatchExpiry ?? defaultVertical.defaultsToBatchExpiry;
    _isActive = existing?.isActive ?? true;

    _nameCtrl = TextEditingController(text: existing?.name ?? '');
    _brandCtrl = TextEditingController(text: existing?.brand?.name ?? '');
    _categoryCtrl = TextEditingController(text: existing?.category?.name ?? '');
    _supplierCtrl = TextEditingController(text: existing?.supplier?.name ?? '');
    _genericCtrl = TextEditingController(text: existing?.genericName ?? '');
    _skuCtrl = TextEditingController(
      text:
          existing?.primarySku ??
          'SKU-${DateTime.now().millisecondsSinceEpoch % 100000}',
    );
    _variantNameCtrl = TextEditingController(
      text: existing?.primaryVariant.variantName ?? 'Default',
    );
    _purchasePriceCtrl = TextEditingController(
      text:
          existing != null && existing.primaryVariant.purchasePricePaisa != null
          ? MoneyPaisa(existing.primaryVariant.purchasePricePaisa!).asBdt
                .toStringAsFixed(2)
          : '0.00',
    );
    _sellingPriceCtrl = TextEditingController(
      text: existing != null
          ? MoneyPaisa(existing.primaryVariant.sellingPricePaisa).asBdt
                .toStringAsFixed(2)
          : '',
    );
    _minStockCtrl = TextEditingController(
      text: existing != null && existing.lowStockThresholdScaled > 0
          ? UnitConversionCalculator.formatScaledQty(
              existing.lowStockThresholdScaled,
            )
          : '5',
    );
    _initialQtyCtrl = TextEditingController(text: '0');
    _batchNumberCtrl = TextEditingController();
    _barcodeInputCtrl = TextEditingController();

    _baseUnitId =
        existing?.baseUnit?.id ??
        widget.units
            .where((u) => u.symbol.toLowerCase() == 'pcs')
            .firstOrNull
            ?.id ??
        widget.units.firstOrNull?.id;
    _imagePath = existing?.imagePath;

    _assignedStoreIds = existing != null
        ? Set<String>.from(existing.assignedStoreIds)
        : <String>{widget.session.activeStore.id};

    _barcodes = existing != null
        ? existing.barcodes
              .map(
                (b) => BarcodeAliasInput(
                  value: b.barcodeValue,
                  symbology: b.symbology,
                  isPrimary: b.isPrimary,
                ),
              )
              .toList()
        : <BarcodeAliasInput>[
            if (widget.initialBarcode != null &&
                widget.initialBarcode!.trim().isNotEmpty)
              BarcodeAliasInput(
                value: widget.initialBarcode!.trim(),
                symbology: BarcodeClassifier.classify(widget.initialBarcode!),
                isPrimary: true,
              ),
          ];

    _unitConversions = existing != null
        ? existing.unitConversions
              .map(
                (c) => ProductUnitConversionInput(
                  unitId: c.unitId,
                  factorToBaseScaled: c.factorToBaseScaled,
                ),
              )
              .toList()
        : <ProductUnitConversionInput>[];
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _brandCtrl.dispose();
    _categoryCtrl.dispose();
    _supplierCtrl.dispose();
    _genericCtrl.dispose();
    _skuCtrl.dispose();
    _variantNameCtrl.dispose();
    _purchasePriceCtrl.dispose();
    _sellingPriceCtrl.dispose();
    _minStockCtrl.dispose();
    _initialQtyCtrl.dispose();
    _batchNumberCtrl.dispose();
    _barcodeInputCtrl.dispose();
    _conversionFactorCtrl.dispose();
    super.dispose();
  }

  void _addBarcode(String rawValue) {
    final trimmed = rawValue.trim();
    if (trimmed.isEmpty) {
      return;
    }
    if (_barcodes.any((b) => b.value == trimmed)) {
      return;
    }
    setState(() {
      _barcodes.add(
        BarcodeAliasInput(
          value: trimmed,
          symbology: BarcodeClassifier.classify(trimmed),
          isPrimary: _barcodes.isEmpty,
        ),
      );
      _barcodeInputCtrl.clear();
    });
  }

  Future<void> _scanBarcodeIntoProduct() async {
    final scanned = await showBarcodeScanOrManualModal(
      context: context,
      title: 'Add Product Barcode Alias',
    );
    if (scanned != null && mounted) {
      _addBarcode(scanned.barcode);
    }
  }

  Future<void> _pickProductImage() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Select Optional Product Image',
      type: FileType.image,
    );
    final path = picked?.path;
    if (path != null && mounted) {
      setState(() => _imagePath = path);
    }
  }

  Future<void> _pickExpiryDate() async {
    final now = DateTime.now();
    final chosen = await showDatePicker(
      context: context,
      initialDate: _initialExpiryDate ?? now.add(const Duration(days: 365)),
      firstDate: DateTime(2020),
      lastDate: DateTime(2050),
    );
    if (chosen != null && mounted) {
      setState(() => _initialExpiryDate = chosen);
    }
  }

  void _addUnitConversion() {
    final unitId = _conversionUnitId;
    if (unitId == null || unitId == _baseUnitId) {
      return;
    }
    final factorRaw = _conversionFactorCtrl.text.trim();
    final factorDouble = double.tryParse(factorRaw);
    if (factorDouble == null || factorDouble <= 0) {
      setState(() => _modalError = 'Enter a conversion multiplier > 0');
      return;
    }
    final factorScaled = ScaledQty.fromDouble(factorDouble).scaled;
    setState(() {
      _modalError = null;
      _unitConversions.removeWhere((c) => c.unitId == unitId);
      _unitConversions.add(
        ProductUnitConversionInput(
          unitId: unitId,
          factorToBaseScaled: factorScaled,
        ),
      );
      _conversionFactorCtrl.clear();
    });
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    if (_assignedStoreIds.isEmpty) {
      setState(() => _modalError = 'Select at least one store assignment.');
      return;
    }

    setState(() {
      _submitting = true;
      _modalError = null;
    });

    try {
      final repo = await widget.ref.read(
        catalogInventoryRepositoryProvider.future,
      );
      final purchasePaisa = _canViewCost
          ? UnitConversionCalculator.parseMoneyToPaisa(_purchasePriceCtrl.text)
          : (widget.existing?.primaryVariant.purchasePricePaisa ?? 0);
      final sellingPaisa = UnitConversionCalculator.parseMoneyToPaisa(
        _sellingPriceCtrl.text,
      );
      final minStockScaled = _minStockCtrl.text.trim().isEmpty
          ? 0
          : UnitConversionCalculator.parseQtyToScaled(_minStockCtrl.text);

      final initialQtyScaled =
          !_isEditing &&
              _trackInventory &&
              _initialQtyCtrl.text.trim().isNotEmpty
          ? UnitConversionCalculator.parseQtyToScaled(_initialQtyCtrl.text)
          : 0;

      final expiryMs = _initialExpiryDate != null
          ? DateTime.utc(
              _initialExpiryDate!.year,
              _initialExpiryDate!.month,
              _initialExpiryDate!.day,
            ).millisecondsSinceEpoch
          : null;

      await repo.upsertProduct(
        session: widget.session,
        input: ProductWriteInput(
          existingProductId: widget.existing?.id,
          name: _nameCtrl.text,
          brandName: _brandCtrl.text,
          categoryName: _categoryCtrl.text,
          supplierName: _supplierCtrl.text,
          baseUnitId: _baseUnitId,
          genericName: _genericCtrl.text,
          verticalType: _verticalType,
          trackInventory: _trackInventory,
          trackBatchExpiry: _trackBatchExpiry,
          lowStockThresholdScaled: minStockScaled,
          imagePath: _imagePath,
          isActive: _isActive,
          assignedStoreIds: _assignedStoreIds.toList(),
          unitConversions: _unitConversions,
          variants: <ProductVariantInput>[
            ProductVariantInput(
              id: widget.existing?.primaryVariant.id,
              sku: _skuCtrl.text,
              variantName: _variantNameCtrl.text.trim().isEmpty
                  ? 'Default'
                  : _variantNameCtrl.text.trim(),
              purchasePricePaisa: purchasePaisa,
              sellingPricePaisa: sellingPaisa,
              isActive: _isActive,
              barcodes: _barcodes,
              initialStockByStoreScaled: initialQtyScaled > 0
                  ? <String, int>{_assignedStoreIds.first: initialQtyScaled}
                  : const <String, int>{},
              initialBatchNumber: _batchNumberCtrl.text,
              initialExpiryDateMs: expiryMs,
            ),
          ],
        ),
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _modalError = error.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final unitsById = <String, MeasureUnitEntity>{
      for (final u in widget.units) u.id: u,
    };
    final otherUnits = widget.units.where((u) => u.id != _baseUnitId).toList();
    final baseSymbol = unitsById[_baseUnitId]?.symbol ?? 'unit';

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_modalError != null) ...[
            Container(
              padding: const EdgeInsets.all(HishabSpacing.xs),
              decoration: BoxDecoration(
                color: colors.errorTint,
                borderRadius: BorderRadius.circular(HishabRadius.sm),
                border: Border.all(color: colors.error),
              ),
              child: Text(
                _modalError!,
                style: HishabTypography.bodyCompact.copyWith(
                  color: colors.error,
                ),
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          // Optional product image row
          Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: colors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(HishabRadius.sm),
                  border: Border.all(color: colors.borderSubtle),
                ),
                clipBehavior: Clip.antiAlias,
                child: _imagePath != null && File(_imagePath!).existsSync()
                    ? Image.file(
                        File(_imagePath!),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            Icon(LucideIcons.package, color: colors.textMuted),
                      )
                    : Icon(LucideIcons.image, color: colors.textMuted),
              ),
              const SizedBox(width: HishabSpacing.sm),
              Expanded(
                child: Wrap(
                  spacing: HishabSpacing.xs,
                  runSpacing: HishabSpacing.xs,
                  children: [
                    HishabSecondaryButton(
                      label: _imagePath == null
                          ? 'Optional Image'
                          : 'Change Image',
                      icon: LucideIcons.upload,
                      compact: true,
                      onPressed: _pickProductImage,
                    ),
                    if (_imagePath != null)
                      HishabGhostButton(
                        label: 'Remove',
                        compact: true,
                        onPressed: () => setState(() => _imagePath = null),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Product Name',
            hintText: 'e.g. Napa Extra 500mg / Miniket Rice',
            controller: _nameCtrl,
            validator: HishabValidators.requiredText(
              'Product name is required',
            ),
          ),
          const SizedBox(height: HishabSpacing.xs),
          LayoutBuilder(
            builder: (ctx, c) {
              final verticalField = HishabDropdownField<ProductVerticalType>(
                label: 'Product Type / Vertical',
                value: _verticalType,
                items: [
                  for (final v in ProductVerticalType.values)
                    DropdownMenuItem(value: v, child: Text(v.displayName)),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() {
                      _verticalType = v;
                      if (v.defaultsToBatchExpiry) {
                        _trackBatchExpiry = true;
                      }
                    });
                  }
                },
              );
              final skuField = HishabTextField(
                label: 'SKU Code',
                controller: _skuCtrl,
                validator: HishabValidators.skuCode(),
              );
              if (c.maxWidth >= 420) {
                return Row(
                  children: [
                    Expanded(child: verticalField),
                    const SizedBox(width: HishabSpacing.xs),
                    Expanded(child: skuField),
                  ],
                );
              }
              return Column(
                children: [
                  verticalField,
                  const SizedBox(height: HishabSpacing.xs),
                  skuField,
                ],
              );
            },
          ),
          const SizedBox(height: HishabSpacing.xs),
          LayoutBuilder(
            builder: (ctx, c) {
              final brandField = HishabTextField(
                label: 'Brand (Optional)',
                hintText: widget.brands.isNotEmpty
                    ? widget.brands.first.name
                    : 'e.g. Square / ACI',
                controller: _brandCtrl,
              );
              final catField = HishabTextField(
                label: 'Category (Optional)',
                hintText: widget.categories.isNotEmpty
                    ? widget.categories.first.name
                    : 'e.g. Beverages / Medicine',
                controller: _categoryCtrl,
              );
              if (c.maxWidth >= 420) {
                return Row(
                  children: [
                    Expanded(child: brandField),
                    const SizedBox(width: HishabSpacing.xs),
                    Expanded(child: catField),
                  ],
                );
              }
              return Column(
                children: [
                  brandField,
                  const SizedBox(height: HishabSpacing.xs),
                  catField,
                ],
              );
            },
          ),
          const SizedBox(height: HishabSpacing.xs),
          LayoutBuilder(
            builder: (ctx, c) {
              final variantField = HishabTextField(
                label: 'Variant',
                hintText: 'Default / 1 Litre / Size L',
                controller: _variantNameCtrl,
                validator: HishabValidators.requiredText(
                  'Variant name is required',
                ),
              );
              final supplierField = HishabTextField(
                label: 'Supplier (Optional)',
                hintText: widget.suppliers.isNotEmpty
                    ? widget.suppliers.first.name
                    : 'e.g. Dhaka Wholesale Ltd.',
                controller: _supplierCtrl,
              );
              if (c.maxWidth >= 420) {
                return Row(
                  children: [
                    Expanded(child: variantField),
                    const SizedBox(width: HishabSpacing.xs),
                    Expanded(child: supplierField),
                  ],
                );
              }
              return Column(
                children: [
                  variantField,
                  const SizedBox(height: HishabSpacing.xs),
                  supplierField,
                ],
              );
            },
          ),
          if (_verticalType == ProductVerticalType.pharmacy ||
              _trackBatchExpiry) ...[
            const SizedBox(height: HishabSpacing.xs),
            HishabTextField(
              label: 'Generic / Salt Name (Pharmacy)',
              hintText: 'e.g. Paracetamol + Caffeine',
              controller: _genericCtrl,
            ),
          ],
          const SizedBox(height: HishabSpacing.xs),
          LayoutBuilder(
            builder: (ctx, c) {
              final sellField = HishabTextField(
                label:
                    'Selling Price (${widget.session.business.currencyCode})',
                hintText: '0.00',
                controller: _sellingPriceCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                tabularNumbers: true,
                validator: HishabValidators.positiveAmount(
                  requiredMessage: 'Selling price is required',
                ),
              );
              if (!_canViewCost) {
                return sellField;
              }
              final buyField = HishabTextField(
                label:
                    'Purchase Cost (${widget.session.business.currencyCode})',
                hintText: '0.00',
                controller: _purchasePriceCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                tabularNumbers: true,
              );
              if (c.maxWidth >= 420) {
                return Row(
                  children: [
                    Expanded(child: buyField),
                    const SizedBox(width: HishabSpacing.xs),
                    Expanded(child: sellField),
                  ],
                );
              }
              return Column(
                children: [
                  buyField,
                  const SizedBox(height: HishabSpacing.xs),
                  sellField,
                ],
              );
            },
          ),
          const SizedBox(height: HishabSpacing.xs),
          LayoutBuilder(
            builder: (ctx, c) {
              final unitDropdown = HishabDropdownField<String>(
                label: 'Base Unit',
                value: _baseUnitId ?? widget.units.first.id,
                items: [
                  for (final u in widget.units)
                    DropdownMenuItem(
                      value: u.id,
                      child: Text('${u.name} (${u.symbol})'),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() {
                      _baseUnitId = v;
                      _unitConversions.removeWhere((c) => c.unitId == v);
                      if (_conversionUnitId == v) {
                        _conversionUnitId = null;
                      }
                    });
                  }
                },
              );
              final minField = HishabTextField(
                label: 'Minimum Stock Alert',
                controller: _minStockCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                tabularNumbers: true,
              );
              if (c.maxWidth >= 420) {
                return Row(
                  children: [
                    Expanded(child: unitDropdown),
                    const SizedBox(width: HishabSpacing.xs),
                    Expanded(child: minField),
                  ],
                );
              }
              return Column(
                children: [
                  unitDropdown,
                  const SizedBox(height: HishabSpacing.xs),
                  minField,
                ],
              );
            },
          ),
          if (otherUnits.isNotEmpty) ...[
            const SizedBox(height: HishabSpacing.xs),
            Text(
              'Unit Conversions (Optional)',
              style: HishabTypography.captionMeta.copyWith(
                fontWeight: FontWeight.w600,
                color: colors.textDark,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    initialValue: _conversionUnitId,
                    isExpanded: true,
                    decoration: const InputDecoration(hintText: 'Alt Unit'),
                    items: [
                      for (final u in otherUnits)
                        DropdownMenuItem(value: u.id, child: Text(u.symbol)),
                    ],
                    onChanged: (v) => setState(() => _conversionUnitId = v),
                  ),
                ),
                const SizedBox(width: HishabSpacing.xs),
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: _conversionFactorCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(hintText: '= X $baseSymbol'),
                  ),
                ),
                const SizedBox(width: HishabSpacing.xs),
                HishabSecondaryButton(
                  label: 'Link',
                  compact: true,
                  onPressed: _addUnitConversion,
                ),
              ],
            ),
            if (_unitConversions.isNotEmpty) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: HishabSpacing.xs,
                runSpacing: HishabSpacing.xs,
                children: [
                  for (final conv in _unitConversions)
                    InputChip(
                      label: Text(
                        '1 ${unitsById[conv.unitId]?.symbol ?? ''} = '
                        '${UnitConversionCalculator.formatScaledQty(conv.factorToBaseScaled)} $baseSymbol',
                      ),
                      onDeleted: () => setState(
                        () => _unitConversions.removeWhere(
                          (c) => c.unitId == conv.unitId,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
          const SizedBox(height: HishabSpacing.sm),
          Text(
            'Barcode Aliases (Optional — leave blank for manual products)',
            style: HishabTypography.captionMeta.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.textDark,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _barcodeInputCtrl,
                  decoration: const InputDecoration(
                    hintText: 'EAN-13, UPC, Code128 or QR',
                  ),
                  onFieldSubmitted: _addBarcode,
                ),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabIconButton(
                icon: LucideIcons.scanBarcode,
                tooltip: 'Scan barcode',
                onPressed: _scanBarcodeIntoProduct,
              ),
              const SizedBox(width: 4),
              HishabSecondaryButton(
                label: 'Add',
                compact: true,
                onPressed: () => _addBarcode(_barcodeInputCtrl.text),
              ),
            ],
          ),
          if (_barcodes.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: HishabSpacing.xs,
              runSpacing: HishabSpacing.xs,
              children: [
                for (final bc in _barcodes)
                  InputChip(
                    label: Text(
                      '${bc.value} (${(bc.symbology ?? BarcodeClassifier.classify(bc.value)).displayName})',
                    ),
                    onDeleted: () => setState(
                      () => _barcodes.removeWhere((b) => b.value == bc.value),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: HishabSpacing.xs),
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Track Expiry & Batch Numbers (Pharmacy)'),
              value: _trackBatchExpiry,
              onChanged: (v) => setState(() => _trackBatchExpiry = v),
            ),
          ),
          if (!_isEditing && _trackInventory) ...[
            const SizedBox(height: HishabSpacing.xs),
            HishabTextField(
              label: 'Opening Quantity ($baseSymbol)',
              controller: _initialQtyCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              tabularNumbers: true,
            ),
            if (_trackBatchExpiry) ...[
              const SizedBox(height: HishabSpacing.xs),
              Row(
                children: [
                  Expanded(
                    child: HishabTextField(
                      label: 'Initial Batch No.',
                      hintText: 'e.g. B-2026',
                      controller: _batchNumberCtrl,
                    ),
                  ),
                  const SizedBox(width: HishabSpacing.xs),
                  Expanded(
                    child: HishabSecondaryButton(
                      label: _initialExpiryDate == null
                          ? 'Pick Expiry Date'
                          : _initialExpiryDate!
                                .toIso8601String()
                                .split('T')
                                .first,
                      icon: LucideIcons.calendar,
                      onPressed: _pickExpiryDate,
                    ),
                  ),
                ],
              ),
            ],
          ],
          const SizedBox(height: HishabSpacing.xs),
          Text(
            'Assigned Stores',
            style: HishabTypography.captionMeta.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.textDark,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: HishabSpacing.xs,
            runSpacing: HishabSpacing.xs,
            children: [
              for (final s in widget.stores)
                FilterChip(
                  label: Text('${s.name} (${s.code})'),
                  selected: _assignedStoreIds.contains(s.id),
                  selectedColor: colors.primaryTint,
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        _assignedStoreIds.add(s.id);
                      } else if (_assignedStoreIds.length > 1) {
                        _assignedStoreIds.remove(s.id);
                      }
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: HishabSpacing.xs),
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Product Active (Visible in POS & Catalog)'),
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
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
                label: _isEditing ? 'Save Product' : 'Create Product',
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
