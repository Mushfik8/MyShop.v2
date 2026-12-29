import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/design_system/design_system.dart';
import '../../../core/domain/catalog_inventory_models.dart';
import '../../../core/domain/pos_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../../../core/hardware/barcode_scanner_service.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/responsive/hishab_breakpoints.dart';
import '../../../core/state/app_database_provider.dart';
import '../../../core/state/app_session_provider.dart';
import '../../../core/state/sync_providers.dart';
import '../../auth/presentation/supervisor_override_dialog.dart';
import '../../dashboard/presentation/dashboard_controller.dart';
import '../../inventory/presentation/widgets/camera_barcode_scanner_sheet.dart';
import 'widgets/cart_line_edit_dialog.dart';
import 'widgets/checkout_payment_dialog.dart';
import 'widgets/customer_due_sheet.dart';
import 'widgets/manual_item_dialog.dart';
import 'widgets/receipt_preview_dialog.dart';
import 'widgets/sale_return_void_dialog.dart';
import 'widgets/shift_dialogs.dart';
import 'widgets/touch_numpad_dialog.dart';

enum _PosTab { register, sales, held, customers, shifts }

class PosWorkspaceScreen extends ConsumerStatefulWidget {
  const PosWorkspaceScreen({super.key});

  @override
  ConsumerState<PosWorkspaceScreen> createState() => _PosWorkspaceScreenState();
}

class _PosWorkspaceScreenState extends ConsumerState<PosWorkspaceScreen> {
  final _searchCtrl = TextEditingController();
  final _customerSearchCtrl = TextEditingController();
  final _salesSearchCtrl = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _workspaceFocusNode = FocusNode();
  final _hidController = HidBarcodeWedgeController();
  StreamSubscription<ScannedBarcodeEvent>? _hidSub;

  _PosTab _activeTab = _PosTab.register;
  bool _loading = false;
  bool _checkoutBusy = false;
  String? _error;

  String? _loadedBusinessId;
  String? _loadedStoreId;

  bool get _isOnline => ref.read(syncRuntimeProvider).isOnline;

  // Data collections
  List<ProductAggregate> _products = const <ProductAggregate>[];
  List<CategoryEntity> _categories = const <CategoryEntity>[];
  List<CustomerEntity> _customers = const <CustomerEntity>[];
  List<HeldCartEntity> _heldCarts = const <HeldCartEntity>[];
  List<SaleRecord> _sales = const <SaleRecord>[];
  List<CashShiftEntity> _shifts = const <CashShiftEntity>[];
  CashShiftEntity? _openShift;

  // Filters
  String? _selectedCategoryId;
  SaleStatus? _salesStatusFilter;
  bool _customersDueOnly = false;

