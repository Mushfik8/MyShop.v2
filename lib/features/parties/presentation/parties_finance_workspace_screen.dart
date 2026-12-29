import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/design_system.dart';
import '../../../core/domain/catalog_inventory_models.dart';
import '../../../core/domain/finance_models.dart';
import '../../../core/domain/pos_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../../../core/state/app_database_provider.dart';
import '../../../core/state/app_session_provider.dart';
import '../../pos/presentation/widgets/customer_due_sheet.dart';
import 'widgets/expense_dialog.dart';
import 'widgets/purchase_dialogs.dart';
import 'widgets/supplier_dialogs.dart';

enum _PartiesFinanceTab {
  customers('Customers & Due', LucideIcons.users),
  suppliers('Suppliers', LucideIcons.truck),
  purchases('Purchases (GRN)', LucideIcons.packagePlus),
  expenses('Expenses', LucideIcons.receipt),
  payments('Payment History', LucideIcons.wallet);

  const _PartiesFinanceTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

class PartiesFinanceWorkspaceScreen extends ConsumerStatefulWidget {
  const PartiesFinanceWorkspaceScreen({super.key, this.initialTabKey});

  final String? initialTabKey;

  @override
  ConsumerState<PartiesFinanceWorkspaceScreen> createState() =>
      _PartiesFinanceWorkspaceScreenState();
}

class _PartiesFinanceWorkspaceScreenState
    extends ConsumerState<PartiesFinanceWorkspaceScreen> {
  final _custSearchCtrl = TextEditingController();
  final _supSearchCtrl = TextEditingController();

  _PartiesFinanceTab _activeTab = _PartiesFinanceTab.customers;
  bool _loading = false;
  String? _error;
  String? _loadedBusinessId;
  String? _loadedStoreId;

  bool _custDueOnly = false;
  bool _supPayableOnly = false;
  String? _storeFilterId; // null => all accessible stores
  PaymentHistoryCategory? _payCategoryFilter;
  PosPaymentMethod? _payMethodFilter;

  List<CustomerEntity> _customers = const [];
  List<SupplierEntity> _suppliers = const [];
  List<ProductAggregate> _products = const [];
  List<PurchaseRecord> _purchases = const [];
  List<PurchaseReturnRecord> _purchaseReturns = const [];
  List<ExpenseCategoryEntity> _expenseCategories = const [];
  List<ExpenseEntity> _expenses = const [];
  List<PaymentHistoryEntry> _paymentHistory = const [];

  @override
  void initState() {
    super.initState();
    _activeTab =
        _tabFromKey(widget.initialTabKey) ?? _PartiesFinanceTab.customers;
  }

  @override
  void didUpdateWidget(covariant PartiesFinanceWorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTabKey != widget.initialTabKey) {
      final target = _tabFromKey(widget.initialTabKey);
      if (target != null) _activeTab = target;
    }
  }

