import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/design_system.dart';
import '../../../core/domain/catalog_inventory_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../../../core/hardware/barcode_scanner_service.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/responsive/hishab_breakpoints.dart';
import '../../../core/state/app_database_provider.dart';
import '../../../core/state/app_session_provider.dart';
import 'widgets/camera_barcode_scanner_sheet.dart';
import 'widgets/product_editor_sheet_body.dart';
import 'widgets/spreadsheet_import_export_sheet_body.dart';
import 'widgets/stock_adjustment_sheet_body.dart';
import 'widgets/stock_transfer_sheet_body.dart';

enum _InventoryTab { catalog, alerts, movements, setup }

class InventoryWorkspaceScreen extends ConsumerStatefulWidget {
  const InventoryWorkspaceScreen({super.key});

  @override
  ConsumerState<InventoryWorkspaceScreen> createState() =>
      _InventoryWorkspaceScreenState();
}

class _InventoryWorkspaceScreenState
    extends ConsumerState<InventoryWorkspaceScreen> {
  final _searchCtrl = TextEditingController();
  final _hidFocusNode = FocusNode();
  final _hidController = HidBarcodeWedgeController();
  StreamSubscription<ScannedBarcodeEvent>? _hidSub;

  _InventoryTab _activeTab = _InventoryTab.catalog;
  bool _loading = false;
  String? _error;

  String? _loadedBusinessId;
  String? _filterStoreId;
  String? _filterCategoryId;
  bool _activeOnly = false;
  bool _lowStockOnly = false;
  int _expiryDaysWindow = 30;
  HidScanSuffix _hidSuffix = HidScanSuffix.enterOrTab;

  List<ProductAggregate> _products = const <ProductAggregate>[];
  List<LowStockAlertItem> _lowStockAlerts = const <LowStockAlertItem>[];
  List<ExpiryAlertItem> _expiryAlerts = const <ExpiryAlertItem>[];
  List<StockMovementEntity> _movements = const <StockMovementEntity>[];
  List<MeasureUnitEntity> _units = const <MeasureUnitEntity>[];
  List<CategoryEntity> _categories = const <CategoryEntity>[];
  List<BrandEntity> _brands = const <BrandEntity>[];
  List<SupplierSummary> _suppliers = const <SupplierSummary>[];

  @override
  void initState() {
    super.initState();
    _hidSub = _hidController.scans.listen((event) {
      if (mounted) {
        _handleScannedBarcode(event);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = ref.read(appSessionProvider).activeSession;
    if (session != null && _loadedBusinessId != session.business.id) {
      _loadedBusinessId = session.business.id;
      _filterStoreId = session.activeStore.id;
      Future<void>.microtask(_loadAll);
    }
  }

  @override
  void dispose() {
    _hidSub?.cancel();
    _hidController.dispose();
    _hidFocusNode.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null ||
        !session.hasPermission(HishabPermission.catalogViewSell)) {
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final repo = await ref.read(catalogInventoryRepositoryProvider.future);
      final targetStoreId = _filterStoreId ?? session.activeStore.id;
      final products = await repo.listProducts(
        session: session,
        storeId: _filterStoreId,
        searchQuery: _searchCtrl.text,
        categoryId: _filterCategoryId,
        activeOnly: _activeOnly,
        lowStockOnly: _lowStockOnly,
      );
      final units = await repo.listUnits(session);
      final categories = await repo.listCategories(session);
      final brands = await repo.listBrands(session);
      final suppliers = await repo.listSuppliers(session);

      final canViewStock = session.hasPermission(
        HishabPermission.inventoryViewStock,
      );
      final lowStock = canViewStock
          ? await repo.listLowStockAlerts(
              session: session,
              storeId: _filterStoreId,
            )
          : const <LowStockAlertItem>[];
      final expiry = canViewStock
          ? await repo.listExpiryAlerts(
              session: session,
              storeId: _filterStoreId,
              withinDays: _expiryDaysWindow,
            )
          : const <ExpiryAlertItem>[];
      final movements = canViewStock
          ? await repo.listStockMovements(
              session: session,
              storeId: targetStoreId,
              limit: 80,
            )
          : const <StockMovementEntity>[];

      if (mounted) {
        setState(() {
          _products = products;
          _units = units;
          _categories = categories;
          _brands = brands;
          _suppliers = suppliers;
          _lowStockAlerts = lowStock;
          _expiryAlerts = expiry;
          _movements = movements;
          _loading = false;
        });
      }
    } on Object catch (err) {
      if (mounted) {
        setState(() {
          _error = err.toString();
          _loading = false;
        });
      }
    }
  }

  void _handleHidKeyEvent(KeyEvent event) {
    final focusedWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (focusedWidget is EditableText) {
      return;
    }
    _hidController.feedKeyEvent(event);
  }

  Future<void> _openBarcodeScanLookup(AuthenticatedStaffSession session) async {
    final event = await showBarcodeScanOrManualModal(
      context: context,
      hidConfig: _hidController.config,
    );
    if (event != null && mounted) {
      await _handleScannedBarcode(event);
    }
  }

  Future<void> _handleScannedBarcode(ScannedBarcodeEvent event) async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) {
      return;
    }
    final BarcodeLookupResult? result;
    try {
      final repo = await resolveWidgetProviderFuture(
        ref,
        catalogInventoryRepositoryProvider,
      );
      result = await repo.lookupByBarcode(
        session: session,
        barcode: event.barcode,
        storeId: _filterStoreId ?? session.activeStore.id,
      );
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(context, message: '$e', isError: true);
      }
      return;
    }

    if (!mounted) {
      return;
    }

    if (result != null) {
      final matched = result;
      final symbol = matched.product.baseUnit?.symbol ?? 'pcs';
      final action = await showHishabAdaptiveSheetOrDialog<String>(
        context: context,
        title: matched.product.name,
        subtitle:
            'Matched ${matched.matchedBarcode.symbology.displayName}: ${matched.matchedBarcode.barcodeValue} (${event.source.name})',
        bodyBuilder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'SKU: ${matched.variant.sku} · Variant: ${matched.variant.variantName}',
              style: HishabTypography.bodyStrong,
            ),
            const SizedBox(height: HishabSpacing.xs),
            Text(
              'Store On-Hand: ${UnitConversionCalculator.formatScaledQty(matched.storeOnHandScaled)} $symbol · '
              'Selling Price: ${RegionalCurrency.fromCode(session.business.currencyCode).symbol}${MoneyPaisa(matched.variant.sellingPricePaisa).asBdt.toStringAsFixed(2)}',
              style: HishabTypography.bodyCompact,
            ),
            if (matched.batches.isNotEmpty) ...[
              const SizedBox(height: HishabSpacing.xs),
              Text(
                'Active Batches: ${matched.batches.map((b) => '${b.batchNumber} (${UnitConversionCalculator.formatScaledQty(b.onHandQtyScaled)})').join(', ')}',
                style: HishabTypography.captionMeta,
              ),
            ],
            const SizedBox(height: HishabSpacing.md),
            Wrap(
              spacing: HishabSpacing.xs,
              runSpacing: HishabSpacing.xs,
              alignment: WrapAlignment.end,
              children: [
                HishabSecondaryButton(
                  label: 'Close',
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                if (session.hasPermission(HishabPermission.inventoryAdjust) &&
                    matched.product.trackInventory)
                  HishabSecondaryButton(
                    label: 'Adjust Stock',
                    onPressed: () => Navigator.of(ctx).pop('adjust'),
                  ),
                if (session.hasPermission(HishabPermission.catalogManage))
                  HishabPrimaryButton(
                    label: 'Edit Product',
                    onPressed: () => Navigator.of(ctx).pop('edit'),
                  ),
              ],
            ),
          ],
        ),
      );

      if (!mounted) {
        return;
      }
      if (action == 'edit') {
        await _openProductEditor(session, existing: matched.product);
      } else if (action == 'adjust') {
        await _openStockAdjustment(session, matched.product);
      }
      return;
    }

    // Barcode not found in local HishabFlow database — never assume product name.
    final canCreate = session.hasPermission(HishabPermission.catalogManage);
    final canQuickLink = session.hasPermission(
      HishabPermission.catalogQuickBarcodeLink,
    );
    final action = await showHishabAdaptiveSheetOrDialog<String>(
      context: context,
      title: 'Barcode Not Found Locally',
      subtitle:
          'Scanned ${event.symbology.displayName} "${event.barcode}" is not yet in ${session.business.name}\'s catalog.',
      bodyBuilder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'HishabFlow only resolves barcodes registered in your own local business catalog.',
            style: HishabTypography.bodyCompact,
          ),
          const SizedBox(height: HishabSpacing.md),
          Wrap(
            spacing: HishabSpacing.xs,
            runSpacing: HishabSpacing.xs,
            alignment: WrapAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Dismiss',
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              if (canQuickLink && _products.isNotEmpty)
                HishabSecondaryButton(
                  label: 'Link to Existing',
                  onPressed: () => Navigator.of(ctx).pop('link'),
                ),
              if (canCreate)
                HishabPrimaryButton(
                  label: 'Create Product',
                  onPressed: () => Navigator.of(ctx).pop('create'),
                ),
            ],
          ),
        ],
      ),
    );

    if (!mounted) {
      return;
    }
    if (action == 'create') {
      await _openProductEditor(session, initialBarcode: event.barcode);
    } else if (action == 'link') {
      await _openLinkBarcodeToExistingModal(session, event);
    }
  }

  Future<void> _openLinkBarcodeToExistingModal(
    AuthenticatedStaffSession session,
    ScannedBarcodeEvent event,
  ) async {
    final targetProduct =
        await showHishabAdaptiveSheetOrDialog<ProductAggregate>(
          context: context,
          title: 'Link Barcode "${event.barcode}"',
          subtitle: 'Choose an existing product to add this barcode alias.',
          bodyBuilder: (ctx) => ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _products.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, idx) {
                final p = _products[idx];
                return ListTile(
                  dense: true,
                  title: Text(p.name, style: HishabTypography.bodyStrong),
                  subtitle: Text('SKU: ${p.primarySku}'),
                  onTap: () => Navigator.of(ctx).pop(p),
                );
              },
            ),
          ),
        );
    if (targetProduct == null || !mounted) {
      return;
    }
    try {
      final repo = await resolveWidgetProviderFuture(
        ref,
        catalogInventoryRepositoryProvider,
      );
      await repo.addBarcodeAlias(
        session: session,
        variantId: targetProduct.primaryVariant.id,
        barcodeValue: event.barcode,
        symbology: event.symbology,
      );
      if (mounted) {
        showHishabSnackBar(
          context,
          message: 'Linked "${event.barcode}" to ${targetProduct.name}.',
        );
        await _loadAll();
      }
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(context, message: '$e', isError: true);
      }
    }
  }

  Future<void> _openProductEditor(
    AuthenticatedStaffSession session, {
    ProductAggregate? existing,
    String? initialBarcode,
  }) async {
    final saved = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: existing == null ? 'Add Product' : 'Edit ${existing.name}',
      desktopMaxWidth: 640,
      bodyBuilder: (_) => ProductEditorSheetBody(
        ref: ref,
        session: session,
        stores: session.accessibleStores,
        units: _units,
        categories: _categories,
        brands: _brands,
        suppliers: _suppliers,
        existing: existing,
        initialBarcode: initialBarcode,
      ),
    );
    if ((saved ?? false) && mounted) {
      await _loadAll();
    }
  }

  Future<void> _openStockAdjustment(
    AuthenticatedStaffSession session,
    ProductAggregate product, {
    String? storeId,
    String? batchNumber,
  }) async {
    final saved = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: AppLocalizations.of(context).inventoryActionAdjustStock,
      bodyBuilder: (_) => StockAdjustmentSheetBody(
        ref: ref,
        session: session,
        product: product,
        units: _units,
        initialStoreId: storeId ?? _filterStoreId,
        initialBatchNumber: batchNumber,
      ),
    );
    if ((saved ?? false) && mounted) {
      await _loadAll();
    }
  }

  Future<void> _openStockTransfer(AuthenticatedStaffSession session) async {
    final tracked = _products.where((p) => p.trackInventory).toList();
    if (tracked.isEmpty || session.accessibleStores.length < 2) {
      return;
    }
    final transferred = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: AppLocalizations.of(context).inventoryActionTransferStock,
      bodyBuilder: (_) => StockTransferSheetBody(
        ref: ref,
        session: session,
        products: tracked,
        stores: session.accessibleStores,
      ),
    );
    if ((transferred ?? false) && mounted) {
      await _loadAll();
    }
  }

  Future<void> _openSpreadsheetModal(AuthenticatedStaffSession session) async {
    final changed = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: AppLocalizations.of(context).inventoryActionImportExport,
      subtitle:
          'Import or export retail catalog and stock in CSV or Excel (.xlsx).',
      bodyBuilder: (_) => SpreadsheetImportExportSheetBody(
        ref: ref,
        session: session,
        products: _products,
        selectedStoreId: _filterStoreId ?? session.activeStore.id,
      ),
    );
    if ((changed ?? false) && mounted) {
      await _loadAll();
    }
  }

  Future<void> _openCustomUnitModal(AuthenticatedStaffSession session) async {
    final created = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: 'Create Custom Unit',
      subtitle: 'Define shop-specific units & conversion factors (e.g. 1 Bosta = 50 kg).',
      bodyBuilder: (_) => _CreateCustomUnitBody(
        ref: ref,
        session: session,
        existingUnits: _units,
      ),
    );
    if ((created ?? false) && mounted) {
      await _loadAll();
    }
  }

  Future<void> _openQuickMetadataCreateModal({
    required AuthenticatedStaffSession session,
    required String title,
    required String fieldLabel,
    required Future<void> Function(String name) onSave,
  }) async {
    final created = await showHishabAdaptiveSheetOrDialog<bool>(
      context: context,
      title: title,
      bodyBuilder: (_) =>
          _QuickMetadataNameBody(label: fieldLabel, onSave: onSave),
    );
    if ((created ?? false) && mounted) {
      await _loadAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;
    final session = ref.watch(appSessionProvider).activeSession;
    final pad = HishabBreakpoints.pagePadding(
      HishabBreakpoints.tierOf(context),
    );

    if (session == null) {
      return const SizedBox.shrink();
    }

    if (!session.hasPermission(HishabPermission.catalogViewSell)) {
      return SingleChildScrollView(
        padding: EdgeInsets.all(pad),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: HishabErrorState(
              title: l10n.accessDeniedTitle,
              message: l10n.accessDeniedBody(
                session.role.name,
                HishabPermission.catalogViewSell,
              ),
            ),
          ),
        ),
      );
    }

    final canManageCatalog = session.hasPermission(
      HishabPermission.catalogManage,
    );
    final canViewStock = session.hasPermission(
      HishabPermission.inventoryViewStock,
    );
    final availableTabs = <_InventoryTab>[
      _InventoryTab.catalog,
      if (canViewStock) _InventoryTab.alerts,
      if (canViewStock) _InventoryTab.movements,
      _InventoryTab.setup,
    ];
    if (!availableTabs.contains(_activeTab)) {
      _activeTab = availableTabs.first;
    }

    return KeyboardListener(
      focusNode: _hidFocusNode,
      onKeyEvent: _handleHidKeyEvent,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: HishabSizes.maxPageContentWidth,
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.all(pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HishabCard(
                  padding: const EdgeInsets.all(HishabSpacing.sm),
                  child: Wrap(
                    spacing: HishabSpacing.xs,
                    runSpacing: HishabSpacing.xs,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: HishabSpacing.xs,
                        runSpacing: HishabSpacing.xs,
                        children: [
                          for (final tab in availableTabs)
                            ChoiceChip(
                              label: Text(switch (tab) {
                                _InventoryTab.catalog =>
                                  l10n.inventoryTabCatalog,
                                _InventoryTab.alerts =>
                                  '${l10n.inventoryTabAlerts} (${_lowStockAlerts.length + _expiryAlerts.length})',
                                _InventoryTab.movements =>
                                  l10n.inventoryTabMovements,
                                _InventoryTab.setup => l10n.inventoryTabSetup,
                              }),
                              selected: _activeTab == tab,
                              selectedColor: colors.primaryTint,
                              onSelected: (_) =>
                                  setState(() => _activeTab = tab),
                            ),
                        ],
                      ),
                      Wrap(
                        spacing: HishabSpacing.xs,
                        runSpacing: HishabSpacing.xs,
                        children: [
                          HishabSecondaryButton(
                            label: l10n.inventoryActionScanBarcode,
                            icon: LucideIcons.scanBarcode,
                            compact: true,
                            onPressed: () => _openBarcodeScanLookup(session),
                          ),
                          HishabSecondaryButton(
                            label: l10n.inventoryActionImportExport,
                            icon: LucideIcons.fileSpreadsheet,
                            compact: true,
                            onPressed: () => _openSpreadsheetModal(session),
                          ),
                          if (canManageCatalog)
                            HishabPrimaryButton(
                              label: l10n.inventoryActionAddProduct,
                              icon: LucideIcons.plus,
                              compact: true,
                              onPressed: () => _openProductEditor(session),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: HishabSpacing.md),
                if (_loading)
                  const HishabLoadingState(
                    message: 'Loading catalog & store inventory...',
                  )
                else if (_error != null)
                  HishabErrorState(
                    title: 'Failed to load inventory',
                    message: _error!,
                    retryLabel: l10n.actionRetry,
                    onRetry: _loadAll,
                  )
                else
                  switch (_activeTab) {
                    _InventoryTab.catalog => _buildCatalogTab(context, session),
                    _InventoryTab.alerts => _buildAlertsTab(context, session),
                    _InventoryTab.movements => _buildMovementsTab(
                      context,
                      session,
                    ),
                    _InventoryTab.setup => _buildSetupTab(context, session),
                  },
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCatalogTab(
    BuildContext context,
    AuthenticatedStaffSession session,
  ) {
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;
    final canViewCost = session.hasPermission(HishabPermission.catalogViewCost);
    final canManageCatalog = session.hasPermission(
      HishabPermission.catalogManage,
    );
    final canAdjustStock = session.hasPermission(
      HishabPermission.inventoryAdjust,
    );
    final currencySymbol = RegionalCurrency.fromCode(
      session.business.currencyCode,
    ).symbol;
    final displayStoreId = _filterStoreId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HishabCard(
          padding: const EdgeInsets.all(HishabSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (ctx, c) {
                  final wide = c.maxWidth >= 640;
                  final searchField = HishabSearchField(
                    controller: _searchCtrl,
                    hintText: l10n.inventorySearchHint,
                    onChanged: (_) => _loadAll(),
                    onClear: () {
                      _searchCtrl.clear();
                      _loadAll();
                    },
                  );
                  final storeDropdown = DropdownButtonFormField<String?>(
                    initialValue: _filterStoreId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Store View'),
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(
                          l10n.inventoryAllStores,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      for (final s in session.accessibleStores)
                        DropdownMenuItem<String?>(
                          value: s.id,
                          child: Text(
                            '${s.name} (${s.code})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      setState(() => _filterStoreId = v);
                      _loadAll();
                    },
                  );
                  final catDropdown = DropdownButtonFormField<String?>(
                    initialValue: _filterCategoryId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text(
                          'All Categories',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      for (final cat in _categories)
                        DropdownMenuItem<String?>(
                          value: cat.id,
                          child: Text(
                            cat.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      setState(() => _filterCategoryId = v);
                      _loadAll();
                    },
                  );

                  if (wide) {
                    return Row(
                      children: [
                        Expanded(flex: 3, child: searchField),
                        const SizedBox(width: HishabSpacing.xs),
                        Expanded(flex: 2, child: storeDropdown),
                        const SizedBox(width: HishabSpacing.xs),
                        Expanded(flex: 2, child: catDropdown),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      searchField,
                      const SizedBox(height: HishabSpacing.xs),
                      storeDropdown,
                      const SizedBox(height: HishabSpacing.xs),
                      catDropdown,
                    ],
                  );
                },
              ),
              const SizedBox(height: HishabSpacing.xs),
              Wrap(
                spacing: HishabSpacing.xs,
                runSpacing: HishabSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    label: Text(l10n.inventoryLowStockOnly),
                    selected: _lowStockOnly,
                    selectedColor: colors.warningTint,
                    onSelected: (v) {
                      setState(() => _lowStockOnly = v);
                      _loadAll();
                    },
                  ),
                  FilterChip(
                    label: Text(l10n.inventoryActiveOnly),
                    selected: _activeOnly,
                    selectedColor: colors.primaryTint,
                    onSelected: (v) {
                      setState(() => _activeOnly = v);
                      _loadAll();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabDataTable<ProductAggregate>(
          items: _products,
          mobileCardTitle: (p) => '${p.name} (${p.primarySku})',
          emptyTitle: l10n.inventoryNoProductsTitle,
          emptyMessage: l10n.inventoryNoProductsBody,
          onRowTap: canManageCatalog
              ? (p) => _openProductEditor(session, existing: p)
              : null,
          columns: [
            HishabColumn<ProductAggregate>(
              label: 'Product / Variant',
              flex: 3,
              sortValue: (p) => p.name.toLowerCase(),
              cellBuilder: (_, p) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HishabTypography.bodyStrong,
                  ),
                  Text(
                    [
                      p.primarySku,
                      if (p.brand != null) p.brand!.name,
                      if (p.category != null) p.category!.name,
                      if (p.genericName != null) p.genericName!,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HishabTypography.captionMeta,
                  ),
                ],
              ),
            ),
            HishabColumn<ProductAggregate>(
              label: 'Barcodes',
              flex: 2,
              cellBuilder: (_, p) => Text(
                p.barcodes.isEmpty
                    ? 'Manual (No Barcode)'
                    : p.barcodes.map((b) => b.barcodeValue).join(', '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: HishabTypography.captionMeta,
              ),
            ),
            if (canViewCost)
              HishabColumn<ProductAggregate>(
                label: 'Cost',
                flex: 1,
                numeric: true,
                sortValue: (p) => p.primaryVariant.purchasePricePaisa ?? 0,
                cellBuilder: (_, p) => Text(
                  '$currencySymbol${MoneyPaisa(p.primaryVariant.purchasePricePaisa ?? 0).asBdt.toStringAsFixed(2)}',
                  style: HishabTypography.numericCell,
                ),
              ),
            HishabColumn<ProductAggregate>(
              label: 'Sell Price',
              flex: 1,
              numeric: true,
              sortValue: (p) => p.primaryVariant.sellingPricePaisa,
              cellBuilder: (_, p) => Text(
                '$currencySymbol${MoneyPaisa(p.primaryVariant.sellingPricePaisa).asBdt.toStringAsFixed(2)}',
                style: HishabTypography.numericCell,
              ),
            ),
            HishabColumn<ProductAggregate>(
              label: 'On Hand',
              flex: 2,
              numeric: true,
              sortValue: (p) => p.totalOnHandForStore(displayStoreId),
              cellBuilder: (_, p) {
                final qty = p.totalOnHandForStore(displayStoreId);
                final symbol = p.baseUnit?.symbol ?? 'pcs';
                final isLow = p.isLowStockForStore(
                  displayStoreId ?? session.activeStore.id,
                );
                return Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      p.trackInventory
                          ? '${UnitConversionCalculator.formatScaledQty(qty)} $symbol'
                          : 'Non-Stock',
                      style: HishabTypography.numericCell.copyWith(
                        color: isLow ? colors.warningText : colors.textDark,
                      ),
                    ),
                    if (!p.isActive)
                      const HishabStatusBadge(
                        label: 'Inactive',
                        tone: HishabStatusTone.neutral,
                      )
                    else if (isLow)
                      const HishabStatusBadge(
                        label: 'Low',
                        tone: HishabStatusTone.warning,
                      ),
                  ],
                );
              },
            ),
            if (canAdjustStock || canManageCatalog)
              HishabColumn<ProductAggregate>(
                label: 'Actions',
                flex: 2,
                cellBuilder: (_, p) => Wrap(
                  spacing: 4,
                  children: [
                    if (canAdjustStock && p.trackInventory)
                      HishabIconButton(
                        icon: LucideIcons.arrowUpDown,
                        tooltip: 'Adjust stock',
                        onPressed: () => _openStockAdjustment(session, p),
                      ),
                    if (canManageCatalog)
                      HishabIconButton(
                        icon: LucideIcons.pencil,
                        tooltip: 'Edit product',
                        onPressed: () =>
                            _openProductEditor(session, existing: p),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildAlertsTab(
    BuildContext context,
    AuthenticatedStaffSession session,
  ) {
    final canAdjust = session.hasPermission(HishabPermission.inventoryAdjust);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Low Stock Alerts (${_lowStockAlerts.length})',
                style: HishabTypography.sectionHeader,
              ),
              const SizedBox(height: HishabSpacing.sm),
              HishabDataTable<LowStockAlertItem>(
                items: _lowStockAlerts,
                mobileCardTitle: (a) => '${a.productName} (${a.storeName})',
                emptyTitle: 'Stock levels healthy',
                emptyMessage:
                    'No assigned active products are below minimum stock.',
                columns: [
                  HishabColumn<LowStockAlertItem>(
                    label: 'Product',
                    flex: 3,
                    cellBuilder: (_, a) => Text(
                      '${a.productName} (${a.primarySku})',
                      style: HishabTypography.bodyStrong,
                    ),
                  ),
                  HishabColumn<LowStockAlertItem>(
                    label: 'Store',
                    flex: 2,
                    cellBuilder: (_, a) =>
                        Text(a.storeName, style: HishabTypography.bodyCompact),
                  ),
                  HishabColumn<LowStockAlertItem>(
                    label: 'On Hand / Min',
                    flex: 2,
                    numeric: true,
                    cellBuilder: (_, a) => Text(
                      '${UnitConversionCalculator.formatScaledQty(a.onHandQtyScaled)} / '
                      '${UnitConversionCalculator.formatScaledQty(a.minStockThresholdScaled)} ${a.unitSymbol}',
                      style: HishabTypography.numericCell,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.xs,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Pharmacy Batch & Expiry Alerts (${_expiryAlerts.length})',
                    style: HishabTypography.sectionHeader,
                  ),
                  Wrap(
                    spacing: HishabSpacing.xs,
                    children: [
                      for (final days in const <int>[0, 30, 90])
                        ChoiceChip(
                          label: Text(days == 0 ? 'Expired' : 'Within $days d'),
                          selected: _expiryDaysWindow == days,
                          onSelected: (_) {
                            setState(() => _expiryDaysWindow = days);
                            _loadAll();
                          },
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: HishabSpacing.sm),
              HishabDataTable<ExpiryAlertItem>(
                items: _expiryAlerts,
                mobileCardTitle: (e) =>
                    '${e.productName} · Batch ${e.batchNumber}',
                emptyTitle: 'No expiring batches in selected window',
                emptyMessage: 'Pharmacy batch lots with upcoming or past expiry dates appear here.',
                columns: [
                  HishabColumn<ExpiryAlertItem>(
                    label: 'Medicine / Batch',
                    flex: 3,
                    cellBuilder: (_, e) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(e.productName, style: HishabTypography.bodyStrong),
                        Text(
                          'Batch ${e.batchNumber} · ${e.storeName}',
                          style: HishabTypography.captionMeta,
                        ),
                      ],
                    ),
                  ),
                  HishabColumn<ExpiryAlertItem>(
                    label: 'Expiry',
                    flex: 2,
                    cellBuilder: (_, e) => HishabStatusBadge(
                      label: e.isExpired
                          ? 'EXPIRED (${DateFormat('yyyy-MM-dd').format(DateTime.fromMillisecondsSinceEpoch(e.expiryDateMs, isUtc: true))})'
                          : '${e.daysRemaining}d left',
                      tone: e.isExpired
                          ? HishabStatusTone.error
                          : HishabStatusTone.warning,
                    ),
                  ),
                  HishabColumn<ExpiryAlertItem>(
                    label: 'Qty',
                    flex: 1,
                    numeric: true,
                    cellBuilder: (_, e) => Text(
                      '${UnitConversionCalculator.formatScaledQty(e.onHandQtyScaled)} ${e.unitSymbol}',
                      style: HishabTypography.numericCell,
                    ),
                  ),
                  if (canAdjust)
                    HishabColumn<ExpiryAlertItem>(
                      label: 'Write-Off',
                      flex: 1,
                      cellBuilder: (_, e) => HishabIconButton(
                        icon: LucideIcons.trash2,
                        tooltip: 'Write off expired batch',
                        onPressed: () {
                          final product = _products
                              .where((p) => p.id == e.productId)
                              .firstOrNull;
                          if (product != null) {
                            _openStockAdjustment(
                              session,
                              product,
                              storeId: e.storeId,
                              batchNumber: e.batchNumber,
                            );
                          }
                        },
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMovementsTab(
    BuildContext context,
    AuthenticatedStaffSession session,
  ) {
    final l10n = AppLocalizations.of(context);
    final colors = context.hishabColors;
    final canTransfer =
        session.hasPermission(HishabPermission.inventoryTransfer) &&
        session.accessibleStores.length > 1;

    return HishabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: HishabSpacing.sm,
            runSpacing: HishabSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Stock Movement Ledger (${_movements.length})',
                style: HishabTypography.sectionHeader,
              ),
              if (canTransfer && _products.isNotEmpty)
                HishabPrimaryButton(
                  label: l10n.inventoryActionTransferStock,
                  icon: LucideIcons.arrowRightLeft,
                  compact: true,
                  onPressed: () => _openStockTransfer(session),
                ),
            ],
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabDataTable<StockMovementEntity>(
            items: _movements,
            mobileCardTitle: (m) =>
                '${m.productName} (${m.movementType.displayName})',
            emptyTitle: 'No stock movements recorded',
            emptyMessage:
                'Stock openings, adjustments, and transfers appear here.',
            columns: [
              HishabColumn<StockMovementEntity>(
                label: 'Product / Store',
                flex: 3,
                cellBuilder: (_, m) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${m.productName} (${m.sku})',
                      style: HishabTypography.bodyStrong,
                    ),
                    Text(
                      '${m.storeName}${m.batchNumber != null ? ' · Batch ${m.batchNumber}' : ''}',
                      style: HishabTypography.captionMeta,
                    ),
                  ],
                ),
              ),
              HishabColumn<StockMovementEntity>(
                label: 'Delta / Balance',
                flex: 2,
                numeric: true,
                cellBuilder: (_, m) {
                  final positive = m.qtyDeltaScaled >= 0;
                  return Text(
                    '${positive ? '+' : ''}${UnitConversionCalculator.formatScaledQty(m.qtyDeltaScaled)} '
                    '(Bal: ${UnitConversionCalculator.formatScaledQty(m.balanceAfterScaled)})',
                    style: HishabTypography.numericCell.copyWith(
                      color: positive ? colors.success : colors.error,
                    ),
                  );
                },
              ),
              HishabColumn<StockMovementEntity>(
                label: 'Reason',
                flex: 3,
                cellBuilder: (_, m) => Text(
                  '${m.movementType.displayName}'
                  '${m.reasonNote != null ? ' — ${m.reasonNote}' : ''}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.captionMeta,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSetupTab(
    BuildContext context,
    AuthenticatedStaffSession session,
  ) {
    final canManage = session.hasPermission(HishabPermission.catalogManage);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HishabCard(
          child: Wrap(
            spacing: HishabSpacing.sm,
            runSpacing: HishabSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Windows USB/Bluetooth HID Scanner Suffix',
                    style: HishabTypography.sectionHeader,
                  ),
                  Text(
                    'Configures how hardware wedge scans finalize barcode bursts.',
                    style: HishabTypography.captionMeta,
                  ),
                ],
              ),
              SizedBox(
                width: 240,
                child: HishabDropdownField<HidScanSuffix>(
                  label: 'Terminator Suffix',
                  value: _hidSuffix,
                  items: const [
                    DropdownMenuItem(
                      value: HidScanSuffix.enterOrTab,
                      child: Text('Enter or Tab'),
                    ),
                    DropdownMenuItem(
                      value: HidScanSuffix.enter,
                      child: Text('Enter (CR / LF)'),
                    ),
                    DropdownMenuItem(
                      value: HidScanSuffix.tab,
                      child: Text('Tab'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _hidSuffix = v);
                      _hidController.updateConfig(HidScannerConfig(suffix: v));
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.xs,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Units & Conversions (${_units.length})',
                    style: HishabTypography.sectionHeader,
                  ),
                  if (canManage)
                    HishabPrimaryButton(
                      label: 'New Custom Unit',
                      icon: LucideIcons.plus,
                      compact: true,
                      onPressed: () => _openCustomUnitModal(session),
                    ),
                ],
              ),
              const SizedBox(height: HishabSpacing.sm),
              Wrap(
                spacing: HishabSpacing.xs,
                runSpacing: HishabSpacing.xs,
                children: [
                  for (final u in _units)
                    Chip(
                      label: Text(
                        u.baseUnitId == null
                            ? '${u.name} (${u.symbol})'
                            : '${u.name} (${u.symbol}) = '
                                  '${UnitConversionCalculator.formatScaledQty(u.conversionFactorScaled)} '
                                  '${_units.where((b) => b.id == u.baseUnitId).firstOrNull?.symbol ?? ''}',
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        LayoutBuilder(
          builder: (ctx, c) {
            final categoriesCard = _MetadataListCard(
              title: 'Categories (${_categories.length})',
              items: _categories.map((e) => e.name).toList(),
              onAdd: canManage
                  ? () => _openQuickMetadataCreateModal(
                      session: session,
                      title: 'Add Category',
                      fieldLabel: 'Category Name',
                      onSave: (name) async {
                        final repo = await ref.read(
                          catalogInventoryRepositoryProvider.future,
                        );
                        await repo.createCategory(session: session, name: name);
                      },
                    )
                  : null,
            );
            final brandsCard = _MetadataListCard(
              title: 'Brands (${_brands.length})',
              items: _brands.map((e) => e.name).toList(),
              onAdd: canManage
                  ? () => _openQuickMetadataCreateModal(
                      session: session,
                      title: 'Add Brand',
                      fieldLabel: 'Brand Name',
                      onSave: (name) async {
                        final repo = await ref.read(
                          catalogInventoryRepositoryProvider.future,
                        );
                        await repo.createBrand(session: session, name: name);
                      },
                    )
                  : null,
            );
            final suppliersCard = _MetadataListCard(
              title: 'Suppliers (${_suppliers.length})',
              items: _suppliers.map((e) => e.name).toList(),
              onAdd: canManage
                  ? () => _openQuickMetadataCreateModal(
                      session: session,
                      title: 'Add Supplier',
                      fieldLabel: 'Supplier Name',
                      onSave: (name) async {
                        final repo = await ref.read(
                          catalogInventoryRepositoryProvider.future,
                        );
                        await repo.createSupplier(session: session, name: name);
                      },
                    )
                  : null,
            );

            if (c.maxWidth >= 720) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: categoriesCard),
                  const SizedBox(width: HishabSpacing.sm),
                  Expanded(child: brandsCard),
                  const SizedBox(width: HishabSpacing.sm),
                  Expanded(child: suppliersCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                categoriesCard,
                const SizedBox(height: HishabSpacing.sm),
                brandsCard,
                const SizedBox(height: HishabSpacing.sm),
                suppliersCard,
              ],
            );
          },
        ),
      ],
    );
  }
}

class _MetadataListCard extends StatelessWidget {
  const _MetadataListCard({
    required this.title,
    required this.items,
    this.onAdd,
  });

  final String title;
  final List<String> items;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    return HishabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: HishabSpacing.xs,
            runSpacing: HishabSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(title, style: HishabTypography.sectionHeader),
              if (onAdd != null)
                HishabSecondaryButton(
                  label: 'Add',
                  icon: LucideIcons.plus,
                  compact: true,
                  onPressed: onAdd,
                ),
            ],
          ),
          const SizedBox(height: HishabSpacing.xs),
          if (items.isEmpty)
            Text('None yet', style: HishabTypography.captionMeta)
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final item in items) Chip(label: Text(item))],
            ),
        ],
      ),
    );
  }
}

class _CreateCustomUnitBody extends StatefulWidget {
  const _CreateCustomUnitBody({
    required this.ref,
    required this.session,
    required this.existingUnits,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final List<MeasureUnitEntity> existingUnits;

  @override
  State<_CreateCustomUnitBody> createState() => _CreateCustomUnitBodyState();
}

class _CreateCustomUnitBodyState extends State<_CreateCustomUnitBody> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _symbolCtrl = TextEditingController();
  final _factorCtrl = TextEditingController();
  bool _fractional = false;
  String? _baseUnitId;
  bool _submitting = false;
  String? _err;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _symbolCtrl.dispose();
    _factorCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _submitting = true;
      _err = null;
    });
    try {
      var factorScaled = ScaledQty.scale;
      if (_baseUnitId != null && _factorCtrl.text.trim().isNotEmpty) {
        factorScaled = UnitConversionCalculator.parseQtyToScaled(
          _factorCtrl.text,
        );
      }
      final repo = await widget.ref.read(
        catalogInventoryRepositoryProvider.future,
      );
      await repo.createCustomUnit(
        session: widget.session,
        name: _nameCtrl.text,
        symbol: _symbolCtrl.text,
        isFractional: _fractional,
        baseUnitId: _baseUnitId,
        conversionFactorScaled: factorScaled,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _err = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_err != null) ...[
            Text(
              _err!,
              style: HishabTypography.bodyCompact.copyWith(
                color: context.hishabColors.error,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          HishabTextField(
            label: 'Unit Name',
            hintText: 'e.g. Sack / Carton',
            controller: _nameCtrl,
            validator: HishabValidators.requiredText('Unit name is required'),
          ),
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(
            label: 'Symbol',
            hintText: 'e.g. sack / ctn',
            controller: _symbolCtrl,
            validator: HishabValidators.requiredText('Symbol is required'),
          ),
          const SizedBox(height: HishabSpacing.xs),
          DropdownButtonFormField<String?>(
            initialValue: _baseUnitId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Converts To Base Unit (Optional)',
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('Standalone Base Unit'),
              ),
              for (final u in widget.existingUnits)
                DropdownMenuItem<String?>(
                  value: u.id,
                  child: Text('${u.name} (${u.symbol})'),
                ),
            ],
            onChanged: (v) => setState(() => _baseUnitId = v),
          ),
          if (_baseUnitId != null) ...[
            const SizedBox(height: HishabSpacing.xs),
            HishabTextField(
              label: 'Multiplier (e.g. 50 if 1 unit = 50 base)',
              controller: _factorCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: HishabValidators.positiveAmount(),
            ),
          ],
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Allows Fractional Quantities (e.g. 0.250 kg)'),
              value: _fractional,
              onChanged: (v) => setState(() => _fractional = v),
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
                label: 'Save Unit',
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

class _QuickMetadataNameBody extends StatefulWidget {
  const _QuickMetadataNameBody({required this.label, required this.onSave});

  final String label;
  final Future<void> Function(String name) onSave;

  @override
  State<_QuickMetadataNameBody> createState() => _QuickMetadataNameBodyState();
}

class _QuickMetadataNameBodyState extends State<_QuickMetadataNameBody> {
  final _formKey = GlobalKey<FormState>();
  final _ctrl = TextEditingController();
  bool _submitting = false;
  String? _err;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_err != null) ...[
            Text(
              _err!,
              style: HishabTypography.bodyCompact.copyWith(
                color: context.hishabColors.error,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
          HishabTextField(
            label: widget.label,
            controller: _ctrl,
            validator: HishabValidators.requiredText(
              '${widget.label} is required',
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
                label: 'Save',
                isLoading: _submitting,
                onPressed: () async {
                  if (!(_formKey.currentState?.validate() ?? false)) {
                    return;
                  }
                  setState(() {
                    _submitting = true;
                    _err = null;
                  });
                  try {
                    await widget.onSave(_ctrl.text);
                    if (context.mounted) {
                      Navigator.of(context).pop(true);
                    }
                  } on Object catch (e) {
                    if (mounted) {
                      setState(() {
                        _submitting = false;
                        _err = e.toString();
                      });
                    }
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
