import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/state/app_database_provider.dart';

class StockTransferSheetBody extends StatefulWidget {
  const StockTransferSheetBody({
    super.key,
    required this.ref,
    required this.session,
    required this.products,
    required this.stores,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final List<ProductAggregate> products;
  final List<StoreEntity> stores;

  @override
  State<StockTransferSheetBody> createState() => _StockTransferSheetBodyState();
}

class _StockTransferSheetBodyState extends State<StockTransferSheetBody> {
  final _formKey = GlobalKey<FormState>();
  final _qtyCtrl = TextEditingController();
  final _batchCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  late String _fromStoreId;
  late String _toStoreId;
  late String _productId;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fromStoreId = widget.stores.first.id;
    _toStoreId = widget.stores.length > 1
        ? widget.stores[1].id
        : widget.stores.first.id;
    _productId = widget.products.first.id;
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _batchCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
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
      final product = widget.products.firstWhere((p) => p.id == _productId);
      final qtyScaled = UnitConversionCalculator.parseQtyToScaled(
        _qtyCtrl.text,
      );
      final repo = await widget.ref.read(
        catalogInventoryRepositoryProvider.future,
      );
      await repo.transferStockBetweenStores(
        session: widget.session,
        fromStoreId: _fromStoreId,
        toStoreId: _toStoreId,
        variantId: product.primaryVariant.id,
        inputQtyScaled: qtyScaled,
        batchNumber: product.trackBatchExpiry ? _batchCtrl.text : null,
        note: _noteCtrl.text,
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
    final selectedProduct = widget.products.firstWhere(
      (p) => p.id == _productId,
    );

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[
            Text(
              _error!,
              style: HishabTypography.bodyCompact.copyWith(
                color: context.hishabColors.error,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          HishabDropdownField<String>(
            label: 'Product',
            value: _productId,
            items: [
              for (final p in widget.products)
                DropdownMenuItem(value: p.id, child: Text(p.name)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _productId = v);
            },
          ),
          const SizedBox(height: HishabSpacing.xs),
          HishabDropdownField<String>(
            label: 'From Store',
            value: _fromStoreId,
            items: [
              for (final s in widget.stores)
                DropdownMenuItem(value: s.id, child: Text(s.name)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _fromStoreId = v);
            },
          ),
          const SizedBox(height: HishabSpacing.xs),
          HishabDropdownField<String>(
            label: 'To Store',
            value: _toStoreId,
            items: [
              for (final s in widget.stores)
                DropdownMenuItem(value: s.id, child: Text(s.name)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _toStoreId = v);
            },
          ),
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(
            label: 'Quantity (${selectedProduct.baseUnit?.symbol ?? 'pcs'})',
            controller: _qtyCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            tabularNumbers: true,
            validator: HishabValidators.positiveAmount(),
          ),
          if (selectedProduct.trackBatchExpiry) ...[
            const SizedBox(height: HishabSpacing.xs),
            HishabTextField(
              label: 'Batch Number',
              controller: _batchCtrl,
              validator: HishabValidators.requiredText(
                'Batch number required for pharmacy transfer',
              ),
            ),
          ],
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(
            label: 'Transfer Note (Optional)',
            controller: _noteCtrl,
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
                label: 'Transfer Stock',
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