  _PartiesFinanceTab? _tabFromKey(String? key) {
    return switch (key?.toLowerCase()) {
      'customers' => _PartiesFinanceTab.customers,
      'suppliers' => _PartiesFinanceTab.suppliers,
      'purchases' => _PartiesFinanceTab.purchases,
      'expenses' => _PartiesFinanceTab.expenses,
      'payments' => _PartiesFinanceTab.payments,
      _ => null,
    };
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
      _storeFilterId ??= session.activeStore.id;
      Future<void>.microtask(_loadAll);
    }
  }

  @override
  void dispose() {
    _custSearchCtrl.dispose();
    _supSearchCtrl.dispose();
    super.dispose();
  }

  List<_PartiesFinanceTab> _permittedTabs(AuthenticatedStaffSession s) {
    final tabs = <_PartiesFinanceTab>[
      if (s.hasPermission(HishabPermission.customerViewCreate))
        _PartiesFinanceTab.customers,
      if (s.hasPermission(HishabPermission.supplierManage))
        _PartiesFinanceTab.suppliers,
      if (s.hasPermission(HishabPermission.purchaseViewCreate))
        _PartiesFinanceTab.purchases,
      if (s.hasPermission(HishabPermission.expenseCreate) ||
          s.hasPermission(HishabPermission.expenseManage))
        _PartiesFinanceTab.expenses,
      _PartiesFinanceTab.payments,
    ];
    return tabs;
  }

  Future<void> _loadAll() async {
    final session = ref.read(appSessionProvider).activeSession;
    if (session == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final posRepo = await ref.read(posRepositoryProvider.future);
      final finRepo = await ref.read(
        financePurchasingRepositoryProvider.future,
      );
      final catRepo = await ref.read(catalogInventoryRepositoryProvider.future);

      final custs = session.hasPermission(HishabPermission.customerViewCreate)
          ? await posRepo.listCustomers(
              session: session,
              searchQuery: _custSearchCtrl.text,
              dueOnly: _custDueOnly,
            )
          : const <CustomerEntity>[];

      final sups = session.hasPermission(HishabPermission.supplierManage)
          ? await finRepo.listSuppliers(
              session: session,
              searchQuery: _supSearchCtrl.text,
              payableOnly: _supPayableOnly,
            )
          : const <SupplierEntity>[];

      final purchases =
          session.hasPermission(HishabPermission.purchaseViewCreate)
          ? await finRepo.listPurchases(
              session: session,
              storeId: _storeFilterId,
            )
          : const <PurchaseRecord>[];

      final purReturns =
          session.hasPermission(HishabPermission.purchaseViewCreate)
          ? await finRepo.listPurchaseReturns(
              session: session,
              storeId: _storeFilterId,
            )
          : const <PurchaseReturnRecord>[];

      final prods =
          session.hasPermission(HishabPermission.purchaseViewCreate) &&
              session.hasPermission(HishabPermission.catalogViewSell)
          ? await catRepo.listProducts(session: session, activeOnly: true)
          : const <ProductAggregate>[];

      final canExp =
          session.hasPermission(HishabPermission.expenseCreate) ||
          session.hasPermission(HishabPermission.expenseManage);
      final expCats = canExp
          ? await finRepo.ensureDefaultExpenseCategories(session.business.id)
          : const <ExpenseCategoryEntity>[];
      final exps = canExp
          ? await finRepo.listExpenses(
              session: session,
              storeId: _storeFilterId,
            )
          : const <ExpenseEntity>[];

      final history = await finRepo.listPaymentHistory(
        session: session,
        storeId: _storeFilterId,
        categoryFilter: _payCategoryFilter,
        methodFilter: _payMethodFilter,
      );

      if (!mounted) return;
      setState(() {
        _customers = custs;
        _suppliers = sups;
        _purchases = purchases;
        _purchaseReturns = purReturns;
        _products = prods;
        _expenseCategories = expCats;
        _expenses = exps;
        _paymentHistory = history;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _openCreateExpenseCategory(
    AuthenticatedStaffSession session,
  ) async {
    final nameCtrl = TextEditingController();
    final created = await showHishabAdaptiveSheetOrDialog<String>(
      context: context,
      title: 'Add Expense Category',
      subtitle: 'Organize shop overhead vouchers accurately.',
      desktopMaxWidth: 420,
      bodyBuilder: (modalCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HishabTextField(
            label: 'Category Name',
            hintText: 'e.g. Internet & Fiber, Security',
            controller: nameCtrl,
          ),
          const SizedBox(height: HishabSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(modalCtx).pop(),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Create',
                icon: LucideIcons.check,
                onPressed: () {
                  if (nameCtrl.text.trim().isNotEmpty) {
                    Navigator.of(modalCtx).pop(nameCtrl.text.trim());
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    if (created == null || created.isEmpty) return;
    try {
      final repo = await ref.read(financePurchasingRepositoryProvider.future);
      await repo.createExpenseCategory(session: session, name: created);
      await _loadAll();
      if (mounted) {
        showHishabSnackBar(context, message: 'Category "$created" created.');
      }
    } on Object catch (e) {
      if (mounted) showHishabSnackBar(context, message: '$e', isError: true);
    }
  }

  Future<void> _reverseExpenseFlow(
    AuthenticatedStaffSession session,
    ExpenseEntity expense,
  ) async {
    final reasonCtrl = TextEditingController();
    final reason = await showHishabAdaptiveSheetOrDialog<String>(
      context: context,
      title: 'Reverse Expense · ${expense.title}',
      subtitle:
          'Immutable reversal adds back ${DecimalMoneyMath.formatPaisa(expense.amountPaisa, symbol: RegionalCurrency.fromCode(session.business.currencyCode).symbol)}${expense.paidFromCashDrawer ? ' to Cash Drawer Shift' : ''}.',
      desktopMaxWidth: 460,
      bodyBuilder: (modalCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HishabTextField(
            label: 'Reversal Reason (Required)',
            hintText: 'e.g. Duplicate entry or cancelled service',
            controller: reasonCtrl,
          ),
          const SizedBox(height: HishabSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: () => Navigator.of(modalCtx).pop(),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabDangerButton(
                label: 'Confirm Reversal',
                icon: LucideIcons.rotateCcw,
                onPressed: () {
                  if (reasonCtrl.text.trim().isNotEmpty) {
                    Navigator.of(modalCtx).pop(reasonCtrl.text.trim());
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
    reasonCtrl.dispose();
    if (reason == null || reason.isEmpty) return;
    try {
      final repo = await ref.read(financePurchasingRepositoryProvider.future);
      await repo.reverseExpense(
        session: session,
        expenseId: expense.id,
        reason: reason,
      );
      await _loadAll();
      if (mounted) {
        showHishabSnackBar(context, message: 'Expense reversed cleanly.');
      }
    } on Object catch (e) {
      if (mounted) showHishabSnackBar(context, message: '$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AppSessionState>(appSessionProvider, (prev, next) {
      final s = next.activeSession;
      if (s != null &&
          (_loadedBusinessId != s.business.id ||
              _loadedStoreId != s.activeStore.id)) {
        _loadedBusinessId = s.business.id;
        _loadedStoreId = s.activeStore.id;
        _storeFilterId = s.activeStore.id;
        Future<void>.microtask(_loadAll);
      }
    });

    final session = ref.watch(appSessionProvider).activeSession;
    if (session == null) {
      return const HishabLoadingState(message: 'Loading session...');
    }

    final permittedTabs = _permittedTabs(session);
    final effectiveTab = permittedTabs.contains(_activeTab)
        ? _activeTab
        : permittedTabs.first;
    final curr = RegionalCurrency.fromCode(session.business.currencyCode);
    final colors = context.hishabColors;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 700;
        final tabChips = <Widget>[
          for (final tab in permittedTabs)
            ChoiceChip(
              avatar: Icon(
                tab.icon,
                size: 16,
                color: effectiveTab == tab ? colors.primary : colors.textMuted,
              ),
              label: Text(tab.label),
              selected: effectiveTab == tab,
              onSelected: (_) => setState(() => _activeTab = tab),
            ),
        ];

        return Padding(
          padding: EdgeInsets.all(
            isCompact ? HishabSpacing.sm : HishabSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: HishabSpacing.sm,
                runSpacing: HishabSpacing.xs,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Parties, Purchasing & Ledger',
                        style: HishabTypography.pageTitle,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        session.hasPermission(HishabPermission.supplierManage)
                            ? 'Customers, Suppliers, Purchase GRN, Operating Expenses & Payment History'
                            : 'Customer Accounts, Due Collection & Payment Ledger',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: HishabTypography.captionMeta.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: HishabSpacing.xs,
                    runSpacing: HishabSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: isCompact ? 170 : 200,
                        child: HishabDropdownField<String?>(
                          label: 'Store Scope',
                          value: _storeFilterId,
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text(
                                'All Accessible Stores',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            ...session.accessibleStores.map(
                              (s) => DropdownMenuItem<String?>(
                                value: s.id,
                                child: Text(
                                  s.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (v) {
                            setState(() => _storeFilterId = v);
                            _loadAll();
                          },
                        ),
                      ),
                      HishabSecondaryButton(
                        label: 'Refresh',
                        icon: LucideIcons.refreshCw,
                        compact: true,
                        onPressed: _loadAll,
                      ),
                    ],
                  ),
                ],
              ),
              SizedBox(height: isCompact ? HishabSpacing.xs : HishabSpacing.sm),
              if (isCompact)
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: tabChips.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: HishabSpacing.xs),
                    itemBuilder: (_, idx) => tabChips[idx],
                  ),
                )
              else
                Wrap(
                  spacing: HishabSpacing.xs,
                  runSpacing: HishabSpacing.xs,
                  children: tabChips,
                ),
              SizedBox(height: isCompact ? HishabSpacing.sm : HishabSpacing.md),
              if (_error != null) ...[
                HishabErrorState(
                  title: 'Unable to load financial data',
                  message: _error!,
                  retryLabel: 'Retry',
                  onRetry: _loadAll,
                ),
                const SizedBox(height: HishabSpacing.md),
              ],
              Expanded(
                child: _loading
                    ? const HishabLoadingState(
                        message: 'Loading local ledger records...',
                      )
                    : switch (effectiveTab) {
                        _PartiesFinanceTab.customers => _buildCustomersTab(
                          session,
                          curr,
                        ),
                        _PartiesFinanceTab.suppliers => _buildSuppliersTab(
                          session,
                          curr,
                        ),
                        _PartiesFinanceTab.purchases => _buildPurchasesTab(
                          session,
                          curr,
                        ),
                        _PartiesFinanceTab.expenses => _buildExpensesTab(
                          session,
                          curr,
                        ),
                        _PartiesFinanceTab.payments => _buildPaymentHistoryTab(
                          session,
                          curr,
                        ),
                      },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCustomersTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
  ) {
    final totalDue = _customers.fold<int>(
      0,
      (sum, c) => sum + (c.currentBalancePaisa > 0 ? c.currentBalancePaisa : 0),
    );
    final inDueCount = _customers
        .where((c) => c.currentBalancePaisa > 0)
        .length;

    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _MetricCard(
              label: 'Customers',
              value: '${_customers.length}',
              icon: LucideIcons.users,
            ),
            _MetricCard(
              label: 'Total Receivable (Due)',
              value: DecimalMoneyMath.formatPaisa(
                totalDue,
                symbol: curr.symbol,
              ),
              icon: LucideIcons.handCoins,
              tone: totalDue > 0
                  ? HishabStatusTone.warning
                  : HishabStatusTone.success,
            ),
            _MetricCard(
              label: 'Accounts With Due',
              value: '$inDueCount',
              icon: LucideIcons.badgeAlert,
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: HishabSpacing.xs,
              runSpacing: HishabSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 240,
                  child: HishabSearchField(
                    hintText: 'Search customer name or phone...',
                    controller: _custSearchCtrl,
                    onChanged: (_) => _loadAll(),
                    onClear: () {
                      _custSearchCtrl.clear();
                      _loadAll();
                    },
                  ),
                ),
                FilterChip(
                  label: const Text('Due Only'),
                  selected: _custDueOnly,
                  onSelected: (v) {
                    setState(() => _custDueOnly = v);
                    _loadAll();
                  },
                ),
              ],
            ),
            HishabPrimaryButton(
              label: 'Add Customer',
              icon: LucideIcons.userPlus,
              onPressed: () async {
                final saved = await showCustomerEditorDialog(
                  context: context,
                  ref: ref,
                  session: session,
                );
                if (saved != null) await _loadAll();
              },
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        if (_customers.isEmpty)
          HishabEmptyState(
            title: 'No customers match',
            message: 'Add retail or credit customers to track Baki dues.',
            actionLabel: 'Add Customer',
            onAction: () async {
              final saved = await showCustomerEditorDialog(
                context: context,
                ref: ref,
                session: session,
              );
              if (saved != null) await _loadAll();
            },
          )
        else
          for (final c in _customers) ...[
            HishabCard(
              padding: const EdgeInsets.all(HishabSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: HishabSpacing.xs,
                    runSpacing: HishabSpacing.xxs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(c.name, style: HishabTypography.bodyStrong),
                      HishabStatusBadge(
                        label: c.currentBalancePaisa > 0
                            ? 'Due ${DecimalMoneyMath.formatPaisa(c.currentBalancePaisa, symbol: curr.symbol)}'
                            : 'Settled',
                        tone: c.currentBalancePaisa > 0
                            ? HishabStatusTone.warning
                            : HishabStatusTone.success,
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${c.phone ?? 'No phone'}${c.creditLimitPaisa > 0 ? ' · Limit ${DecimalMoneyMath.formatPaisa(c.creditLimitPaisa, symbol: curr.symbol)}' : ''}',
                    style: HishabTypography.captionMeta.copyWith(
                      color: context.hishabColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: HishabSpacing.xs),
                  Wrap(
                    spacing: HishabSpacing.xs,
                    runSpacing: HishabSpacing.xs,
                    alignment: WrapAlignment.end,
                    children: [
                      HishabSecondaryButton(
                        label: 'Edit',
                        compact: true,
                        onPressed: () async {
                          final saved = await showCustomerEditorDialog(
                            context: context,
                            ref: ref,
                            session: session,
                            existing: c,
                          );
                          if (saved != null) await _loadAll();
                        },
                      ),
                      HishabPrimaryButton(
                        label: 'Ledger / Collect',
                        compact: true,
                        icon: LucideIcons.bookOpen,
                        onPressed: () async {
                          final changed = await showCustomerLedgerDialog(
                            context: context,
                            ref: ref,
                            session: session,
                            customer: c,
                          );
                          if (changed == true) await _loadAll();
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
      ],
    );
  }

  Widget _buildSuppliersTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
  ) {
    final totalPayable = _suppliers.fold<int>(
      0,
      (sum, s) => sum + (s.currentPayablePaisa > 0 ? s.currentPayablePaisa : 0),
    );
    final owedCount = _suppliers.where((s) => s.currentPayablePaisa > 0).length;

    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _MetricCard(
              label: 'Suppliers',
              value: '${_suppliers.length}',
              icon: LucideIcons.truck,
            ),
            _MetricCard(
              label: 'Total Payable (Owed)',
              value: DecimalMoneyMath.formatPaisa(
                totalPayable,
                symbol: curr.symbol,
              ),
              icon: LucideIcons.landmark,
              tone: totalPayable > 0
                  ? HishabStatusTone.warning
                  : HishabStatusTone.success,
            ),
            _MetricCard(
              label: 'Suppliers With Payable',
              value: '$owedCount',
              icon: LucideIcons.fileWarning,
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: HishabSpacing.xs,
              runSpacing: HishabSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 240,
                  child: HishabSearchField(
                    hintText: 'Search supplier or phone...',
                    controller: _supSearchCtrl,
                    onChanged: (_) => _loadAll(),
                    onClear: () {
                      _supSearchCtrl.clear();
                      _loadAll();
                    },
                  ),
                ),
                FilterChip(
                  label: const Text('Payable Only'),
                  selected: _supPayableOnly,
                  onSelected: (v) {
                    setState(() => _supPayableOnly = v);
                    _loadAll();
                  },
                ),
              ],
            ),
            HishabPrimaryButton(
              label: 'Add Supplier',
              icon: LucideIcons.plus,
              onPressed: () async {
                final saved = await showSupplierEditorDialog(
                  context: context,
                  ref: ref,
                  session: session,
                );
                if (saved != null) await _loadAll();
              },
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        if (_suppliers.isEmpty)
          HishabEmptyState(
            title: 'No suppliers recorded yet',
            message: 'Register wholesale vendors and distributors to receive purchases and track payables.',
            actionLabel: 'Add Supplier',
            onAction: () async {
              final saved = await showSupplierEditorDialog(
                context: context,
                ref: ref,
                session: session,
              );
              if (saved != null) await _loadAll();
            },
          )
        else
          for (final s in _suppliers) ...[
            HishabCard(
              padding: const EdgeInsets.all(HishabSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: HishabSpacing.xs,
                    runSpacing: HishabSpacing.xxs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(s.name, style: HishabTypography.bodyStrong),
                      HishabStatusBadge(
                        label: s.currentPayablePaisa > 0
                            ? 'Payable ${DecimalMoneyMath.formatPaisa(s.currentPayablePaisa, symbol: curr.symbol)}'
                            : 'Settled',
                        tone: s.currentPayablePaisa > 0
                            ? HishabStatusTone.warning
                            : HishabStatusTone.success,
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (s.contactPerson != null) s.contactPerson!,
                      if (s.phone != null) s.phone!,
                      if (s.taxId != null) 'BIN: ${s.taxId!}',
                    ].join(' · '),
                    style: HishabTypography.captionMeta.copyWith(
                      color: context.hishabColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: HishabSpacing.xs),
                  Wrap(
                    spacing: HishabSpacing.xs,
                    runSpacing: HishabSpacing.xs,
                    alignment: WrapAlignment.end,
                    children: [
                      HishabSecondaryButton(
                        label: 'Edit',
                        compact: true,
                        onPressed: () async {
                          final saved = await showSupplierEditorDialog(
                            context: context,
                            ref: ref,
                            session: session,
                            existing: s,
                          );
                          if (saved != null) await _loadAll();
                        },
                      ),
                      HishabPrimaryButton(
                        label: 'Ledger & Pay',
                        compact: true,
                        icon: LucideIcons.wallet,
                        onPressed: () async {
                          final changed = await showSupplierLedgerDialog(
                            context: context,
                            ref: ref,
                            session: session,
                            supplier: s,
                          );
                          if (changed == true) await _loadAll();
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
      ],
    );
  }

  Widget _buildPurchasesTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
  ) {
    final totalPurchaseVal = _purchases.fold<int>(
      0,
      (sum, p) => sum + p.totalPaisa,
    );
    final totalPurDue = _purchases.fold<int>(0, (sum, p) => sum + p.duePaisa);

    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _MetricCard(
              label: 'Purchase Bills',
              value: '${_purchases.length}',
              icon: LucideIcons.fileSpreadsheet,
            ),
            _MetricCard(
              label: 'Total Purchase Value',
              value: DecimalMoneyMath.formatPaisa(
                totalPurchaseVal,
                symbol: curr.symbol,
              ),
              icon: LucideIcons.packagePlus,
            ),
            _MetricCard(
              label: 'Unpaid Supplier Bills',
              value: DecimalMoneyMath.formatPaisa(
                totalPurDue,
                symbol: curr.symbol,
              ),
              icon: LucideIcons.clock,
              tone: totalPurDue > 0
                  ? HishabStatusTone.warning
                  : HishabStatusTone.success,
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.xs,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Purchase Invoices (GRN)',
              style: HishabTypography.sectionHeader,
            ),
            HishabPrimaryButton(
              label: 'New Purchase / GRN',
              icon: LucideIcons.packageCheck,
              onPressed: _suppliers.isEmpty || _products.isEmpty
                  ? null
                  : () async {
                      final created = await showPurchaseCreateDialog(
                        context: context,
                        ref: ref,
                        session: session,
                        suppliers: _suppliers,
                        products: _products,
                      );
                      if (created != null) await _loadAll();
                    },
            ),
          ],
        ),
        if (_suppliers.isEmpty || _products.isEmpty) ...[
          const SizedBox(height: HishabSpacing.xs),
          Text(
            _suppliers.isEmpty
                ? 'Add a supplier in the Suppliers tab first before creating a purchase.'
                : 'Add products in Inventory first before receiving stock.',
            style: HishabTypography.captionMeta.copyWith(
              color: context.hishabColors.warningText,
            ),
          ),
        ],
        const SizedBox(height: HishabSpacing.sm),
        if (_purchases.isEmpty)
          const HishabEmptyState(
            title: 'No purchase invoices yet',
            message: 'Receive goods from suppliers to update Moving Weighted Average Cost cleanly.',
          )
        else
          for (final p in _purchases) ...[
            HishabCard(
              padding: const EdgeInsets.all(HishabSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${p.purchaseNumber} · ${p.supplierName}',
                          style: HishabTypography.bodyStrong,
                        ),
                      ),
                      HishabStatusBadge(
                        label: p.status.displayName,
                        tone: p.duePaisa == 0
                            ? HishabStatusTone.success
                            : HishabStatusTone.warning,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${p.storeName} · ${p.items.length} line(s) · ${DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(p.purchasedAtMs, isUtc: true).toLocal())}${p.supplierInvoiceNo != null ? ' · Ref: ${p.supplierInvoiceNo}' : ''}',
                    style: HishabTypography.captionMeta.copyWith(
                      color: context.hishabColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: HishabSpacing.xs),
                  Wrap(
                    spacing: HishabSpacing.md,
                    runSpacing: HishabSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Total: ${DecimalMoneyMath.formatPaisa(p.totalPaisa, symbol: curr.symbol)}',
                        style: HishabTypography.numericCell,
                      ),
                      Text(
                        'Paid: ${DecimalMoneyMath.formatPaisa(p.paidPaisa, symbol: curr.symbol)}',
                        style: HishabTypography.captionMeta.copyWith(
                          color: context.hishabColors.success,
                        ),
                      ),
                      if (p.duePaisa > 0)
                        Text(
                          'Due: ${DecimalMoneyMath.formatPaisa(p.duePaisa, symbol: curr.symbol)}',
                          style: HishabTypography.captionMeta.copyWith(
                            color: context.hishabColors.warningText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (p.duePaisa > 0 &&
                          session.hasPermission(
                            HishabPermission.supplierManage,
                          ))
                        HishabSecondaryButton(
                          label: 'Pay Due',
                          compact: true,
                          onPressed: () async {
                            final sup = _suppliers
                                .where((s) => s.id == p.supplierId)
                                .firstOrNull;
                            if (sup == null) return;
                            final changed = await showSupplierLedgerDialog(
                              context: context,
                              ref: ref,
                              session: session,
                              supplier: sup,
                              targetPurchaseId: p.id,
                            );
                            if (changed == true) await _loadAll();
                          },
                        ),
                      if (p.items.any((i) => i.returnableQtyScaled > 0))
                        HishabSecondaryButton(
                          label: 'Return Items',
                          compact: true,
                          onPressed: () async {
                            final ret = await showPurchaseReturnDialog(
                              context: context,
                              ref: ref,
                              session: session,
                              purchase: p,
                            );
                            if (ret != null) await _loadAll();
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
        if (_purchaseReturns.isNotEmpty) ...[
          const SizedBox(height: HishabSpacing.md),
          Text('Purchase Returns', style: HishabTypography.sectionHeader),
          const SizedBox(height: HishabSpacing.xs),
          for (final pr in _purchaseReturns) ...[
            HishabCard(
              padding: const EdgeInsets.all(HishabSpacing.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${pr.returnNumber} · ${pr.supplierName}',
                          style: HishabTypography.bodyStrong,
                        ),
                        Text(
                          'Settlement: ${pr.settlementMethod} · Reason: ${pr.reason}',
                          style: HishabTypography.captionMeta.copyWith(
                            color: context.hishabColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    DecimalMoneyMath.formatPaisa(
                      pr.totalRefundPaisa,
                      symbol: curr.symbol,
                    ),
                    style: HishabTypography.numericCell,
                  ),
                ],
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
        ],
      ],
    );
  }

  Widget _buildExpensesTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
  ) {
    final activeExps = _expenses.where((e) => !e.isReversed).toList();
    final totalActive = activeExps.fold<int>(0, (s, e) => s + e.amountPaisa);
    final drawerCount = activeExps.where((e) => e.paidFromCashDrawer).length;
    final canManage = session.hasPermission(HishabPermission.expenseManage);

    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _MetricCard(
              label: 'Active Operating Expenses',
              value: DecimalMoneyMath.formatPaisa(
                totalActive,
                symbol: curr.symbol,
              ),
              icon: LucideIcons.receipt,
              tone: HishabStatusTone.primary,
            ),
            _MetricCard(
              label: 'Active Vouchers',
              value: '${activeExps.length}',
              icon: LucideIcons.fileText,
            ),
            _MetricCard(
              label: 'From Cash Drawer',
              value: '$drawerCount',
              icon: LucideIcons.banknote,
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        Wrap(
          spacing: HishabSpacing.xs,
          runSpacing: HishabSpacing.xs,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Expense Vouchers', style: HishabTypography.sectionHeader),
            Wrap(
              spacing: HishabSpacing.xs,
              children: [
                if (canManage)
                  HishabSecondaryButton(
                    label: 'Add Category',
                    icon: LucideIcons.folderPlus,
                    compact: true,
                    onPressed: () => _openCreateExpenseCategory(session),
                  ),
                HishabPrimaryButton(
                  label: 'Record Expense',
                  icon: LucideIcons.plus,
                  onPressed: _expenseCategories.isEmpty
                      ? null
                      : () async {
                          final exp = await showRecordExpenseDialog(
                            context: context,
                            ref: ref,
                            session: session,
                            categories: _expenseCategories,
                          );
                          if (exp != null) await _loadAll();
                        },
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.sm),
        if (_expenses.isEmpty)
          HishabEmptyState(
            title: 'No expenses recorded yet',
            message: 'Track rent, utilities, salaries, transport, and supplies to compute accurate Net Profit.',
            actionLabel: 'Record Expense',
            onAction: _expenseCategories.isEmpty
                ? null
                : () async {
                    final exp = await showRecordExpenseDialog(
                      context: context,
                      ref: ref,
                      session: session,
                      categories: _expenseCategories,
                    );
                    if (exp != null) await _loadAll();
                  },
          )
        else
          for (final e in _expenses) ...[
            HishabCard(
              padding: const EdgeInsets.all(HishabSpacing.sm),
              borderColor: e.isReversed
                  ? context.hishabColors.error.withValues(alpha: 0.35)
                  : null,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: HishabSpacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(e.title, style: HishabTypography.bodyStrong),
                            HishabStatusBadge(
                              label: e.categoryName,
                              tone: HishabStatusTone.neutral,
                            ),
                            if (e.paidFromCashDrawer)
                              const HishabStatusBadge(
                                label: 'Cash Drawer',
                                tone: HishabStatusTone.warning,
                              ),
                            if (e.isReversed)
                              const HishabStatusBadge(
                                label: 'Reversed',
                                tone: HishabStatusTone.error,
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${e.storeName} · ${e.paymentMethod.displayName} · ${DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.fromMillisecondsSinceEpoch(e.incurredAtMs, isUtc: true).toLocal())}${e.reversedReason != null ? ' · Reversed: ${e.reversedReason}' : ''}',
                          style: HishabTypography.captionMeta.copyWith(
                            color: context.hishabColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        DecimalMoneyMath.formatPaisa(
                          e.amountPaisa,
                          symbol: curr.symbol,
                        ),
                        style: HishabTypography.numericCell.copyWith(
                          decoration: e.isReversed
                              ? TextDecoration.lineThrough
                              : null,
                          color: e.isReversed
                              ? context.hishabColors.textMuted
                              : context.hishabColors.error,
                        ),
                      ),
                      if (canManage && !e.isReversed) ...[
                        const SizedBox(height: 4),
                        HishabSecondaryButton(
                          label: 'Reverse',
                          compact: true,
                          onPressed: () => _reverseExpenseFlow(session, e),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: HishabSpacing.xs),
          ],
      ],
    );
  }

  Widget _buildPaymentHistoryTab(
    AuthenticatedStaffSession session,
    RegionalCurrency curr,
  ) {
    final permittedCategories = PaymentHistoryCategory.values.where((c) {
      if (c == PaymentHistoryCategory.purchasePayment ||
          c == PaymentHistoryCategory.purchaseReturnRefund) {
        return session.hasPermission(HishabPermission.purchaseViewCreate);
      }
      if (c == PaymentHistoryCategory.supplierPayment) {
        return session.hasPermission(HishabPermission.supplierManage);
      }
      if (c == PaymentHistoryCategory.expenseOutflow) {
        return session.hasPermission(HishabPermission.expenseCreate) ||
            session.hasPermission(HishabPermission.expenseManage);
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            SizedBox(
              width: 220,
              child: HishabDropdownField<PaymentHistoryCategory?>(
                label: 'Category',
                value: _payCategoryFilter,
                items: [
                  const DropdownMenuItem<PaymentHistoryCategory?>(
                    value: null,
                    child: Text('All Categories'),
                  ),
                  ...permittedCategories.map(
                    (c) => DropdownMenuItem<PaymentHistoryCategory?>(
                      value: c,
                      child: Text(c.displayName),
                    ),
                  ),
                ],
                onChanged: (v) {
                  setState(() => _payCategoryFilter = v);
                  _loadAll();
                },
              ),
            ),
            SizedBox(
              width: 190,
              child: HishabDropdownField<PosPaymentMethod?>(
                label: 'Tender Method',
                value: _payMethodFilter,
                items: [
                  const DropdownMenuItem<PosPaymentMethod?>(
                    value: null,
                    child: Text('All Methods'),
                  ),
                  ...PosPaymentMethod.values
                      .where((m) => m.isImmediateTender)
                      .map(
                        (m) => DropdownMenuItem<PosPaymentMethod?>(
                          value: m,
                          child: Text(m.displayName),
                        ),
                      ),
                ],
                onChanged: (v) {
                  setState(() => _payMethodFilter = v);
                  _loadAll();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        Expanded(
          child: _paymentHistory.isEmpty
              ? const HishabEmptyState(
                  title: 'No matching payment movements',
                  message: 'Sales collections, refunds, customer dues, purchases, supplier settlements, and expenses appear here.',
                )
              : ListView.separated(
                  itemCount: _paymentHistory.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: HishabSpacing.xs),
                  itemBuilder: (_, idx) {
                    final item = _paymentHistory[idx];
                    final colors = context.hishabColors;
                    final dt = DateFormat('dd MMM yyyy, hh:mm a').format(
                      DateTime.fromMillisecondsSinceEpoch(
                        item.occurredAtMs,
                        isUtc: true,
                      ).toLocal(),
                    );
                    return HishabCard(
                      padding: const EdgeInsets.all(HishabSpacing.sm),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: item.isInflow
                                  ? colors.successTint
                                  : colors.errorTint,
                              borderRadius: BorderRadius.circular(
                                HishabRadius.sm,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              item.isInflow
                                  ? LucideIcons.arrowDownLeft
                                  : LucideIcons.arrowUpRight,
                              size: 16,
                              color: item.isInflow
                                  ? colors.success
                                  : colors.error,
                            ),
                          ),
                          const SizedBox(width: HishabSpacing.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: HishabSpacing.xs,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      '${item.partyName} · ${item.referenceLabel}',
                                      style: HishabTypography.bodyStrong,
                                    ),
                                    HishabStatusBadge(
                                      label: item.category.displayName,
                                      tone: HishabStatusTone.neutral,
                                    ),
                                    HishabStatusBadge(
                                      label: item.method.displayName,
                                      tone: HishabStatusTone.primary,
                                    ),
                                    if (item.paidFromOrToCashDrawer)
                                      const HishabStatusBadge(
                                        label: 'Cash Drawer',
                                        tone: HishabStatusTone.warning,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$dt${item.transactionRef != null ? ' · Ref: ${item.transactionRef}' : ''}${item.notes != null ? ' · ${item.notes}' : ''}',
                                  style: HishabTypography.captionMeta.copyWith(
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '${item.isInflow ? '+' : '-'}${DecimalMoneyMath.formatPaisa(item.amountPaisa, symbol: curr.symbol)}',
                            style: HishabTypography.numericCell.copyWith(
                              color: item.isInflow
                                  ? colors.success
                                  : colors.error,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
    this.tone = HishabStatusTone.neutral,
  });

  final String label;
  final String value;
  final IconData icon;
  final HishabStatusTone tone;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final valColor = switch (tone) {
      HishabStatusTone.success => colors.success,
      HishabStatusTone.warning => colors.warningText,
      HishabStatusTone.error => colors.error,
      HishabStatusTone.primary => colors.primary,
      HishabStatusTone.neutral => colors.textDark,
    };

    return SizedBox(
      width: 230,
      child: HishabCard(
        padding: const EdgeInsets.all(HishabSpacing.sm),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: colors.primaryTint,
                borderRadius: BorderRadius.circular(HishabRadius.sm),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 18, color: colors.primary),
            ),
            const SizedBox(width: HishabSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HishabTypography.captionMeta.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HishabTypography.sectionHeader.copyWith(
                      color: valColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