  // Active Cart State
  final List<CartLineDraft> _cartLines = <CartLineDraft>[];
  CustomerEntity? _selectedCustomer;
  DiscountKind _cartDiscountKind = DiscountKind.fixedPaisa;
  int _cartDiscountValue = 0;
  int _cartTaxRateBps = 0;
  bool _taxInclusive = false;
  String? _activeHeldCartId;
  String? _supervisorOverrideUserId;
  String? _supervisorOverrideReason;
  String _checkoutIdempotencyKey = const Uuid().v7();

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
    if (session != null &&
        (_loadedBusinessId != session.business.id ||
            _loadedStoreId != session.activeStore.id)) {
      _loadedBusinessId = session.business.id;
      _loadedStoreId = session.activeStore.id;
      _cartLines.clear();
      _selectedCustomer = null;
      _activeHeldCartId = null;
      Future<void>.microtask(_loadAll);
    }
  }

  @override
  void dispose() {
    _hidSub?.cancel();
    _hidController.dispose();
    _searchFocusNode.dispose();
    _workspaceFocusNode.dispose();
    _searchCtrl.dispose();
    _customerSearchCtrl.dispose();
    _salesSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null ||
        !session.hasPermission(HishabPermission.posSaleCreate)) {
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final catRepo = await ref.read(catalogInventoryRepositoryProvider.future);
      final posRepo = await ref.read(posRepositoryProvider.future);

      final products = await catRepo.listProducts(
        session: session,
        storeId: session.activeStore.id,
        activeOnly: true,
      );
      final categories = await catRepo.listCategories(session);
      final customers =
          session.hasPermission(HishabPermission.customerViewCreate)
          ? await posRepo.listCustomers(session: session)
          : const <CustomerEntity>[];
      final heldCarts =
          session.hasPermission(HishabPermission.posSaleHoldResume)
          ? await posRepo.listHeldCarts(session: session)
          : const <HeldCartEntity>[];
      final sales = await posRepo.listSales(
        session: session,
        storeId: session.activeStore.id,
        limit: 100,
      );
      final openShift = await posRepo.getActiveOpenShift(session);
      final shifts = await posRepo.listCashShifts(session: session, limit: 30);

      if (mounted) {
        setState(() {
          _products = products;
          _categories = categories;
          _customers = customers;
          _heldCarts = heldCarts;
          _sales = sales;
          _openShift = openShift;
          _shifts = shifts;
          _loading = false;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  PosPricingBreakdown get _pricing => PosPricingCalculator.compute(
    lines: _cartLines,
    cartDiscountKind: _cartDiscountKind,
    cartDiscountValue: _cartDiscountValue,
    cartTaxRateBps: _cartTaxRateBps,
    taxInclusive: _taxInclusive,
  );

  void _handleHidKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    // Allow HID rapid scanner capture when user is not actively typing in a field
    final focusedWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (focusedWidget is EditableText) {
      return;
    }
    _hidController.feedKeyEvent(event);
  }

  Future<void> _onSearchSubmitted(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;

    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) return;

    // 1. Exact barcode lookup first
    final catRepo = await ref.read(catalogInventoryRepositoryProvider.future);
    final bcMatch = await catRepo.lookupByBarcode(
      session: session,
      barcode: q,
      storeId: session.activeStore.id,
    );
    if (bcMatch != null) {
      _addVariantToCart(
        product: bcMatch.product,
        variant: bcMatch.variant,
        batches: bcMatch.batches,
      );
      _searchCtrl.clear();
      if (mounted) setState(() {});
      return;
    }

    // 2. Exact SKU or single filtered product auto-add for lightning Windows checkout
    final qLower = q.toLowerCase();
    final exactSkuMatch = _products.where(
      (p) =>
          p.primarySku.toLowerCase() == qLower ||
          p.variants.any((v) => v.sku.toLowerCase() == qLower),
    );
    if (exactSkuMatch.length == 1) {
      final p = exactSkuMatch.first;
      final v = p.variants.firstWhere(
        (vr) => vr.sku.toLowerCase() == qLower,
        orElse: () => p.primaryVariant,
      );
      _addProductToCart(p, preferredVariant: v);
      _searchCtrl.clear();
      if (mounted) setState(() {});
      return;
    }

    final filtered = _filteredProducts();
    if (filtered.length == 1) {
      _addProductToCart(filtered.first);
      _searchCtrl.clear();
      if (mounted) setState(() {});
    }
  }

  Future<void> _openScannerModal() async {
    final event = await showBarcodeScanOrManualModal(
      context: context,
      title: 'Scan Product Barcode',
      hidConfig: _hidController.config,
    );
    if (event != null && mounted) {
      await _handleScannedBarcode(event);
    }
  }

  Future<void> _handleScannedBarcode(ScannedBarcodeEvent event) async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) return;

    final catRepo = await ref.read(catalogInventoryRepositoryProvider.future);
    final result = await catRepo.lookupByBarcode(
      session: session,
      barcode: event.barcode,
      storeId: session.activeStore.id,
    );

    if (!mounted) return;
    if (result != null) {
      _addVariantToCart(
        product: result.product,
        variant: result.variant,
        batches: result.batches,
      );
      showHishabSnackBar(
        context,
        message:
            'Added ${result.product.name} (${result.matchedBarcode.barcodeValue})',
      );
      return;
    }

    // Barcode not found in local catalog -> explicit options without guessing
    final canQuickLink = session.hasPermission(
      HishabPermission.catalogQuickBarcodeLink,
    );
    final action = await showHishabAdaptiveSheetOrDialog<String>(
      context: context,
      title: 'Barcode Not Found',
      subtitle:
          'Code "${event.barcode}" (${event.symbology.displayName}) is not linked in ${session.business.name}.',
      bodyBuilder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'HishabFlow resolves barcodes strictly from your local business catalog.',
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
              HishabSecondaryButton(
                label: 'Add as Manual Item',
                icon: LucideIcons.penLine,
                onPressed: () => Navigator.of(ctx).pop('manual'),
              ),
              if (canQuickLink && _products.isNotEmpty)
                HishabPrimaryButton(
                  label: 'Link to Existing Product',
                  icon: LucideIcons.link,
                  onPressed: () => Navigator.of(ctx).pop('link'),
                ),
            ],
          ),
        ],
      ),
    );

    if (!mounted) return;
    if (action == 'manual') {
      await _addManualItem();
    } else if (action == 'link') {
      await _quickLinkBarcode(session, event);
    }
  }

  Future<void> _quickLinkBarcode(
    AuthenticatedStaffSession session,
    ScannedBarcodeEvent event,
  ) async {
    final target = await showHishabAdaptiveSheetOrDialog<ProductAggregate>(
      context: context,
      title: 'Link Barcode "${event.barcode}"',
      bodyBuilder: (ctx) => ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 340),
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
    if (target == null || !mounted) return;
    try {
      final catRepo = await resolveWidgetProviderFuture(
        ref,
        catalogInventoryRepositoryProvider,
      );
      await catRepo.addBarcodeAlias(
        session: session,
        variantId: target.primaryVariant.id,
        barcodeValue: event.barcode,
        symbology: event.symbology,
      );
      await _loadAll();
      if (mounted) {
        _addProductToCart(target);
        showHishabSnackBar(
          context,
          message:
              'Linked "${event.barcode}" to ${target.name} and added to cart.',
        );
      }
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(context, message: '$e', isError: true);
      }
    }
  }

  void _addProductToCart(
    ProductAggregate product, {
    ProductVariantEntity? preferredVariant,
  }) {
    final activeVariants = product.variants.where((v) => v.isActive).toList();
    if (activeVariants.isEmpty) {
      showHishabSnackBar(
        context,
        message: '${product.name} has no active variants.',
        isError: true,
      );
      return;
    }

    if (preferredVariant != null || activeVariants.length == 1) {
      final variant = preferredVariant ?? activeVariants.first;
      final session = ref.read(appSessionProvider).activeSession;
      final storeSummary = session == null
          ? null
          : product.storeStocks
                .where((s) => s.storeId == session.activeStore.id)
                .firstOrNull;
      final batches =
          storeSummary?.batches
              .where((b) => b.variantId == variant.id)
              .toList() ??
          const <ProductBatchBalanceEntity>[];
      _addVariantToCart(product: product, variant: variant, batches: batches);
      return;
    }

    // Multiple active variants -> quick picker
    showHishabAdaptiveSheetOrDialog<ProductVariantEntity>(
      context: context,
      title: 'Select Variant · ${product.name}',
      bodyBuilder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final v in activeVariants)
            ListTile(
              title: Text(v.variantName, style: HishabTypography.bodyStrong),
              subtitle: Text('SKU: ${v.sku}'),
              trailing: Text(
                '${RegionalCurrency.fromCode(ref.read(appSessionProvider).activeSession!.business.currencyCode).symbol}${(v.sellingPricePaisa / 100.0).toStringAsFixed(2)}',
                style: HishabTypography.numericCell,
              ),
              onTap: () => Navigator.of(ctx).pop(v),
            ),
        ],
      ),
    ).then((chosen) {
      if (chosen != null && mounted) {
        _addVariantToCart(
          product: product,
          variant: chosen,
          batches: const <ProductBatchBalanceEntity>[],
        );
      }
    });
  }

  void _addVariantToCart({
    required ProductAggregate product,
    required ProductVariantEntity variant,
    required List<ProductBatchBalanceEntity> batches,
  }) {
    final unitSym = product.baseUnit?.symbol ?? 'pcs';
    final unitId = product.baseUnit?.id;

    // Pick FEFO nearest expiry batch if pharmacy batch-tracked
    String? chosenBatchId;
    String? chosenBatchNumber;
    if (product.trackBatchExpiry && batches.isNotEmpty) {
      final nonEmpty = batches.where((b) => b.onHandQtyScaled > 0).toList()
        ..sort((a, b) {
          final ea = a.expiryDateMs ?? 9223372036854775807;
          final eb = b.expiryDateMs ?? 9223372036854775807;
          return ea.compareTo(eb);
        });
      if (nonEmpty.isNotEmpty) {
        chosenBatchId = nonEmpty.first.batchId;
        chosenBatchNumber = nonEmpty.first.batchNumber;
      }
    }

    final existingIdx = _cartLines.indexWhere(
      (l) =>
          !l.isManualItem &&
          l.variantId == variant.id &&
          l.unitId == unitId &&
          l.batchId == chosenBatchId,
    );

    setState(() {
      if (existingIdx >= 0) {
        final existing = _cartLines[existingIdx];
        _cartLines[existingIdx] = existing.copyWith(
          qtyScaled: existing.qtyScaled + ScaledQty.scale,
        );
      } else {
        _cartLines.add(
          CartLineDraft(
            lineKey:
                '${variant.id}_${unitId ?? 'base'}_${chosenBatchId ?? 'nobatch'}',
            productId: product.id,
            variantId: variant.id,
            batchId: chosenBatchId,
            batchNumber: chosenBatchNumber,
            unitId: unitId,
            unitSymbol: unitSym,
            unitMultiplierScaled: ScaledQty.scale,
            productName: product.name,
            variantName: variant.variantName,
            sku: variant.sku,
            qtyScaled: ScaledQty.scale,
            unitPricePaisa: variant.sellingPricePaisa,
            originalUnitPricePaisa: variant.sellingPricePaisa,
            trackInventory: product.trackInventory,
            isManualItem: false,
          ),
        );
      }
    });
  }

  Future<void> _addManualItem() async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) return;
    final curr = RegionalCurrency.fromCode(session.business.currencyCode);
    final line = await showManualItemDialog(context: context, currency: curr);
    if (line != null && mounted) {
      setState(() => _cartLines.add(line));
    }
  }

  Future<void> _editCartLine(int index) async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null || index < 0 || index >= _cartLines.length) return;
    final line = _cartLines[index];
    final product = line.productId == null
        ? null
        : _products.where((p) => p.id == line.productId).firstOrNull;
    final res = await showCartLineEditDialog(
      context: context,
      ref: ref,
      session: session,
      line: line,
      product: product,
    );
    if (res != null && mounted) {
      setState(() {
        _cartLines[index] = res.updatedLine;
        if (res.supervisorOverrideUserId != null) {
          _supervisorOverrideUserId = res.supervisorOverrideUserId;
          _supervisorOverrideReason = res.supervisorOverrideReason;
        }
      });
    }
  }

  Future<void> _editCartDiscountAndVat() async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) return;
    final curr = RegionalCurrency.fromCode(session.business.currencyCode);
    final res = await showCartDiscountVatDialog(
      context: context,
      currency: curr,
      initialKind: _cartDiscountKind,
      initialValue: _cartDiscountValue,
      initialTaxRateBps: _cartTaxRateBps,
      initialTaxInclusive: _taxInclusive,
      roleMaxDiscountBps: session.role.maxDiscountBps,
    );
    if (res != null && mounted) {
      setState(() {
        _cartDiscountKind = res.discountKind;
        _cartDiscountValue = res.discountValue;
        _cartTaxRateBps = res.taxRateBps;
        _taxInclusive = res.taxInclusive;
      });
    }
  }

  Future<void> _selectCustomerForCart() async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null ||
        !session.hasPermission(HishabPermission.customerViewCreate)) {
      return;
    }
    final curr = RegionalCurrency.fromCode(session.business.currencyCode);
    final chosen = await showHishabAdaptiveSheetOrDialog<CustomerEntity?>(
      context: context,
      title: 'Select Customer',
      desktopMaxWidth: 480,
      bodyBuilder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            dense: true,
            leading: const Icon(LucideIcons.userCheck),
            title: const Text('Walk-in Customer'),
            onTap: () => Navigator.of(ctx).pop(
              const CustomerEntity(
                id: '__walk_in__',
                businessId: '',
                name: 'Walk-in',
                creditLimitPaisa: 0,
                currentBalancePaisa: 0,
                createdAtMs: 0,
                updatedAtMs: 0,
              ),
            ),
          ),
          const Divider(height: 1),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _customers.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, idx) {
                final c = _customers[idx];
                return ListTile(
                  dense: true,
                  title: Text(c.name, style: HishabTypography.bodyStrong),
                  subtitle: Text(
                    '${c.phone ?? 'No phone'}${c.currentBalancePaisa > 0 ? ' · Due: ${curr.symbol}${(c.currentBalancePaisa / 100.0).toStringAsFixed(2)}' : ''}',
                  ),
                  onTap: () => Navigator.of(ctx).pop(c),
                );
              },
            ),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabSecondaryButton(
            label: 'Create New Customer',
            icon: LucideIcons.userPlus,
            onPressed: () async {
              final created = await showCustomerEditorDialog(
                context: context,
                ref: ref,
                session: session,
              );
              if (created != null && ctx.mounted) {
                Navigator.of(ctx).pop(created);
              }
            },
          ),
        ],
      ),
    );
    if (!mounted || chosen == null) return;
    setState(() {
      if (chosen.id == '__walk_in__') {
        _selectedCustomer = null;
      } else {
        if (!_customers.any((c) => c.id == chosen.id)) {
          _customers = <CustomerEntity>[..._customers, chosen];
        }
        _selectedCustomer = chosen;
      }
    });
  }

  Future<void> _holdCurrentCart() async {
    if (_cartLines.isEmpty) return;
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null ||
        !session.hasPermission(HishabPermission.posSaleHoldResume)) {
      return;
    }

    final initialLabel = _selectedCustomer != null
        ? '${_selectedCustomer!.name} Cart'
        : 'Counter Cart #${_heldCarts.length + 1}';
    final label = await showHishabAdaptiveSheetOrDialog<String>(
      context: context,
      title: 'Hold / Park Cart',
      subtitle: 'Temporarily saves items cleanly without deducting stock.',
      desktopMaxWidth: 400,
      bodyBuilder: (ctx) =>
          _HoldCartLabelDialogBody(modalCtx: ctx, initialLabel: initialLabel),
    );
    if (label == null || !mounted) return;

    try {
      final repo = await resolveWidgetProviderFuture(
        ref,
        posRepositoryProvider,
      );
      await repo.holdCart(
        session: session,
        label: label,
        payload: HeldCartPayload(
          lines: List<CartLineDraft>.from(_cartLines),
          customerId: _selectedCustomer?.id,
          customerName: _selectedCustomer?.name,
          cartDiscountKind: _cartDiscountKind,
          cartDiscountValue: _cartDiscountValue,
          taxInclusive: _taxInclusive,
        ),
      );
      _resetCartState();
      await _loadAll();
      if (mounted) {
        showHishabSnackBar(context, message: 'Cart parked cleanly.');
      }
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(context, message: '$e', isError: true);
      }
    }
  }

  void _resumeHeldCart(HeldCartEntity held) {
    setState(() {
      _cartLines
        ..clear()
        ..addAll(held.payload.lines);
      _selectedCustomer = held.payload.customerId == null
          ? null
          : _customers
                .where((c) => c.id == held.payload.customerId)
                .firstOrNull;
      _cartDiscountKind = held.payload.cartDiscountKind;
      _cartDiscountValue = held.payload.cartDiscountValue;
      _taxInclusive = held.payload.taxInclusive;
      _activeHeldCartId = held.id;
      _checkoutIdempotencyKey = const Uuid().v7();
      _activeTab = _PosTab.register;
    });
  }

  void _resetCartState() {
    setState(() {
      _cartLines.clear();
      _selectedCustomer = null;
      _cartDiscountKind = DiscountKind.fixedPaisa;
      _cartDiscountValue = 0;
      _cartTaxRateBps = 0;
      _taxInclusive = false;
      _activeHeldCartId = null;
      _supervisorOverrideUserId = null;
      _supervisorOverrideReason = null;
      _checkoutIdempotencyKey = const Uuid().v7();
    });
  }

  /// Minimal-step 1-tap / F8 Exact Cash Checkout.
  Future<void> _completeQuickCashSale() async {
    if (_cartLines.isEmpty || _checkoutBusy) return;
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) return;

    final pricing = _pricing;
    setState(() => _checkoutBusy = true);
    try {
      final res = await _executeSaleCommit(
        session: session,
        payments: <SalePaymentInput>[
          if (pricing.grandTotalPaisa > 0)
            SalePaymentInput(
              method: PosPaymentMethod.cash,
              amountPaisa: pricing.grandTotalPaisa,
            ),
        ],
        allowPartialDue: false,
        customer: _selectedCustomer,
        notes: null,
        supervisorOverrideUserId: _supervisorOverrideUserId,
        supervisorOverrideReason: _supervisorOverrideReason,
      );
      if (mounted) setState(() => _checkoutBusy = false);
      await _onSaleSuccess(session, res);
    } on DiscountCapExceededException catch (e) {
      await _handleCheckoutExceptionWithOverrideOrPark(
        session: session,
        message: e.message,
        requiredPerm: HishabPermission.posDiscountApply,
        canPark: false,
        retryAction: _completeQuickCashSale,
      );
    } on PosStockPolicyException catch (e) {
      await _handleCheckoutExceptionWithOverrideOrPark(
        session: session,
        message: e.message,
        canPark: e.canParkCart,
      );
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(context, message: e.toString(), isError: true);
      }
    } finally {
      if (mounted) setState(() => _checkoutBusy = false);
    }
  }

  Future<void> _handleCheckoutExceptionWithOverrideOrPark({
    required AuthenticatedStaffSession session,
    required String message,
    String? requiredPerm,
    required bool canPark,
    Future<void> Function()? retryAction,
  }) async {
    if (!mounted) return;
    if (requiredPerm != null) {
      final approved = await showSupervisorOverrideDialog(
        context: context,
        ref: ref,
        currentSession: session,
        requiredPermission: requiredPerm,
        actionTitle: 'Authorize POS Discount / Override',
      );
      if (approved != null && mounted) {
        _supervisorOverrideUserId = approved.id;
        _supervisorOverrideReason = 'Cashier checkout override approved';
        if (retryAction != null) {
          setState(() => _checkoutBusy = false);
          await retryAction();
        }
      }
      return;
    }

    if (canPark) {
      final park = await showHishabConfirmDialog(
        context: context,
        title: 'Strict Stock Offline Policy',
        message: '$message\n\nWould you like to Hold / Park this cart instead?',
        confirmLabel: 'Park Cart',
        cancelLabel: 'Keep Editing',
      );
      if (park && mounted) {
        await _holdCurrentCart();
      }
      return;
    }

    showHishabSnackBar(context, message: message, isError: true);
  }

  Future<void> _openSplitPaymentCheckout() async {
    if (_cartLines.isEmpty || _checkoutBusy) return;
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) return;

    final outcome = await showCheckoutPaymentDialog(
      context: context,
      ref: ref,
      session: session,
      lines: _cartLines,
      pricing: _pricing,
      selectedCustomer: _selectedCustomer,
      customers: _customers,
      idempotencyKey: _checkoutIdempotencyKey,
      onSubmit:
          ({
            required payments,
            required allowPartialDue,
            required customer,
            required notes,
            required supervisorOverrideUserId,
            required supervisorOverrideReason,
          }) {
            return _executeSaleCommit(
              session: session,
              payments: payments,
              allowPartialDue: allowPartialDue,
              customer: customer,
              notes: notes,
              supervisorOverrideUserId:
                  supervisorOverrideUserId ?? _supervisorOverrideUserId,
              supervisorOverrideReason:
                  supervisorOverrideReason ?? _supervisorOverrideReason,
            );
          },
    );

    if (outcome == null || !mounted) return;
    if (outcome.parkedRequested) {
      await _holdCurrentCart();
      return;
    }
    if (outcome.saleResult != null) {
      await _onSaleSuccess(session, outcome.saleResult!);
    }
  }

  Future<SaleCheckoutResult> _executeSaleCommit({
    required AuthenticatedStaffSession session,
    required List<SalePaymentInput> payments,
    required bool allowPartialDue,
    required CustomerEntity? customer,
    required String? notes,
    required String? supervisorOverrideUserId,
    required String? supervisorOverrideReason,
  }) async {
    final posRepo = await resolveWidgetProviderFuture(
      ref,
      posRepositoryProvider,
    );
    return posRepo.commitSale(
      session: session,
      input: SaleCheckoutInput(
        idempotencyKey: _checkoutIdempotencyKey,
        lines: List<CartLineDraft>.from(_cartLines),
        payments: payments,
        customerId: customer?.id,
        cartDiscountKind: _cartDiscountKind,
        cartDiscountValue: _cartDiscountValue,
        cartTaxRateBps: _cartTaxRateBps,
        taxInclusive: _taxInclusive,
        allowPartialDue: allowPartialDue,
        isOnline: _isOnline,
        notes: notes,
        heldCartIdToDelete: _activeHeldCartId,
        supervisorOverrideUserId: supervisorOverrideUserId,
        supervisorOverrideReason: supervisorOverrideReason,
      ),
    );
  }

  Future<void> _onSaleSuccess(
    AuthenticatedStaffSession session,
    SaleCheckoutResult result,
  ) async {
    _resetCartState();
    ref.read(syncRuntimeProvider.notifier).notifyLocalOutboxChanged();
    if (_isOnline && ref.read(syncTransportProvider) != null) {
      await ref.read(syncRuntimeProvider.notifier).syncNow();
    }
    await _loadAll();
    if (!mounted) return;
    final refreshedSale =
        _sales.where((s) => s.id == result.sale.id).firstOrNull ?? result.sale;
    await showReceiptPreviewDialog(
      context: context,
      ref: ref,
      business: session.business,
      store: session.activeStore,
      sale: refreshedSale,
    );
  }

  List<ProductAggregate> _filteredProducts() {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _products.where((p) {
      if (_selectedCategoryId != null &&
          p.category?.id != _selectedCategoryId) {
        return false;
      }
      if (q.isEmpty) return true;
      return p.name.toLowerCase().contains(q) ||
          p.primarySku.toLowerCase().contains(q) ||
          (p.brand?.name.toLowerCase().contains(q) ?? false) ||
          (p.genericName?.toLowerCase().contains(q) ?? false) ||
          p.barcodes.any((b) => b.barcodeValue.toLowerCase().contains(q)) ||
          p.variants.any((v) => v.sku.toLowerCase().contains(q));
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(appSessionProvider).activeSession;
    final colors = context.hishabColors;

    if (session == null) {
      return const HishabLoadingState(message: 'Loading POS session...');
    }
    if (_loadedBusinessId != session.business.id ||
        _loadedStoreId != session.activeStore.id) {
      _loadedBusinessId = session.business.id;
      _loadedStoreId = session.activeStore.id;
      _cartLines.clear();
      _selectedCustomer = null;
      _activeHeldCartId = null;
      Future<void>.microtask(_loadAll);
    }
    if (!session.hasPermission(HishabPermission.posSaleCreate)) {
      return Padding(
        padding: const EdgeInsets.all(HishabSpacing.lg),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: HishabErrorState(
              title: l10n.accessDeniedTitle,
              message: l10n.accessDeniedBody(
                session.role.name,
                HishabPermission.posSaleCreate,
              ),
            ),
          ),
        ),
      );
    }

    final pad = HishabBreakpoints.pagePadding(
      HishabBreakpoints.tierOf(context),
    );
    final curr = RegionalCurrency.fromCode(session.business.currencyCode);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f1): () =>
            _searchFocusNode.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f2): _addManualItem,
        const SingleActivator(LogicalKeyboardKey.f3): _selectCustomerForCart,
        const SingleActivator(LogicalKeyboardKey.f4): _editCartDiscountAndVat,
        const SingleActivator(LogicalKeyboardKey.f5): _holdCurrentCart,
        const SingleActivator(LogicalKeyboardKey.f6): () =>
            setState(() => _activeTab = _PosTab.held),
        const SingleActivator(LogicalKeyboardKey.f8): _completeQuickCashSale,
        const SingleActivator(LogicalKeyboardKey.f9): _openSplitPaymentCheckout,
        const SingleActivator(LogicalKeyboardKey.f12): _openScannerModal,
      },
      child: KeyboardListener(
        focusNode: _workspaceFocusNode,
        autofocus: true,
        onKeyEvent: _handleHidKeyEvent,
        child: Padding(
          padding: EdgeInsets.fromLTRB(pad, pad, pad, pad * 0.75),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTopHeader(session, curr, colors),
              const SizedBox(height: HishabSpacing.xs),
              _buildTabStrip(colors),
              const SizedBox(height: HishabSpacing.xs),
              if (_error != null) ...[
                HishabErrorState(
                  title: 'POS Refresh Error',
                  message: _error!,
                  retryLabel: 'Retry',
                  onRetry: _loadAll,
                ),
                const SizedBox(height: HishabSpacing.xs),
              ],
              Expanded(
                child: _loading && _products.isEmpty
                    ? const HishabLoadingState(
                        message: 'Loading POS catalog, customers & shift...',
                      )
                    : switch (_activeTab) {
                        _PosTab.register => _buildRegisterTab(
                          session,
                          curr,
                          colors,
                        ),
                        _PosTab.sales => _buildSalesHistoryTab(
                          session,
                          curr,
                          colors,
                        ),
                        _PosTab.held => _buildHeldCartsTab(session, curr),
                        _PosTab.customers => _buildCustomersTab(
                          session,
                          curr,
                          colors,
                        ),
                        _PosTab.shifts => _buildCashShiftTab(
                          session,
                          curr,
                          colors,
                        ),
                      },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopHeader(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
    HishabColorTokens colors,
  ) {
    final syncRuntime = ref.watch(syncRuntimeProvider);
    final syncOverview = ref.watch(syncOverviewProvider).value;
    final pendingCount = ref.watch(pendingOutboxCountProvider).value ?? 0;
    final isOnline = syncRuntime.isOnline;
    final policyStatus = PosStockPolicyEvaluator.evaluate(
      session,
      isOnline: isOnline,
    );
    final isCloud =
        session.business.deploymentMode == DeploymentMode.cloudSynced;
    final isPhone = HishabBreakpoints.isPhone(context);

    return Wrap(
      spacing: HishabSpacing.xs,
      runSpacing: HishabSpacing.xxs,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          spacing: HishabSpacing.xs,
          runSpacing: HishabSpacing.xxs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!isPhone)
              Text('Point of Sale', style: HishabTypography.pageTitle),
            HishabStatusBadge(
              label: policyStatus.modeLabel,
              tone: policyStatus.canCheckoutTrackedItems
                  ? (policyStatus.offlineStockMode ==
                                OfflineStockMode.allocated &&
                            !isOnline
                        ? HishabStatusTone.warning
                        : HishabStatusTone.success)
                  : HishabStatusTone.error,
              icon: policyStatus.canCheckoutTrackedItems
                  ? LucideIcons.shieldCheck
                  : LucideIcons.wifiOff,
            ),
            if (isCloud) ...[
              HishabStatusBadge(
                label: syncRuntime.isSyncing
                    ? 'Syncing...'
                    : 'Queue: $pendingCount',
                tone: (syncOverview?.unresolvedConflictCount ?? 0) > 0
                    ? HishabStatusTone.error
                    : (pendingCount > 0
                          ? HishabStatusTone.warning
                          : HishabStatusTone.success),
                icon: LucideIcons.cloudUpload,
              ),
              if (syncOverview?.isClockSkewed == true)
                const HishabStatusBadge(
                  label: 'Clock Skew',
                  tone: HishabStatusTone.warning,
                  icon: LucideIcons.clockAlert,
                ),
            ],
            if (_openShift != null)
              HishabStatusBadge(
                label:
                    'Shift Open · ${curr.symbol}${(_openShift!.expectedCashPaisa / 100.0).toStringAsFixed(0)}',
                tone: HishabStatusTone.primary,
                icon: LucideIcons.wallet,
              ),
          ],
        ),
        Wrap(
          spacing: HishabSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (isCloud) ...[
              FilterChip(
                avatar: Icon(
                  isOnline ? LucideIcons.wifi : LucideIcons.wifiOff,
                  size: 14,
                ),
                label: Text(isOnline ? 'Online' : 'Offline Mode'),
                selected: isOnline,
                onSelected: (v) async {
                  ref.read(syncRuntimeProvider.notifier).setOnline(v);
                  if (v && ref.read(syncTransportProvider) != null) {
                    await ref.read(syncRuntimeProvider.notifier).syncNow();
                  }
                  await _loadAll();
                },
              ),
              if (isOnline && ref.read(syncTransportProvider) != null)
                HishabIconButton(
                  icon: LucideIcons.cloudUpload,
                  tooltip: 'Sync Pending Queue Now',
                  onPressed: syncRuntime.isSyncing
                      ? null
                      : () async {
                          await ref
                              .read(syncRuntimeProvider.notifier)
                              .syncNow();
                          await _loadAll();
                        },
                ),
            ],
            HishabIconButton(
              icon: LucideIcons.refreshCw,
              tooltip: 'Refresh POS data',
              onPressed: _loadAll,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTabStrip(HishabColorTokens colors) {
    final isPhone = HishabBreakpoints.isPhone(context);
    final tabs = <(_PosTab, String, IconData)>[
      (_PosTab.register, 'Register', LucideIcons.shoppingCart),
      (_PosTab.sales, 'Sales (${_sales.length})', LucideIcons.receiptText),
      (_PosTab.held, 'Held (${_heldCarts.length})', LucideIcons.pause),
      (_PosTab.customers, 'Customers & Due', LucideIcons.users),
      (_PosTab.shifts, 'Cash Shift', LucideIcons.vault),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (tab, label, icon) in tabs)
            Padding(
              padding: const EdgeInsets.only(right: HishabSpacing.xs),
              child: ChoiceChip(
                visualDensity: isPhone
                    ? VisualDensity.compact
                    : VisualDensity.standard,
                avatar: Icon(icon, size: 15),
                label: Text(label),
                selected: _activeTab == tab,
                selectedColor: colors.primaryTint,
                onSelected: (_) => setState(() => _activeTab = tab),
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 0: Register (Desktop Split Keyboard POS + Mobile/Tablet Touch POS)
  // ---------------------------------------------------------------------------

  Widget _buildRegisterTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
    HishabColorTokens colors,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final useDesktopSplit =
            constraints.maxWidth >= 760 && constraints.maxHeight >= 360;
        if (useDesktopSplit) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 6,
                child: _buildCatalogPane(
                  session,
                  curr,
                  colors,
                  isTouchMode: false,
                ),
              ),
              const SizedBox(width: HishabSpacing.md),
              Expanded(
                flex: 5,
                child: _buildDesktopCartPane(session, curr, colors),
              ),
            ],
          );
        }

        // Touch-optimized Mobile & Tablet Layout + Thumb-Zone Sticky Cart Bar
        return Column(
          children: [
            Expanded(
              child: _buildCatalogPane(
                session,
                curr,
                colors,
                isTouchMode: true,
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
            _buildTouchBottomCartBar(session, curr, colors),
          ],
        );
      },
    );
  }

  Widget _buildCatalogPane(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
    HishabColorTokens colors, {
    required bool isTouchMode,
  }) {
    final filtered = _filteredProducts();
    final cartQtyByVariant = <String, int>{};
    for (final line in _cartLines) {
      if (line.variantId != null) {
        cartQtyByVariant[line.variantId!] =
            (cartQtyByVariant[line.variantId!] ?? 0) + line.qtyScaled;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Scan & Search Bar (wraps Scan/Manual cleanly below on narrow phones)
        LayoutBuilder(
          builder: (ctx, barConstraints) {
            final searchBox = TextField(
              controller: _searchCtrl,
              focusNode: _searchFocusNode,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              onSubmitted: _onSearchSubmitted,
              style: HishabTypography.bodyCompact,
              decoration: InputDecoration(
                hintText: isTouchMode
                    ? 'Search product, SKU or barcode...'
                    : 'Scan barcode or search name / SKU (F1) · Enter to add',
                prefixIcon: Icon(
                  LucideIcons.scanBarcode,
                  size: 18,
                  color: colors.textMuted,
                ),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(LucideIcons.x, size: 16),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {});
                        },
                      )
                    : null,
              ),
            );

            final scanBtn = HishabSecondaryButton(
              label: isTouchMode ? 'Scan' : 'Scan (F12)',
              icon: LucideIcons.camera,
              compact: !isTouchMode,
              onPressed: _openScannerModal,
            );
            final manualBtn = HishabSecondaryButton(
              label: isTouchMode ? 'Manual' : 'Manual (F2)',
              icon: LucideIcons.plus,
              compact: !isTouchMode,
              onPressed: _addManualItem,
            );

            if (barConstraints.maxWidth < 460) {
              return Row(
                children: [
                  Expanded(child: searchBox),
                  const SizedBox(width: HishabSpacing.xs),
                  HishabIconButton(
                    icon: LucideIcons.camera,
                    tooltip: 'Scan Barcode',
                    onPressed: _openScannerModal,
                  ),
                  const SizedBox(width: HishabSpacing.xxs),
                  HishabIconButton(
                    icon: LucideIcons.plus,
                    tooltip: 'Add Manual Item',
                    onPressed: _addManualItem,
                  ),
                ],
              );
            }

            return Row(
              children: [
                Expanded(child: searchBox),
                const SizedBox(width: HishabSpacing.xs),
                scanBtn,
                const SizedBox(width: HishabSpacing.xs),
                manualBtn,
              ],
            );
          },
        ),
        const SizedBox(height: HishabSpacing.xs),

        // Category Browsing Chips
        SizedBox(
          height: isTouchMode ? 42 : 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: HishabSpacing.xs),
                child: ChoiceChip(
                  label: const Text('All Categories'),
                  selected: _selectedCategoryId == null,
                  onSelected: (_) => setState(() => _selectedCategoryId = null),
                ),
              ),
              for (final cat in _categories)
                Padding(
                  padding: const EdgeInsets.only(right: HishabSpacing.xs),
                  child: ChoiceChip(
                    label: Text(cat.name),
                    selected: _selectedCategoryId == cat.id,
                    onSelected: (_) =>
                        setState(() => _selectedCategoryId = cat.id),
                  ),
                ),
            ],
          ),
        ),

        if (!isTouchMode) ...[
          const SizedBox(height: HishabSpacing.xxs),
          const Wrap(
            spacing: HishabSpacing.xs,
            runSpacing: 4,
            children: [
              _KeyLegendChip(keyLabel: 'F1', action: 'Search'),
              _KeyLegendChip(keyLabel: 'F2', action: 'Manual'),
              _KeyLegendChip(keyLabel: 'F3', action: 'Customer'),
              _KeyLegendChip(keyLabel: 'F4', action: 'Disc/VAT'),
              _KeyLegendChip(keyLabel: 'F5', action: 'Hold'),
              _KeyLegendChip(keyLabel: 'F8', action: 'Cash Exact'),
              _KeyLegendChip(keyLabel: 'F9', action: 'Pay/Split'),
              _KeyLegendChip(keyLabel: 'F12', action: 'Scanner'),
            ],
          ),
        ],

        const SizedBox(height: HishabSpacing.xs),
        Expanded(
          child: filtered.isEmpty
              ? HishabEmptyState(
                  icon: LucideIcons.packageSearch,
                  title: 'No matching products',
                  message: 'Try another search term, switch category, or add a Manual Item.',
                  actionLabel: 'Add Manual Item',
                  onAction: _addManualItem,
                )
              : GridView.builder(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: isTouchMode ? 210 : 230,
                    mainAxisExtent: isTouchMode ? 110 : 114,
                    mainAxisSpacing: HishabSpacing.xs,
                    crossAxisSpacing: HishabSpacing.xs,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (context, idx) {
                    final p = filtered[idx];
                    final stockScaled = p.totalOnHandForStore(
                      session.activeStore.id,
                    );
                    final sym = p.baseUnit?.symbol ?? 'pcs';
                    final low = p.isLowStockForStore(session.activeStore.id);
                    final inCartScaled = p.variants.fold<int>(
                      0,
                      (sum, v) => sum + (cartQtyByVariant[v.id] ?? 0),
                    );

                    return Material(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(HishabRadius.md),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(HishabRadius.md),
                        onTap: () => _addProductToCart(p),
                        child: Container(
                          padding: const EdgeInsets.all(HishabSpacing.sm),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(
                              HishabRadius.md,
                            ),
                            border: Border.all(
                              color: inCartScaled > 0
                                  ? colors.primary
                                  : colors.borderSubtle,
                              width: inCartScaled > 0 ? 1.5 : 1,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Text(
                                      p.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: HishabTypography.bodyStrong
                                          .copyWith(fontSize: 13),
                                    ),
                                  ),
                                  if (inCartScaled > 0)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colors.primary,
                                        borderRadius: BorderRadius.circular(
                                          HishabRadius.pill,
                                        ),
                                      ),
                                      child: Text(
                                        UnitConversionCalculator.formatScaledQty(
                                          inCartScaled,
                                        ),
                                        style: HishabTypography.captionMeta
                                            .copyWith(
                                              color: HishabPalette.white,
                                              fontSize: 11,
                                            ),
                                      ),
                                    ),
                                ],
                              ),
                              Text(
                                '${p.primarySku}${p.category != null ? ' · ${p.category!.name}' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: HishabTypography.captionMeta,
                              ),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${curr.symbol}${(p.primaryVariant.sellingPricePaisa / 100.0).toStringAsFixed(2)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: HishabTypography.numericCell
                                          .copyWith(
                                            color: colors.primary,
                                            fontSize: 14,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: !p.trackInventory
                                        ? const HishabStatusBadge(
                                            label: 'Service',
                                            tone: HishabStatusTone.neutral,
                                          )
                                        : HishabStatusBadge(
                                            label:
                                                '${UnitConversionCalculator.formatScaledQty(stockScaled)} $sym',
                                            tone: stockScaled <= 0
                                                ? HishabStatusTone.error
                                                : (low
                                                      ? HishabStatusTone.warning
                                                      : HishabStatusTone
                                                            .success),
                                          ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildDesktopCartPane(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
    HishabColorTokens colors,
  ) {
    final pricing = _pricing;
    final policyStatus = PosStockPolicyEvaluator.evaluate(
      session,
      isOnline: _isOnline,
    );
    final hasTracked = _cartLines.any(
      (l) => !l.isManualItem && l.trackInventory,
    );

    return HishabCard(
      padding: const EdgeInsets.all(HishabSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Customer Selection Bar
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: HishabSpacing.sm,
              vertical: HishabSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: colors.canvas,
              borderRadius: BorderRadius.circular(HishabRadius.sm),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Row(
              children: [
                Icon(LucideIcons.user, size: 16, color: colors.primary),
                const SizedBox(width: HishabSpacing.xs),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _selectedCustomer?.name ?? 'Walk-in Customer',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HishabTypography.bodyStrong,
                      ),
                      if (_selectedCustomer != null)
                        Text(
                          '${_selectedCustomer!.phone ?? ''} · Due: ${curr.symbol}${(_selectedCustomer!.currentBalancePaisa / 100.0).toStringAsFixed(2)}',
                          style: HishabTypography.captionMeta,
                        ),
                    ],
                  ),
                ),
                if (_selectedCustomer != null)
                  HishabIconButton(
                    icon: LucideIcons.x,
                    tooltip: 'Switch to Walk-in',
                    outlined: false,
                    onPressed: () => setState(() => _selectedCustomer = null),
                  ),
                HishabSecondaryButton(
                  label: 'Customer (F3)',
                  compact: true,
                  onPressed: _selectCustomerForCart,
                ),
              ],
            ),
          ),

          if (!policyStatus.canCheckoutTrackedItems && hasTracked) ...[
            const SizedBox(height: HishabSpacing.xs),
            Container(
              padding: const EdgeInsets.all(HishabSpacing.xs),
              decoration: BoxDecoration(
                color: colors.errorTint,
                borderRadius: BorderRadius.circular(HishabRadius.sm),
                border: Border.all(color: colors.error),
              ),
              child: Text(
                policyStatus.description,
                style: HishabTypography.captionMeta.copyWith(
                  color: colors.error,
                ),
              ),
            ),
          ],

          const SizedBox(height: HishabSpacing.xs),
          // Cart Line Items
          Expanded(
            child: _cartLines.isEmpty
                ? const HishabEmptyState(
                    icon: LucideIcons.shoppingBag,
                    title: 'Cart is empty',
                    message: 'Scan a barcode, search SKU, or tap products on the left to add items.',
                  )
                : ListView.separated(
                    itemCount: _cartLines.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, idx) => _buildCartLineRow(
                      idx,
                      _cartLines[idx],
                      pricing,
                      curr,
                      colors,
                      compact: false,
                    ),
                  ),
          ),

          const Divider(),
          _totalsRow(
            'Subtotal',
            '${curr.symbol}${(pricing.grossSubtotalPaisa / 100.0).toStringAsFixed(2)}',
          ),
          _totalsRow(
            'Discount (${(pricing.effectiveDiscountBps / 100.0).toStringAsFixed(1)}%)',
            '-${curr.symbol}${(pricing.totalDiscountPaisa / 100.0).toStringAsFixed(2)}',
            trailingAction: HishabGhostButton(
              label: 'Disc/VAT (F4)',
              compact: true,
              onPressed: _editCartDiscountAndVat,
            ),
          ),
          if (pricing.taxTotalPaisa > 0)
            _totalsRow(
              _taxInclusive ? 'VAT (Included)' : 'VAT / Tax',
              '${curr.symbol}${(pricing.taxTotalPaisa / 100.0).toStringAsFixed(2)}',
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: HishabSpacing.xxs),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Grand Total', style: HishabTypography.sectionHeader),
                Text(
                  '${curr.symbol}${(pricing.grandTotalPaisa / 100.0).toStringAsFixed(2)}',
                  style: HishabTypography.displayTotal.copyWith(
                    color: colors.primary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: HishabSpacing.xs),
          Row(
            children: [
              Expanded(
                child: HishabSecondaryButton(
                  label: 'Hold (F5)',
                  icon: LucideIcons.pause,
                  compact: true,
                  onPressed: _cartLines.isEmpty ? null : _holdCurrentCart,
                ),
              ),
              const SizedBox(width: HishabSpacing.xs),
              Expanded(
                child: HishabSecondaryButton(
                  label: 'Clear',
                  icon: LucideIcons.trash2,
                  compact: true,
                  onPressed: _cartLines.isEmpty ? null : _resetCartState,
                ),
              ),
            ],
          ),
          const SizedBox(height: HishabSpacing.xs),
          Row(
            children: [
              Expanded(
                child: HishabSecondaryButton(
                  label: 'Quick Cash (F8)',
                  icon: LucideIcons.banknote,
                  isLoading: _checkoutBusy,
                  onPressed: _cartLines.isEmpty ? null : _completeQuickCashSale,
                ),
              ),
              const SizedBox(width: HishabSpacing.xs),
              Expanded(
                flex: 2,
                child: HishabPrimaryButton(
                  label:
                      'Pay ${curr.symbol}${(pricing.grandTotalPaisa / 100.0).toStringAsFixed(2)} (F9)',
                  icon: LucideIcons.circleCheck,
                  isLoading: _checkoutBusy,
                  onPressed: _cartLines.isEmpty
                      ? null
                      : _openSplitPaymentCheckout,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCartLineRow(
    int idx,
    CartLineDraft line,
    PosPricingBreakdown pricing,
    RegionalCurrency curr,
    HishabColorTokens colors, {
    required bool compact,
  }) {
    final lineTotal = idx < pricing.lineTotalsPaisa.length
        ? pricing.lineTotalsPaisa[idx]
        : line.computeLineTotalPaisa(taxInclusive: _taxInclusive);
    final qtyText = UnitConversionCalculator.formatScaledQty(line.qtyScaled);

    Future<void> promptNumpadQty() async {
      final raw = await showTouchNumpadModal(
        context: context,
        title: 'Quantity · ${line.productName}',
        initialValue: qtyText,
        unitSuffix: line.unitSymbol,
      );
      if (raw != null && mounted) {
        try {
          final parsed = UnitConversionCalculator.parseQtyToScaled(raw);
          setState(() {
            if (parsed <= 0) {
              _cartLines.removeAt(idx);
            } else {
              _cartLines[idx] = line.copyWith(qtyScaled: parsed);
            }
          });
        } on FormatException {
          // Ignore invalid numpad input
        }
      }
    }

    final minusBtn = HishabIconButton(
      icon: LucideIcons.minus,
      tooltip: 'Decrease qty',
      onPressed: () {
        setState(() {
          final next = line.qtyScaled - ScaledQty.scale;
          if (next <= 0) {
            _cartLines.removeAt(idx);
          } else {
            _cartLines[idx] = line.copyWith(qtyScaled: next);
          }
        });
      },
    );
    final plusBtn = HishabIconButton(
      icon: LucideIcons.plus,
      tooltip: 'Increase qty',
      onPressed: () {
        setState(() {
          _cartLines[idx] = line.copyWith(
            qtyScaled: line.qtyScaled + ScaledQty.scale,
          );
        });
      },
    );
    final qtyChip = InkWell(
      onTap: promptNumpadQty,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          '$qtyText ${line.unitSymbol}',
          style: HishabTypography.numericCell,
        ),
      ),
    );
    final editBtn = HishabIconButton(
      icon: LucideIcons.pencil,
      tooltip: 'Edit price, unit or discount',
      outlined: false,
      onPressed: () => _editCartLine(idx),
    );
    final deleteBtn = HishabIconButton(
      icon: LucideIcons.trash2,
      tooltip: 'Remove item',
      outlined: false,
      onPressed: () => setState(() => _cartLines.removeAt(idx)),
    );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    line.productName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HishabTypography.bodyStrong.copyWith(fontSize: 14),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${curr.symbol}${(lineTotal / 100.0).toStringAsFixed(2)}',
                  style: HishabTypography.numericCell,
                ),
                editBtn,
                deleteBtn,
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${curr.symbol}${(line.unitPricePaisa / 100.0).toStringAsFixed(2)} / ${line.unitSymbol}'
                    '${line.isManualItem ? ' · Manual' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HishabTypography.captionMeta,
                  ),
                ),
                minusBtn,
                qtyChip,
                plusBtn,
              ],
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: InkWell(
              onTap: () => _editCartLine(idx),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          line.productName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HishabTypography.bodyStrong.copyWith(
                            fontSize: 13,
                          ),
                        ),
                      ),
                      if (line.isManualItem) ...[
                        const SizedBox(width: 4),
                        const HishabStatusBadge(label: 'Manual'),
                      ],
                    ],
                  ),
                  Text(
                    '${curr.symbol}${(line.unitPricePaisa / 100.0).toStringAsFixed(2)} / ${line.unitSymbol}'
                    '${line.batchNumber != null ? ' · Batch ${line.batchNumber}' : ''}'
                    '${line.discountValue > 0 ? ' · Disc applied' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HishabTypography.captionMeta,
                  ),
                ],
              ),
            ),
          ),
          minusBtn,
          qtyChip,
          plusBtn,
          const SizedBox(width: 6),
          SizedBox(
            width: 78,
            child: Text(
              '${curr.symbol}${(lineTotal / 100.0).toStringAsFixed(2)}',
              textAlign: TextAlign.right,
              style: HishabTypography.numericCell,
            ),
          ),
          editBtn,
          deleteBtn,
        ],
      ),
    );
  }

  Widget _buildTouchBottomCartBar(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
    HishabColorTokens colors,
  ) {
    final pricing = _pricing;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: HishabSpacing.sm,
        vertical: HishabSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(HishabRadius.md),
        border: Border.all(color: colors.borderStrong),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => _openTouchCartSheet(session, curr),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${_cartLines.length} items${_selectedCustomer != null ? ' · ${_selectedCustomer!.name}' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HishabTypography.captionMeta,
                  ),
                  Text(
                    '${curr.symbol}${(pricing.grandTotalPaisa / 100.0).toStringAsFixed(2)}',
                    style: HishabTypography.sectionHeader.copyWith(
                      color: colors.primary,
                      fontFeatures: HishabTypography.tabularFeatures,
                    ),
                  ),
                ],
              ),
            ),
          ),
          HishabSecondaryButton(
            label: 'Cart',
            icon: LucideIcons.shoppingBag,
            onPressed: () => _openTouchCartSheet(session, curr),
          ),
          const SizedBox(width: HishabSpacing.xs),
          HishabPrimaryButton(
            label: 'Pay',
            icon: LucideIcons.circleCheck,
            isLoading: _checkoutBusy,
            onPressed: _cartLines.isEmpty ? null : _openSplitPaymentCheckout,
          ),
        ],
      ),
    );
  }

  Future<void> _openTouchCartSheet(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            final colors = sheetCtx.hishabColors;
            final pricing = _pricing;
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.88,
              maxChildSize: 0.96,
              minChildSize: 0.5,
              builder: (_, scrollCtrl) => SafeArea(
                child: ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(
                    HishabSpacing.md,
                    HishabSpacing.xs,
                    HishabSpacing.md,
                    HishabSpacing.lg,
                  ),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Current Cart (${_cartLines.length})',
                            style: HishabTypography.sectionHeader,
                          ),
                        ),
                        HishabSecondaryButton(
                          label: _selectedCustomer?.name ?? 'Walk-in',
                          icon: LucideIcons.user,
                          compact: true,
                          onPressed: () async {
                            await _selectCustomerForCart();
                            setSheetState(() {});
                          },
                        ),
                        HishabIconButton(
                          icon: LucideIcons.x,
                          tooltip: 'Close',
                          outlined: false,
                          onPressed: () => Navigator.of(sheetCtx).pop(),
                        ),
                      ],
                    ),
                    const Divider(),
                    if (_cartLines.isEmpty)
                      const HishabEmptyState(
                        icon: LucideIcons.shoppingBag,
                        title: 'Cart is empty',
                        message: 'Tap products on the grid to add items.',
                      )
                    else
                      for (var idx = 0; idx < _cartLines.length; idx++) ...[
                        _buildCartLineRow(
                          idx,
                          _cartLines[idx],
                          pricing,
                          curr,
                          colors,
                          compact: true,
                        ),
                        if (idx < _cartLines.length - 1)
                          const Divider(height: 1),
                      ],
                    const Divider(),
                    _totalsRow(
                      'Total',
                      '${curr.symbol}${(pricing.grandTotalPaisa / 100.0).toStringAsFixed(2)}',
                    ),
                    const SizedBox(height: HishabSpacing.xs),
                    Wrap(
                      spacing: HishabSpacing.xs,
                      runSpacing: HishabSpacing.xs,
                      children: [
                        HishabSecondaryButton(
                          label: 'Disc/VAT',
                          compact: true,
                          onPressed: () async {
                            await _editCartDiscountAndVat();
                            setSheetState(() {});
                          },
                        ),
                        HishabSecondaryButton(
                          label: 'Hold Cart',
                          icon: LucideIcons.pause,
                          compact: true,
                          onPressed: _cartLines.isEmpty
                              ? null
                              : () async {
                                  Navigator.of(sheetCtx).pop();
                                  await _holdCurrentCart();
                                },
                        ),
                        HishabSecondaryButton(
                          label: 'Exact Cash',
                          icon: LucideIcons.banknote,
                          compact: true,
                          onPressed: _cartLines.isEmpty
                              ? null
                              : () async {
                                  Navigator.of(sheetCtx).pop();
                                  await _completeQuickCashSale();
                                },
                        ),
                        HishabPrimaryButton(
                          label: 'Checkout',
                          icon: LucideIcons.circleCheck,
                          onPressed: _cartLines.isEmpty
                              ? null
                              : () {
                                  Navigator.of(sheetCtx).pop();
                                  _openSplitPaymentCheckout();
                                },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------------------
  // Tab 1: Sales History, Returns & Void
  // ---------------------------------------------------------------------------

  Widget _buildSalesHistoryTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
    HishabColorTokens colors,
  ) {
    final query = _salesSearchCtrl.text.trim().toLowerCase();
    final filtered = _sales.where((s) {
      if (_salesStatusFilter != null && s.status != _salesStatusFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      return s.invoiceNumber.toLowerCase().contains(query) ||
          (s.customerNameSnapshot?.toLowerCase().contains(query) ?? false);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: HishabSpacing.xs,
          runSpacing: HishabSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 280,
              child: HishabSearchField(
                controller: _salesSearchCtrl,
                hintText: 'Search invoice # or customer...',
                onChanged: (_) => setState(() {}),
              ),
            ),
            ChoiceChip(
              label: const Text('All'),
              selected: _salesStatusFilter == null,
              onSelected: (_) => setState(() => _salesStatusFilter = null),
            ),
            for (final st in SaleStatus.values)
              ChoiceChip(
                label: Text(st.displayName),
                selected: _salesStatusFilter == st,
                onSelected: (_) => setState(() => _salesStatusFilter = st),
              ),
          ],
        ),
        const SizedBox(height: HishabSpacing.sm),
        Expanded(
          child: SingleChildScrollView(
            child: HishabDataTable<SaleRecord>(
              items: filtered,
              emptyTitle: 'No sales recorded yet',
              emptyMessage: 'Completed sales appear here with receipt PDFs, sync state, and return/void actions.',
              mobileCardTitle: (s) => s.invoiceNumber,
              columns: [
                HishabColumn<SaleRecord>(
                  label: 'Invoice #',
                  flex: 2,
                  sortValue: (s) => s.soldAtMs,
                  cellBuilder: (_, s) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.invoiceNumber, style: HishabTypography.bodyStrong),
                      Text(
                        DateFormat('dd MMM, hh:mm a').format(
                          DateTime.fromMillisecondsSinceEpoch(
                            s.soldAtMs,
                            isUtc: true,
                          ).toLocal(),
                        ),
                        style: HishabTypography.captionMeta,
                      ),
                    ],
                  ),
                ),
                HishabColumn<SaleRecord>(
                  label: 'Customer',
                  cellBuilder: (_, s) =>
                      Text(s.customerNameSnapshot ?? 'Walk-in'),
                ),
                HishabColumn<SaleRecord>(
                  label: 'Total / Due',
                  numeric: true,
                  sortValue: (s) => s.totalPaisa,
                  cellBuilder: (_, s) => Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${curr.symbol}${(s.totalPaisa / 100.0).toStringAsFixed(2)}',
                        style: HishabTypography.numericCell,
                      ),
                      if (s.duePaisa > 0)
                        Text(
                          'Due ${curr.symbol}${(s.duePaisa / 100.0).toStringAsFixed(2)}',
                          style: HishabTypography.captionMeta.copyWith(
                            color: colors.error,
                          ),
                        ),
                    ],
                  ),
                ),
                HishabColumn<SaleRecord>(
                  label: 'Status',
                  cellBuilder: (_, s) => Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      HishabStatusBadge(
                        label: s.status.displayName,
                        tone: s.status == SaleStatus.completed
                            ? HishabStatusTone.success
                            : (s.status == SaleStatus.voided
                                  ? HishabStatusTone.error
                                  : HishabStatusTone.warning),
                      ),
                      HishabStatusBadge(
                        label: s.syncState.displayName,
                        tone: switch (s.syncState) {
                          SaleSyncState.confirmedCloud =>
                            HishabStatusTone.success,
                          SaleSyncState.pendingSync => HishabStatusTone.warning,
                          SaleSyncState.conflict ||
                          SaleSyncState.rejected => HishabStatusTone.error,
                          SaleSyncState.localOnly => HishabStatusTone.neutral,
                        },
                      ),
                    ],
                  ),
                ),
                HishabColumn<SaleRecord>(
                  label: 'Actions',
                  flex: 2,
                  cellBuilder: (_, s) => Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      HishabSecondaryButton(
                        label: 'Receipt',
                        icon: LucideIcons.printer,
                        compact: true,
                        onPressed: () => showReceiptPreviewDialog(
                          context: context,
                          ref: ref,
                          business: session.business,
                          store: session.activeStore,
                          sale: s,
                        ),
                      ),
                      if (s.status != SaleStatus.voided &&
                          s.status != SaleStatus.fullyReturned)
                        HishabSecondaryButton(
                          label: 'Return / Void',
                          icon: LucideIcons.rotateCcw,
                          compact: true,
                          onPressed: () async {
                            final ret = await showSaleReturnOrVoidDialog(
                              context: context,
                              ref: ref,
                              session: session,
                              sale: s,
                            );
                            if (ret != null && mounted) {
                              ref.invalidate(pendingOutboxCountProvider);
                              await _loadAll();
                              if (mounted) {
                                showHishabSnackBar(
                                  context,
                                  message:
                                      'Recorded ${ret.returnNumber} (${ret.returnType.displayName}).',
                                );
                              }
                            }
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 2: Held / Parked Carts
  // ---------------------------------------------------------------------------

  Widget _buildHeldCartsTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
  ) {
    if (_heldCarts.isEmpty) {
      return const HishabEmptyState(
        icon: LucideIcons.pause,
        title: 'No held carts',
        message:
            'Press F5 or tap Hold on the Register to park an in-progress cart.',
      );
    }

    return ListView.separated(
      itemCount: _heldCarts.length,
      separatorBuilder: (_, _) => const SizedBox(height: HishabSpacing.xs),
      itemBuilder: (_, idx) {
        final h = _heldCarts[idx];
        final dt = DateFormat('dd MMM, hh:mm a').format(
          DateTime.fromMillisecondsSinceEpoch(
            h.updatedAtMs,
            isUtc: true,
          ).toLocal(),
        );
        return HishabCard(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(h.label, style: HishabTypography.sectionHeader),
                    Text(
                      '${h.itemCount} lines · Total ${curr.symbol}${(h.totalPaisa / 100.0).toStringAsFixed(2)} · $dt',
                      style: HishabTypography.captionMeta,
                    ),
                  ],
                ),
              ),
              HishabSecondaryButton(
                label: 'Delete',
                icon: LucideIcons.trash2,
                compact: true,
                onPressed: () async {
                  final repo = await ref.read(posRepositoryProvider.future);
                  await repo.deleteHeldCart(session: session, heldCartId: h.id);
                  await _loadAll();
                },
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Resume',
                icon: LucideIcons.play,
                compact: true,
                onPressed: () => _resumeHeldCart(h),
              ),
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 3: Customers & Due (Baki)
  // ---------------------------------------------------------------------------

  Widget _buildCustomersTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
    HishabColorTokens colors,
  ) {
    final q = _customerSearchCtrl.text.trim().toLowerCase();
    final filtered = _customers.where((c) {
      if (_customersDueOnly && c.currentBalancePaisa <= 0) return false;
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) ||
          (c.phone?.toLowerCase().contains(q) ?? false);
    }).toList();

    final totalDue = _customers.fold<int>(
      0,
      (sum, c) => sum + (c.currentBalancePaisa > 0 ? c.currentBalancePaisa : 0),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: HishabSpacing.xs,
          runSpacing: HishabSpacing.xs,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: HishabSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 260,
                  child: HishabSearchField(
                    controller: _customerSearchCtrl,
                    hintText: 'Search customer name or phone...',
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                FilterChip(
                  label: const Text('With Due (Baki) Only'),
                  selected: _customersDueOnly,
                  onSelected: (v) => setState(() => _customersDueOnly = v),
                ),
                HishabStatusBadge(
                  label:
                      'Total Due: ${curr.symbol}${(totalDue / 100.0).toStringAsFixed(2)}',
                  tone: totalDue > 0
                      ? HishabStatusTone.warning
                      : HishabStatusTone.success,
                ),
              ],
            ),
            HishabPrimaryButton(
              label: 'New Customer',
              icon: LucideIcons.userPlus,
              compact: true,
              onPressed: () async {
                final created = await showCustomerEditorDialog(
                  context: context,
                  ref: ref,
                  session: session,
                );
                if (created != null && mounted) {
                  await _loadAll();
                }
              },
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.sm),
        Expanded(
          child: SingleChildScrollView(
            child: HishabDataTable<CustomerEntity>(
              items: filtered,
              emptyTitle: 'No customers found',
              emptyMessage: 'Add retail customers to track Due (Baki), credit limits, and partial payments.',
              mobileCardTitle: (c) => c.name,
              columns: [
                HishabColumn<CustomerEntity>(
                  label: 'Customer',
                  flex: 2,
                  sortValue: (c) => c.name,
                  cellBuilder: (_, c) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.name, style: HishabTypography.bodyStrong),
                      Text(
                        c.phone ?? c.address ?? '-',
                        style: HishabTypography.captionMeta,
                      ),
                    ],
                  ),
                ),
                HishabColumn<CustomerEntity>(
                  label: 'Credit Limit',
                  numeric: true,
                  cellBuilder: (_, c) => Text(
                    c.creditLimitPaisa > 0
                        ? '${curr.symbol}${(c.creditLimitPaisa / 100.0).toStringAsFixed(2)}'
                        : 'Unlimited',
                    style: HishabTypography.numericCell,
                  ),
                ),
                HishabColumn<CustomerEntity>(
                  label: 'Due (Baki)',
                  numeric: true,
                  sortValue: (c) => c.currentBalancePaisa,
                  cellBuilder: (_, c) => Text(
                    '${curr.symbol}${(c.currentBalancePaisa / 100.0).toStringAsFixed(2)}',
                    style: HishabTypography.numericCell.copyWith(
                      color: c.currentBalancePaisa > 0
                          ? colors.error
                          : colors.success,
                    ),
                  ),
                ),
                HishabColumn<CustomerEntity>(
                  label: 'Actions',
                  flex: 2,
                  cellBuilder: (_, c) => Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      HishabSecondaryButton(
                        label: 'Select for Cart',
                        compact: true,
                        onPressed: () => setState(() {
                          _selectedCustomer = c;
                          _activeTab = _PosTab.register;
                        }),
                      ),
                      HishabPrimaryButton(
                        label: 'Ledger / Collect',
                        compact: true,
                        onPressed: () async {
                          final changed = await showCustomerLedgerDialog(
                            context: context,
                            ref: ref,
                            session: session,
                            customer: c,
                          );
                          if (changed == true && mounted) {
                            ref.invalidate(pendingOutboxCountProvider);
                            await _loadAll();
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 4: Cash Shift & Drawer Reconciliation
  // ---------------------------------------------------------------------------

  Widget _buildCashShiftTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
    HishabColorTokens colors,
  ) {
    final shift = _openShift;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (shift == null)
            HishabEmptyState(
              icon: LucideIcons.vault,
              title: 'No Cash Shift Currently Open',
              message: 'Open a cash shift to track opening float, cash sales, drawer pay-in/out, and closing variance.',
              actionLabel: 'Open Cash Shift',
              onAction: () async {
                final opened = await showOpenShiftDialog(
                  context: context,
                  ref: ref,
                  session: session,
                );
                if (opened != null && mounted) {
                  ref.invalidate(pendingOutboxCountProvider);
                  await _loadAll();
                }
              },
            )
          else
            HishabCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: HishabSpacing.xs,
                    runSpacing: HishabSpacing.xs,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Active Cash Shift · ${shift.openedByName ?? 'Cashier'}',
                            style: HishabTypography.sectionHeader,
                          ),
                          Text(
                            'Opened ${DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(shift.openedAtMs, isUtc: true).toLocal())}',
                            style: HishabTypography.captionMeta,
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: HishabSpacing.xs,
                        children: [
                          HishabSecondaryButton(
                            label: 'Cash In',
                            icon: LucideIcons.arrowDownLeft,
                            compact: true,
                            onPressed: () async {
                              final res = await showDrawerMovementDialog(
                                context: context,
                                ref: ref,
                                session: session,
                                shift: shift,
                                type: CashDrawerMovementType.payIn,
                              );
                              if (res != null && mounted) await _loadAll();
                            },
                          ),
                          HishabSecondaryButton(
                            label: 'Cash Out',
                            icon: LucideIcons.arrowUpRight,
                            compact: true,
                            onPressed: () async {
                              final res = await showDrawerMovementDialog(
                                context: context,
                                ref: ref,
                                session: session,
                                shift: shift,
                                type: CashDrawerMovementType.payOut,
                              );
                              if (res != null && mounted) await _loadAll();
                            },
                          ),
                          HishabDangerButton(
                            label: 'Close Shift',
                            icon: LucideIcons.lock,
                            compact: true,
                            onPressed: () async {
                              final closed = await showCloseShiftDialog(
                                context: context,
                                ref: ref,
                                session: session,
                                shift: shift,
                              );
                              if (closed != null && mounted) {
                                ref.invalidate(pendingOutboxCountProvider);
                                await _loadAll();
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: HishabSpacing.md),
                  Wrap(
                    spacing: HishabSpacing.md,
                    runSpacing: HishabSpacing.sm,
                    children: [
                      _shiftMetric(
                        'Opening Float',
                        curr,
                        shift.openingCashPaisa,
                      ),
                      _shiftMetric('Cash Sales', curr, shift.cashSalesPaisa),
                      _shiftMetric(
                        'Cash Refunds',
                        curr,
                        shift.cashRefundsPaisa,
                      ),
                      _shiftMetric('Pay In', curr, shift.cashInPaisa),
                      _shiftMetric('Pay Out', curr, shift.cashOutPaisa),
                      _shiftMetric(
                        'Expected Drawer Cash',
                        curr,
                        shift.expectedCashPaisa,
                        highlight: colors.primary,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          const SizedBox(height: HishabSpacing.md),
          Text('Recent Shifts', style: HishabTypography.sectionHeader),
          const SizedBox(height: HishabSpacing.xs),
          HishabDataTable<CashShiftEntity>(
            items: _shifts,
            emptyTitle: 'No shift history',
            emptyMessage: 'Opened and closed register shifts appear here.',
            columns: [
              HishabColumn<CashShiftEntity>(
                label: 'Opened',
                cellBuilder: (_, s) => Text(
                  '${s.openedByName ?? '-'} · ${DateFormat('dd MMM, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(s.openedAtMs, isUtc: true).toLocal())}',
                ),
              ),
              HishabColumn<CashShiftEntity>(
                label: 'Status',
                cellBuilder: (_, s) => HishabStatusBadge(
                  label: s.status.displayName,
                  tone: s.status == CashShiftStatus.open
                      ? HishabStatusTone.primary
                      : HishabStatusTone.neutral,
                ),
              ),
              HishabColumn<CashShiftEntity>(
                label: 'Expected Cash',
                numeric: true,
                cellBuilder: (_, s) => Text(
                  '${curr.symbol}${(s.expectedCashPaisa / 100.0).toStringAsFixed(2)}',
                  style: HishabTypography.numericCell,
                ),
              ),
              HishabColumn<CashShiftEntity>(
                label: 'Counted / Variance',
                numeric: true,
                cellBuilder: (_, s) => Text(
                  s.countedCashPaisa == null
                      ? '-'
                      : '${curr.symbol}${(s.countedCashPaisa! / 100.0).toStringAsFixed(2)} (${(s.variancePaisa ?? 0) >= 0 ? '+' : ''}${((s.variancePaisa ?? 0) / 100.0).toStringAsFixed(2)})',
                  style: HishabTypography.numericCell,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _shiftMetric(
    String label,
    RegionalCurrency curr,
    int paisa, {
    Color? highlight,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: HishabSpacing.md,
        vertical: HishabSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: highlight != null
            ? highlight.withValues(alpha: 0.08)
            : HishabPalette.canvasGray,
        borderRadius: BorderRadius.circular(HishabRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: HishabTypography.captionMeta),
          Text(
            '${curr.symbol}${(paisa / 100.0).toStringAsFixed(2)}',
            style: HishabTypography.numericCell.copyWith(
              fontSize: 16,
              color: highlight,
            ),
          ),
        ],
      ),
    );
  }

  Widget _totalsRow(String label, String value, {Widget? trailingAction}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: HishabTypography.bodyCompact)),
          if (trailingAction != null) ...[
            trailingAction,
            const SizedBox(width: HishabSpacing.xs),
          ],
          Text(value, style: HishabTypography.numericCell),
        ],
      ),
    );
  }
}

class _KeyLegendChip extends StatelessWidget {
  const _KeyLegendChip({required this.keyLabel, required this.action});

  final String keyLabel;
  final String action;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.canvas,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Text(
        '$keyLabel $action',
        style: HishabTypography.captionMeta.copyWith(fontSize: 11),
      ),
    );
  }
}

class _HoldCartLabelDialogBody extends StatefulWidget {
  const _HoldCartLabelDialogBody({
    required this.modalCtx,
    required this.initialLabel,
  });

  final BuildContext modalCtx;
  final String initialLabel;

  @override
  State<_HoldCartLabelDialogBody> createState() =>
      _HoldCartLabelDialogBodyState();
}

class _HoldCartLabelDialogBodyState extends State<_HoldCartLabelDialogBody> {
  late final TextEditingController _labelCtrl = TextEditingController(
    text: widget.initialLabel,
  );

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HishabTextField(label: 'Hold Label / Note', controller: _labelCtrl),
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
              label: 'Park Cart',
              icon: LucideIcons.pause,
              onPressed: () =>
                  Navigator.of(widget.modalCtx).pop(_labelCtrl.text),
            ),
          ],
        ),
      ],
    );
  }
}
