import 'package:drift/drift.dart';

import '../../../core/domain/catalog_inventory_models.dart';
import '../../../core/domain/finance_models.dart';
import '../../../core/domain/pos_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/reporting_models.dart';
import '../../../core/domain/sync_models.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../database/app_database.dart';
import 'catalog_inventory_repository.dart';
import 'finance_purchasing_repository.dart';

/// Decimal-safe reporting & analytics engine enforcing strict RBAC and store
/// boundary authorization at the query layer.
class ReportingAnalyticsRepository {
  ReportingAnalyticsRepository({
    required this._db,
    CatalogInventoryRepository? catalogRepo,
    FinancePurchasingRepository? financeRepo,
    int Function()? clockUtcMs,
  }) : _catalogRepo = catalogRepo ?? CatalogInventoryRepository(db: _db),
       _financeRepo = financeRepo ?? FinancePurchasingRepository(db: _db),
       _clockUtcMs =
           clockUtcMs ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch);

  final AppDatabase _db;
  final CatalogInventoryRepository _catalogRepo;
  final FinancePurchasingRepository _financeRepo;
  final int Function() _clockUtcMs;

  static DashboardWorkspaceRole resolveWorkspaceRole(
    AuthenticatedStaffSession session,
  ) {
    final sys = session.role.systemRole;
    if (sys == SystemRoleCode.owner || sys == SystemRoleCode.admin) {
      return DashboardWorkspaceRole.owner;
    }
    if (session.hasPermission(HishabPermission.reportProfitMargin) &&
        (session.hasPermission(HishabPermission.businessSettingsManage) ||
            session.hasPermission(HishabPermission.storeManage) ||
            session.hasPermission(HishabPermission.staffManage))) {
      return DashboardWorkspaceRole.owner;
    }
    if (sys == SystemRoleCode.manager ||
        session.hasPermission(HishabPermission.reportSalesOperational) ||
        session.hasPermission(HishabPermission.inventoryAdjust) ||
        session.hasPermission(HishabPermission.posShiftViewAll)) {
      return DashboardWorkspaceRole.manager;
    }
    return DashboardWorkspaceRole.cashier;
  }

  static bool hasBusinessWideStoreScope(AuthenticatedStaffSession session) {
    return session.staffUser.canAccessAllStores ||
        session.role.systemRole == SystemRoleCode.owner ||
        session.role.systemRole == SystemRoleCode.admin;
  }

  Future<List<Store>> _resolveAllowedStores(
    AuthenticatedStaffSession session,
    String? requestedStoreId,
  ) async {
    final allStores =
        await (_db.select(_db.stores)
              ..where(
                (s) =>
                    s.businessId.equals(session.business.id) &
                    s.deletedAt.isNull(),
              )
              ..orderBy([
                (s) => OrderingTerm.desc(s.isDefault),
                (s) => OrderingTerm.asc(s.createdAt),
              ]))
            .get();

    if (requestedStoreId != null) {
      if (!session.canAccessStore(requestedStoreId)) {
        throw PermissionDeniedException(
          HishabPermission.storeManage,
          'Staff "${session.staffUser.username}" does not have access to store $requestedStoreId',
        );
      }
      final match = allStores.where((s) => s.id == requestedStoreId).toList();
      if (match.isEmpty) {
        throw PermissionDeniedException(
          HishabPermission.storeManage,
          'Store $requestedStoreId not found in business',
        );
      }
      return match;
    }

    if (hasBusinessWideStoreScope(session)) {
      return allStores;
    }
    final assignedSet = session.accessibleStores.map((s) => s.id).toSet();
    return allStores.where((s) => assignedSet.contains(s.id)).toList();
  }

  // ---------------------------------------------------------------------------
  // Role Dashboards: Owner / Manager / Cashier
  // ---------------------------------------------------------------------------

  Future<DashboardSnapshot> getDashboardSnapshot({
    required AuthenticatedStaffSession session,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    final roleMode = resolveWorkspaceRole(session);
    final allowedStores = await _resolveAllowedStores(session, storeId);
    final allowedStoreIds = allowedStores.map((s) => s.id).toSet();
    final isConsolidated = storeId == null && allowedStores.length > 1;
    final startMs = fromMs ?? 0;
    final endMs = toMs ?? 9223372036854775807;

    final pendingOutboxRows =
        await (_db.select(_db.syncOutbox)..where(
              (o) =>
                  o.businessId.equals(session.business.id) &
                  o.status.isIn(const ['pending', 'in_flight', 'retry_wait']),
            ))
            .get();
    final unresolvedConflictsRows =
        await (_db.select(_db.syncConflicts)..where(
              (c) =>
                  c.businessId.equals(session.business.id) &
                  c.resolutionStatus.equals(
                    SyncConflictResolutionStatus.unresolved.code,
                  ),
            ))
            .get();

    final lowStockAlerts =
        session.hasPermission(HishabPermission.inventoryViewStock)
        ? await _catalogRepo.listLowStockAlerts(
            session: session,
            storeId:
                storeId ??
                (hasBusinessWideStoreScope(session)
                    ? null
                    : session.activeStore.id),
          )
        : const <LowStockAlertItem>[];
    final scopedLowStock = lowStockAlerts
        .where((a) => allowedStoreIds.contains(a.storeId))
        .toList();

    final expiryAlerts =
        session.hasPermission(HishabPermission.inventoryViewStock)
        ? await _catalogRepo.listExpiryAlerts(
            session: session,
            storeId:
                storeId ??
                (hasBusinessWideStoreScope(session)
                    ? null
                    : session.activeStore.id),
            withinDays: 30,
          )
        : const <ExpiryAlertItem>[];
    final scopedExpiry = expiryAlerts
        .where((a) => allowedStoreIds.contains(a.storeId))
        .toList();

    final openShiftsAll =
        await (_db.select(_db.cashShifts)..where(
              (s) =>
                  s.businessId.equals(session.business.id) &
                  s.status.equals(CashShiftStatus.open.code),
            ))
            .get();
    final scopedOpenShifts = openShiftsAll
        .where((s) => allowedStoreIds.contains(s.storeId))
        .toList();
    final ownShiftRow = scopedOpenShifts
        .where((s) => s.deviceId == session.device.id)
        .firstOrNull;
    final activeOwnShift = ownShiftRow == null ? null : _mapShift(ownShiftRow);

    if (roleMode == DashboardWorkspaceRole.cashier) {
      // Strictly scoped Cashier counter metrics: NO profit, COGS, expenses, suppliers, or business totals
      final ownSales =
          await (_db.select(_db.sales)
                ..where(
                  (s) =>
                      s.businessId.equals(session.business.id) &
                      s.storeId.equals(session.activeStore.id) &
                      s.cashierUserId.equals(session.staffUser.id) &
                      s.soldAt.isBiggerOrEqualValue(startMs) &
                      s.soldAt.isSmallerOrEqualValue(endMs) &
                      s.syncState.equals(SaleSyncState.rejected.code).not(),
                )
                ..orderBy([(s) => OrderingTerm.desc(s.soldAt)]))
              .get();

      var billed = 0;
      var netExTax = 0;
      final saleIds = <String>[];
      final storeName = session.activeStore.name;
      for (final s in ownSales) {
        billed += s.totalPaisa;
        netExTax += s.taxInclusive
            ? (s.subtotalPaisa - s.discountPaisa - s.taxPaisa)
            : (s.subtotalPaisa - s.discountPaisa);
        saleIds.add(s.id);
      }

      final returnsByCashier =
          await (_db.select(_db.saleReturns)..where(
                (r) =>
                    r.businessId.equals(session.business.id) &
                    r.storeId.equals(session.activeStore.id) &
                    r.cashierUserId.equals(session.staffUser.id) &
                    r.createdAt.isBiggerOrEqualValue(startMs) &
                    r.createdAt.isSmallerOrEqualValue(endMs),
              ))
              .get();
      for (final r in returnsByCashier) {
        netExTax -= r.subtotalRefundPaisa;
      }

      final methodBuckets =
          <PosPaymentMethod, ({int inP, int outP, int cnt})>{};
      if (saleIds.isNotEmpty) {
        final payments =
            await (_db.select(_db.salePayments)..where(
                  (p) =>
                      p.businessId.equals(session.business.id) &
                      p.saleId.isIn(saleIds),
                ))
                .get();
        for (final p in payments) {
          final m = PosPaymentMethod.fromCode(p.paymentMethod);
          final prev = methodBuckets[m] ?? (inP: 0, outP: 0, cnt: 0);
          methodBuckets[m] = (
            inP: prev.inP + p.amountPaisa,
            outP: prev.outP,
            cnt: prev.cnt + 1,
          );
        }
      }

      final avg = ownSales.isEmpty ? 0 : (billed ~/ ownSales.length);
      final recentRows = ownSales
          .take(25)
          .map(
            (s) => SalesReportRow(
              saleId: s.id,
              invoiceNumber: s.invoiceNumber,
              storeId: s.storeId,
              storeName: storeName,
              cashierUserId: s.cashierUserId,
              cashierName: session.staffUser.fullName,
              customerName: s.customerNameSnapshot ?? 'Walk-in Customer',
              status: SaleStatus.fromCode(s.status),
              syncState: SaleSyncState.fromCode(s.syncState),
              grossExTaxPaisa: s.taxInclusive
                  ? (s.subtotalPaisa - s.discountPaisa - s.taxPaisa)
                  : (s.subtotalPaisa - s.discountPaisa),
              discountPaisa: s.discountPaisa,
              taxPaisa: s.taxPaisa,
              totalBilledPaisa: s.totalPaisa,
              paidPaisa: s.paidPaisa,
              duePaisa: s.duePaisa,
              soldAtMs: s.soldAt,
            ),
          )
          .toList();

      return DashboardSnapshot(
        workspaceRole: DashboardWorkspaceRole.cashier,
        activeStoreId: session.activeStore.id,
        activeStoreName: storeName,
        isConsolidatedAllStores: false,
        salesCount: ownSales.length,
        totalBilledInclTaxPaisa: billed,
        netRevenueExTaxPaisa: netExTax,
        averageTicketPaisa: avg,
        // All owner/cost metrics intentionally null for Cashier
        netCogsPaisa: null,
        grossProfitPaisa: null,
        operatingExpensesPaisa: null,
        netProfitPaisa: null,
        customerReceivablePaisa: null,
        supplierPayablePaisa: null,
        inventoryCostValuationPaisa: null,
        lowStockCount: scopedLowStock.length,
        expiryAlertCount: scopedExpiry.length,
        pendingSyncOutboxCount: pendingOutboxRows
            .where((o) => o.deviceId == session.device.id)
            .length,
        unresolvedConflictsCount: unresolvedConflictsRows
            .where((c) => c.deviceId == session.device.id)
            .length,
        openShiftsCount: ownShiftRow == null ? 0 : 1,
        activeOwnShift: activeOwnShift,
        paymentMix: _sortMethodMap(methodBuckets),
        storeBreakdown: const <StorePerformanceRow>[],
        bestMovers: const <ProductPerformanceRow>[],
        slowMovers: const <ProductPerformanceRow>[],
        lowStockAlerts: scopedLowStock.take(15).toList(),
        expiryAlerts: scopedExpiry.take(15).toList(),
        recentSales: recentRows,
        recentActivity: const <StaffActivityLogEntry>[],
      );
    }

    // Owner or Manager Dashboard (operational + cost/profit only if permitted)
    final effectiveStoreId =
        storeId ??
        (hasBusinessWideStoreScope(session) ? null : session.activeStore.id);
    final salesReport = await getSalesReport(
      session: session,
      storeId: effectiveStoreId,
      fromMs: fromMs,
      toMs: toMs,
    );
    final prodPerf = await getProductPerformanceReport(
      session: session,
      storeId: effectiveStoreId,
      fromMs: fromMs,
      toMs: toMs,
      limitPerGroup: 5,
    );

    final canFinancials =
        session.hasPermission(HishabPermission.reportProfitMargin) &&
        session.hasPermission(HishabPermission.catalogViewCost);

    ProfitAndLossReport? pnl;
    List<StorePerformanceRow> storeRows = const <StorePerformanceRow>[];
    if (canFinancials && isConsolidated) {
      final consolidated = await getConsolidatedBusinessReport(
        session: session,
        fromMs: fromMs,
        toMs: toMs,
      );
      pnl = consolidated.pnl;
      storeRows = consolidated.stores;
    } else if (canFinancials) {
      pnl = await _financeRepo.generateProfitAndLossReport(
        session: session,
        storeId: effectiveStoreId ?? allowedStores.first.id,
        fromMs: fromMs,
        toMs: toMs,
      );
      storeRows = [
        for (final st in allowedStores)
          await _buildStorePerformanceRow(
            session: session,
            store: st,
            fromMs: startMs,
            toMs: endMs,
            includeCostProfit: true,
          ),
      ];
    } else {
      storeRows = [
        for (final st in allowedStores)
          await _buildStorePerformanceRow(
            session: session,
            store: st,
            fromMs: startMs,
            toMs: endMs,
            includeCostProfit: false,
          ),
      ];
    }

    final recentActivity = session.hasPermission(HishabPermission.auditView)
        ? await listStaffActivityLogs(
            session: session,
            storeId: effectiveStoreId,
            limit: 12,
          )
        : const <StaffActivityLogEntry>[];

    return DashboardSnapshot(
      workspaceRole: roleMode,
      activeStoreId: effectiveStoreId,
      activeStoreName: isConsolidated
          ? 'All Stores (${allowedStores.length})'
          : (allowedStores.firstOrNull?.name ?? session.activeStore.name),
      isConsolidatedAllStores: isConsolidated,
      salesCount: salesReport.totalInvoices,
      totalBilledInclTaxPaisa: salesReport.totalBilledInclTaxPaisa,
      netRevenueExTaxPaisa: salesReport.netSalesExTaxPaisa,
      averageTicketPaisa: salesReport.averageInvoicePaisa,
      netCogsPaisa: pnl?.netCogsPaisa,
      grossProfitPaisa: pnl?.grossProfitPaisa,
      operatingExpensesPaisa: pnl?.operatingExpensesPaisa,
      netProfitPaisa: pnl?.netProfitAfterWriteOffsPaisa,
      customerReceivablePaisa: pnl?.customerReceivableBalancePaisa,
      supplierPayablePaisa: pnl?.supplierPayableBalancePaisa,
      inventoryCostValuationPaisa: pnl?.inventoryCostValuationPaisa,
      lowStockCount: scopedLowStock.length,
      expiryAlertCount: scopedExpiry.length,
      pendingSyncOutboxCount: pendingOutboxRows.length,
      unresolvedConflictsCount: unresolvedConflictsRows.length,
      openShiftsCount: scopedOpenShifts.length,
      activeOwnShift: activeOwnShift,
      paymentMix: salesReport.paymentMix,
      storeBreakdown: storeRows,
      bestMovers: prodPerf.bestMovingProducts,
      slowMovers: prodPerf.slowMovingProducts,
      lowStockAlerts: scopedLowStock.take(15).toList(),
      expiryAlerts: scopedExpiry.take(15).toList(),
      recentSales: salesReport.rows.take(25).toList(),
      recentActivity: recentActivity,
    );
  }

  // ---------------------------------------------------------------------------
  // Store-Level & Consolidated Business Reporting
  // ---------------------------------------------------------------------------

  Future<StorePerformanceRow> getStorePerformanceSummary({
    required AuthenticatedStaffSession session,
    required String storeId,
    int? fromMs,
    int? toMs,
  }) async {
    session.requirePermission(HishabPermission.reportSalesOperational);
    final stores = await _resolveAllowedStores(session, storeId);
    final canCostProfit =
        session.hasPermission(HishabPermission.reportProfitMargin) &&
        session.hasPermission(HishabPermission.catalogViewCost);
    return _buildStorePerformanceRow(
      session: session,
      store: stores.first,
      fromMs: fromMs ?? 0,
      toMs: toMs ?? 9223372036854775807,
      includeCostProfit: canCostProfit,
    );
  }

  Future<ConsolidatedBusinessReport> getConsolidatedBusinessReport({
    required AuthenticatedStaffSession session,
    int? fromMs,
    int? toMs,
  }) async {
    session.requirePermission(HishabPermission.reportProfitMargin);
    session.requirePermission(HishabPermission.catalogViewCost);
    if (!hasBusinessWideStoreScope(session)) {
      throw const PermissionDeniedException(
        HishabPermission.storeManage,
        'Consolidated multi-store reporting requires business-wide store scope',
      );
    }

    final startMs = fromMs ?? 0;
    final endMs = toMs ?? 9223372036854775807;
    final stores = await _resolveAllowedStores(session, null);

    final storeRows = <StorePerformanceRow>[];
    var totalVal = 0;
    for (final st in stores) {
      final row = await _buildStorePerformanceRow(
        session: session,
        store: st,
        fromMs: startMs,
        toMs: endMs,
        includeCostProfit: true,
      );
      storeRows.add(row);
      totalVal += row.inventoryCostValuationPaisa ?? 0;
    }

    final pnl = await _financeRepo.generateProfitAndLossReport(
      session: session,
      storeId: null,
      fromMs: fromMs,
      toMs: toMs,
    );
    final salesSummary = await getSalesReport(
      session: session,
      storeId: null,
      fromMs: fromMs,
      toMs: toMs,
    );
    final purchaseSummary = await getPurchaseReport(
      session: session,
      storeId: null,
      fromMs: fromMs,
      toMs: toMs,
    );

    return ConsolidatedBusinessReport(
      fromMs: startMs,
      toMs: endMs,
      storeCount: stores.length,
      stores: storeRows,
      pnl: pnl,
      totalSalesCount: salesSummary.totalInvoices,
      totalReturnsCount: pnl.returnsCount,
      totalPurchasesCount: purchaseSummary.totalPurchasesCount,
      totalPurchasesPaisa: purchaseSummary.netPurchasesPaisa,
      totalInventoryCostValuationPaisa: totalVal,
      paymentBreakdown: salesSummary.paymentMix,
    );
  }

  Future<StorePerformanceRow> _buildStorePerformanceRow({
    required AuthenticatedStaffSession session,
    required Store store,
    required int fromMs,
    required int toMs,
    required bool includeCostProfit,
  }) async {
    final sales =
        await (_db.select(_db.sales)..where(
              (s) =>
                  s.businessId.equals(session.business.id) &
                  s.storeId.equals(store.id) &
                  s.soldAt.isBiggerOrEqualValue(fromMs) &
                  s.soldAt.isSmallerOrEqualValue(toMs) &
                  s.syncState.equals(SaleSyncState.rejected.code).not(),
            ))
            .get();
    final returns =
        await (_db.select(_db.saleReturns)..where(
              (r) =>
                  r.businessId.equals(session.business.id) &
                  r.storeId.equals(store.id) &
                  r.createdAt.isBiggerOrEqualValue(fromMs) &
                  r.createdAt.isSmallerOrEqualValue(toMs),
            ))
            .get();

    var grossBilled = 0;
    var grossExTax = 0;
    for (final s in sales) {
      grossBilled += s.totalPaisa;
      grossExTax += s.taxInclusive
          ? (s.subtotalPaisa - s.discountPaisa - s.taxPaisa)
          : (s.subtotalPaisa - s.discountPaisa);
    }
    var returnsExTax = 0;
    for (final r in returns) {
      returnsExTax += r.subtotalRefundPaisa;
    }

    final openShifts =
        await (_db.select(_db.cashShifts)..where(
              (sh) =>
                  sh.businessId.equals(session.business.id) &
                  sh.storeId.equals(store.id) &
                  sh.status.equals(CashShiftStatus.open.code),
            ))
            .get();
    final lowStockAlerts = await _catalogRepo.listLowStockAlerts(
      session: session,
      storeId: store.id,
    );

    if (!includeCostProfit) {
      return StorePerformanceRow(
        storeId: store.id,
        storeName: store.name,
        storeCode: store.code,
        salesCount: sales.length,
        returnsCount: returns.length,
        grossBilledPaisa: grossBilled,
        netRevenueExTaxPaisa: grossExTax - returnsExTax,
        cogsPaisa: null,
        grossProfitPaisa: null,
        operatingExpensesPaisa: null,
        netProfitPaisa: null,
        inventoryCostValuationPaisa: null,
        openShiftsCount: openShifts.length,
        lowStockCount: lowStockAlerts.length,
      );
    }

    final pnl = await _financeRepo.generateProfitAndLossReport(
      session: session,
      storeId: store.id,
      fromMs: fromMs,
      toMs: toMs,
    );

    return StorePerformanceRow(
      storeId: store.id,
      storeName: store.name,
      storeCode: store.code,
      salesCount: sales.length,
      returnsCount: returns.length,
      grossBilledPaisa: grossBilled,
      netRevenueExTaxPaisa: pnl.netRevenuePaisa,
      cogsPaisa: pnl.netCogsPaisa,
      grossProfitPaisa: pnl.grossProfitPaisa,
      operatingExpensesPaisa: pnl.operatingExpensesPaisa,
      netProfitPaisa: pnl.netProfitAfterWriteOffsPaisa,
      inventoryCostValuationPaisa: pnl.inventoryCostValuationPaisa,
      openShiftsCount: openShifts.length,
      lowStockCount: lowStockAlerts.length,
    );
  }

  // ---------------------------------------------------------------------------
  // Product Performance & Best / Slow-Moving Analysis
  // ---------------------------------------------------------------------------

  Future<ProductPerformanceReport> getProductPerformanceReport({
    required AuthenticatedStaffSession session,
    String? storeId,
    int? fromMs,
    int? toMs,
    int limitPerGroup = 10,
  }) async {
    session.requirePermission(HishabPermission.reportSalesOperational);
    final allowedStores = await _resolveAllowedStores(session, storeId);
    final allowedStoreIds = allowedStores.map((s) => s.id).toSet();
    final startMs = fromMs ?? 0;
    final endMs = toMs ?? 9223372036854775807;

    final includeCostProfit =
        session.hasPermission(HishabPermission.reportProfitMargin) &&
        session.hasPermission(HishabPermission.catalogViewCost);

    final sales =
        await (_db.select(_db.sales)..where(
              (s) =>
                  s.businessId.equals(session.business.id) &
                  s.storeId.isIn(allowedStoreIds) &
                  s.soldAt.isBiggerOrEqualValue(startMs) &
                  s.soldAt.isSmallerOrEqualValue(endMs) &
                  s.syncState.equals(SaleSyncState.rejected.code).not(),
            ))
            .get();

    final products = await _catalogRepo.listProducts(
      session: session,
      storeId: storeId,
      activeOnly: true,
    );

    // Map every active variant -> mutable accumulator
    final accum = <String, _VariantPerfAccum>{};
    for (final p in products) {
      final onHand = p.storeStocks
          .where((s) => allowedStoreIds.contains(s.storeId))
          .fold<int>(0, (sum, s) => sum + s.onHandQtyScaled);
      for (final v in p.variants) {
        accum[v.id] = _VariantPerfAccum(
          productId: p.id,
          variantId: v.id,
          productName: p.name,
          variantName: v.variantName,
          sku: v.sku,
          categoryName: p.category?.name ?? 'Uncategorized',
          unitSymbol: p.baseUnit?.symbol ?? 'pcs',
          currentOnHandScaled: v.id == p.primaryVariant.id ? onHand : 0,
        );
      }
    }

    // Also inspect inventoryBalances directly for variant-accurate onHand
    final balRows =
        await (_db.select(_db.inventoryBalances)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.storeId.isIn(allowedStoreIds),
            ))
            .get();
    final onHandByVariant = <String, int>{};
    for (final b in balRows) {
      onHandByVariant[b.variantId] =
          (onHandByVariant[b.variantId] ?? 0) + b.onHandQtyScaled;
    }
    for (final entry in accum.entries) {
      entry.value.currentOnHandScaled = onHandByVariant[entry.key] ?? 0;
    }

    var manualNetExTax = 0;

    // 1. Allocate each Sale's ex-tax revenue across its SaleItems proportionally
    for (final s in sales) {
      final items = await (_db.select(
        _db.saleItems,
      )..where((i) => i.saleId.equals(s.id))).get();
      if (items.isEmpty) continue;

      final saleExTax = s.taxInclusive
          ? (s.subtotalPaisa - s.discountPaisa - s.taxPaisa)
          : (s.subtotalPaisa - s.discountPaisa);
      final weights = <int>[
        for (final it in items)
          (s.taxInclusive
                  ? (it.lineTotalPaisa - it.taxPaisa)
                  : it.lineTotalPaisa)
              .clamp(0, 9223372036854775807),
      ];
      final allocated = weights.every((w) => w == 0)
          ? DecimalMoneyMath.allocateProportionally(
              totalAmountPaisa: saleExTax,
              weights: List<int>.filled(items.length, 1),
            )
          : DecimalMoneyMath.allocateProportionally(
              totalAmountPaisa: saleExTax,
              weights: weights,
            );

      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        final lineExTax = allocated[i];
        if (it.isManualItem || it.variantId == null) {
          manualNetExTax += lineExTax;
          continue;
        }
        final vAcc = accum.putIfAbsent(
          it.variantId!,
          () => _VariantPerfAccum(
            productId: it.productId ?? it.variantId!,
            variantId: it.variantId!,
            productName: it.productNameSnapshot,
            variantName: it.variantNameSnapshot,
            sku: it.skuSnapshot ?? '-',
            categoryName: 'Catalog',
            unitSymbol: it.unitSymbolSnapshot,
            currentOnHandScaled: onHandByVariant[it.variantId!] ?? 0,
          ),
        );
        vAcc.unitsSoldScaled += it.baseQtyScaled;
        vAcc.grossSalesExTaxPaisa += lineExTax;
        vAcc.grossCogsPaisa += DecimalMoneyMath.lineValuePaisa(
          qtyScaled: it.baseQtyScaled,
          unitAmountPaisa: it.unitCostPaisa,
        );
      }
    }

    // 2. Subtract returns / voids cleanly
    final returns =
        await (_db.select(_db.saleReturns)..where(
              (r) =>
                  r.businessId.equals(session.business.id) &
                  r.storeId.isIn(allowedStoreIds) &
                  r.createdAt.isBiggerOrEqualValue(startMs) &
                  r.createdAt.isSmallerOrEqualValue(endMs),
            ))
            .get();
    for (final r in returns) {
      final retItems = await (_db.select(
        _db.saleReturnItems,
      )..where((ri) => ri.saleReturnId.equals(r.id))).get();
      if (retItems.isEmpty) {
        manualNetExTax -= r.subtotalRefundPaisa;
        continue;
      }
      final allocRetExTax = DecimalMoneyMath.allocateProportionally(
        totalAmountPaisa: r.subtotalRefundPaisa,
        weights: [
          for (final ri in retItems)
            ri.refundAmountPaisa > 0 ? ri.refundAmountPaisa : 1,
        ],
      );

      for (var i = 0; i < retItems.length; i++) {
        final ri = retItems[i];
        final origItem = await (_db.select(
          _db.saleItems,
        )..where((si) => si.id.equals(ri.saleItemId))).getSingleOrNull();
        final vId = ri.variantId ?? origItem?.variantId;
        if (origItem == null || origItem.isManualItem || vId == null) {
          manualNetExTax -= allocRetExTax[i];
          continue;
        }
        final vAcc = accum[vId];
        if (vAcc != null) {
          vAcc.unitsReturnedScaled += ri.baseQtyScaled;
          vAcc.returnsExTaxPaisa += allocRetExTax[i];
          if (ri.restockCondition == ReturnRestockCondition.restock.code) {
            vAcc.returnedRestockCogsPaisa += DecimalMoneyMath.lineValuePaisa(
              qtyScaled: ri.baseQtyScaled,
              unitAmountPaisa: origItem.unitCostPaisa,
            );
          }
        }
      }
    }

    // 3. Classify velocity (Best, Steady, Slow) deterministically
    final rawRows = accum.values.toList();
    final positiveSold =
        rawRows
            .map((r) => r.unitsSoldScaled - r.unitsReturnedScaled)
            .where((q) => q > 0)
            .toList()
          ..sort((a, b) => b.compareTo(a));
    final bestCutoff = positiveSold.isEmpty
        ? ScaledQty.scale
        : positiveSold[(positiveSold.length ~/ 3).clamp(
            0,
            positiveSold.length - 1,
          )];

    final allRows = <ProductPerformanceRow>[];
    var totalNetUnits = 0;
    var totalNetRev = manualNetExTax;
    var totalCogs = 0;

    for (final a in rawRows) {
      final netUnits = a.unitsSoldScaled - a.unitsReturnedScaled;
      final netRev = a.grossSalesExTaxPaisa - a.returnsExTaxPaisa;
      final netCogs = a.grossCogsPaisa - a.returnedRestockCogsPaisa;
      final gp = netRev - netCogs;
      final marginBps = DecimalMoneyMath.ratioBps(
        numeratorPaisa: gp,
        denominatorPaisa: netRev,
      );

      final ProductVelocityCategory velocity;
      if (netUnits <= 0) {
        velocity = ProductVelocityCategory.slow;
      } else if (netUnits >= bestCutoff) {
        velocity = ProductVelocityCategory.best;
      } else if (positiveSold.length >= 3 && netUnits <= positiveSold.last) {
        velocity = ProductVelocityCategory.slow;
      } else {
        velocity = ProductVelocityCategory.steady;
      }

      totalNetUnits += netUnits;
      totalNetRev += netRev;
      totalCogs += netCogs;

      allRows.add(
        ProductPerformanceRow(
          productId: a.productId,
          variantId: a.variantId,
          productName: a.productName,
          variantName: a.variantName,
          sku: a.sku,
          categoryName: a.categoryName,
          unitSymbol: a.unitSymbol,
          unitsSoldScaled: a.unitsSoldScaled,
          unitsReturnedScaled: a.unitsReturnedScaled,
          netUnitsSoldScaled: netUnits,
          currentOnHandScaled: a.currentOnHandScaled,
          grossSalesExTaxPaisa: a.grossSalesExTaxPaisa,
          returnsExTaxPaisa: a.returnsExTaxPaisa,
          netRevenueExTaxPaisa: netRev,
          cogsPaisa: includeCostProfit ? netCogs : null,
          grossProfitPaisa: includeCostProfit ? gp : null,
          marginBps: includeCostProfit ? marginBps : null,
          velocityCategory: velocity,
        ),
      );
    }

    final bestMovers = allRows.where((r) => r.netUnitsSoldScaled > 0).toList()
      ..sort((a, b) {
        final cmp = b.netUnitsSoldScaled.compareTo(a.netUnitsSoldScaled);
        return cmp != 0
            ? cmp
            : b.netRevenueExTaxPaisa.compareTo(a.netRevenueExTaxPaisa);
      });

    final slowMovers =
        allRows
            .where(
              (r) =>
                  r.velocityCategory == ProductVelocityCategory.slow ||
                  (r.netUnitsSoldScaled == 0 && r.currentOnHandScaled > 0),
            )
            .toList()
          ..sort((a, b) {
            final cmp = a.netUnitsSoldScaled.compareTo(b.netUnitsSoldScaled);
            return cmp != 0
                ? cmp
                : b.currentOnHandScaled.compareTo(a.currentOnHandScaled);
          });

    allRows.sort((a, b) {
      final cmp = b.netRevenueExTaxPaisa.compareTo(a.netRevenueExTaxPaisa);
      return cmp != 0
          ? cmp
          : b.netUnitsSoldScaled.compareTo(a.netUnitsSoldScaled);
    });

    return ProductPerformanceReport(
      fromMs: startMs,
      toMs: endMs,
      storeId: storeId,
      totalProductsEvaluated: allRows.length,
      bestMovingProducts: bestMovers.take(limitPerGroup).toList(),
      slowMovingProducts: slowMovers.take(limitPerGroup).toList(),
      allProductPerformance: allRows,
      totalNetUnitsSoldScaled: totalNetUnits,
      totalNetRevenueExTaxPaisa: totalNetRev,
      totalCogsPaisa: includeCostProfit ? totalCogs : null,
      totalGrossProfitPaisa: includeCostProfit
          ? (totalNetRev - totalCogs)
          : null,
      manualAndOtherNetRevenueExTaxPaisa: manualNetExTax,
    );
  }

  // ---------------------------------------------------------------------------
  // Sales Report
  // ---------------------------------------------------------------------------

  Future<SalesReportSummary> getSalesReport({
    required AuthenticatedStaffSession session,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    session.requirePermission(HishabPermission.reportSalesOperational);
    final allowedStores = await _resolveAllowedStores(session, storeId);
    final allowedStoreIds = allowedStores.map((s) => s.id).toSet();
    final storeNames = {for (final s in allowedStores) s.id: s.name};
    final startMs = fromMs ?? 0;
    final endMs = toMs ?? 9223372036854775807;

    final staffRows = await (_db.select(
      _db.staffUsers,
    )..where((u) => u.businessId.equals(session.business.id))).get();
    final staffNames = {for (final u in staffRows) u.id: u.fullName};

    final allSales =
        await (_db.select(_db.sales)
              ..where(
                (s) =>
                    s.businessId.equals(session.business.id) &
                    s.storeId.isIn(allowedStoreIds) &
                    s.soldAt.isBiggerOrEqualValue(startMs) &
                    s.soldAt.isSmallerOrEqualValue(endMs),
              )
              ..orderBy([(s) => OrderingTerm.desc(s.soldAt)]))
            .get();

    final rejectedCount = allSales
        .where((s) => s.syncState == SaleSyncState.rejected.code)
        .length;
    final activeSales = allSales
        .where((s) => s.syncState != SaleSyncState.rejected.code)
        .toList();

    final returns =
        await (_db.select(_db.saleReturns)..where(
              (r) =>
                  r.businessId.equals(session.business.id) &
                  r.storeId.isIn(allowedStoreIds) &
                  r.createdAt.isBiggerOrEqualValue(startMs) &
                  r.createdAt.isSmallerOrEqualValue(endMs),
            ))
            .get();

    var grossExTax = 0;
    var discountTotal = 0;
    var taxCollected = 0;
    var totalBilled = 0;
    var totalPaid = 0;
    var totalDue = 0;
    var voidedOrRet = 0;

    final cashierMap = <String, _CashierAccum>{};
    final saleIds = <String>[];
    final rows = <SalesReportRow>[];

    for (final s in activeSales) {
      final exTax = s.taxInclusive
          ? (s.subtotalPaisa - s.discountPaisa - s.taxPaisa)
          : (s.subtotalPaisa - s.discountPaisa);
      grossExTax += exTax;
      discountTotal += s.discountPaisa;
      taxCollected += s.taxPaisa;
      totalBilled += s.totalPaisa;
      totalPaid += s.paidPaisa;
      totalDue += s.duePaisa;
      saleIds.add(s.id);

      final status = SaleStatus.fromCode(s.status);
      if (status != SaleStatus.completed) {
        voidedOrRet++;
      }

      final cAcc = cashierMap.putIfAbsent(
        s.cashierUserId,
        () => _CashierAccum(
          staffUserId: s.cashierUserId,
          staffName: staffNames[s.cashierUserId] ?? 'Staff',
        ),
      );
      cAcc.invoicesCount++;
      cAcc.netSalesBilledPaisa += s.totalPaisa;
      cAcc.collectedPaisa += s.paidPaisa;
      cAcc.dueCreatedPaisa += s.duePaisa;

      rows.add(
        SalesReportRow(
          saleId: s.id,
          invoiceNumber: s.invoiceNumber,
          storeId: s.storeId,
          storeName: storeNames[s.storeId] ?? s.storeId,
          cashierUserId: s.cashierUserId,
          cashierName: staffNames[s.cashierUserId] ?? 'Staff',
          customerName: s.customerNameSnapshot ?? 'Walk-in Customer',
          status: status,
          syncState: SaleSyncState.fromCode(s.syncState),
          grossExTaxPaisa: exTax,
          discountPaisa: s.discountPaisa,
          taxPaisa: s.taxPaisa,
          totalBilledPaisa: s.totalPaisa,
          paidPaisa: s.paidPaisa,
          duePaisa: s.duePaisa,
          soldAtMs: s.soldAt,
        ),
      );
    }

    var returnsExTax = 0;
    for (final r in returns) {
      returnsExTax += r.subtotalRefundPaisa;
    }

    final payBuckets = <PosPaymentMethod, ({int inP, int outP, int cnt})>{};
    if (saleIds.isNotEmpty) {
      final pays =
          await (_db.select(_db.salePayments)..where(
                (p) =>
                    p.businessId.equals(session.business.id) &
                    p.saleId.isIn(saleIds),
              ))
              .get();
      for (final p in pays) {
        final m = PosPaymentMethod.fromCode(p.paymentMethod);
        final prev = payBuckets[m] ?? (inP: 0, outP: 0, cnt: 0);
        payBuckets[m] = (
          inP: prev.inP + p.amountPaisa,
          outP: prev.outP,
          cnt: prev.cnt + 1,
        );
      }
    }

    final cashierList =
        cashierMap.values
            .map(
              (c) => CashierSalesBreakdown(
                staffUserId: c.staffUserId,
                staffName: c.staffName,
                invoicesCount: c.invoicesCount,
                netSalesBilledPaisa: c.netSalesBilledPaisa,
                collectedPaisa: c.collectedPaisa,
                dueCreatedPaisa: c.dueCreatedPaisa,
              ),
            )
            .toList()
          ..sort(
            (a, b) => b.netSalesBilledPaisa.compareTo(a.netSalesBilledPaisa),
          );

    return SalesReportSummary(
      fromMs: startMs,
      toMs: endMs,
      storeId: storeId,
      totalInvoices: activeSales.length,
      voidedOrReturnedInvoices: voidedOrRet,
      rejectedSyncedCount: rejectedCount,
      grossSalesExTaxPaisa: grossExTax,
      returnsExTaxPaisa: returnsExTax,
      netSalesExTaxPaisa: grossExTax - returnsExTax,
      totalDiscountPaisa: discountTotal,
      totalTaxCollectedPaisa: taxCollected,
      totalBilledInclTaxPaisa: totalBilled,
      totalCollectedPaisa: totalPaid,
      totalDueCreatedPaisa: totalDue,
      averageInvoicePaisa: activeSales.isEmpty
          ? 0
          : (totalBilled ~/ activeSales.length),
      paymentMix: _sortMethodMap(payBuckets),
      cashierBreakdown: cashierList,
      rows: rows,
    );
  }

  // ---------------------------------------------------------------------------
  // Purchase Report
  // ---------------------------------------------------------------------------

  Future<PurchaseReportSummary> getPurchaseReport({
    required AuthenticatedStaffSession session,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    session.requirePermission(HishabPermission.purchaseViewCreate);
    session.requirePermission(HishabPermission.catalogViewCost);
    final allowedStores = await _resolveAllowedStores(session, storeId);
    final allowedStoreIds = allowedStores.map((s) => s.id).toSet();
    final startMs = fromMs ?? 0;
    final endMs = toMs ?? 9223372036854775807;

    final allPurchases = <PurchaseRecord>[];
    final allReturns = <PurchaseReturnRecord>[];
    for (final st in allowedStores) {
      allPurchases.addAll(
        await _financeRepo.listPurchases(session: session, storeId: st.id),
      );
      allReturns.addAll(
        await _financeRepo.listPurchaseReturns(
          session: session,
          storeId: st.id,
        ),
      );
    }

    final filteredPurchases =
        allPurchases
            .where(
              (p) =>
                  allowedStoreIds.contains(p.storeId) &&
                  p.purchasedAtMs >= startMs &&
                  p.purchasedAtMs <= endMs,
            )
            .toList()
          ..sort((a, b) => b.purchasedAtMs.compareTo(a.purchasedAtMs));

    final filteredReturns =
        allReturns
            .where(
              (r) =>
                  allowedStoreIds.contains(r.storeId) &&
                  r.createdAtMs >= startMs &&
                  r.createdAtMs <= endMs,
            )
            .toList()
          ..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));

    var subtotal = 0;
    var discount = 0;
    var tax = 0;
    var grossTotal = 0;
    var paid = 0;
    var due = 0;

    final bySupplier = <String, _SupplierAccum>{};
    for (final p in filteredPurchases) {
      subtotal += p.subtotalPaisa;
      discount += p.discountPaisa;
      tax += p.taxPaisa;
      grossTotal += p.totalPaisa;
      paid += p.paidPaisa;
      due += p.duePaisa;

      final acc = bySupplier.putIfAbsent(
        p.supplierId,
        () => _SupplierAccum(
          supplierId: p.supplierId,
          supplierName: p.supplierName,
        ),
      );
      acc.purchaseCount++;
      acc.totalPurchasedPaisa += p.totalPaisa;
      acc.totalPaidPaisa += p.paidPaisa;
      acc.totalDuePaisa += p.duePaisa;
    }

    var totalReturns = 0;
    for (final r in filteredReturns) {
      totalReturns += r.totalRefundPaisa;
      final acc = bySupplier.putIfAbsent(
        r.supplierId,
        () => _SupplierAccum(
          supplierId: r.supplierId,
          supplierName: r.supplierName,
        ),
      );
      acc.returnedPaisa += r.totalRefundPaisa;
    }

    final supList =
        bySupplier.values
            .map(
              (s) => SupplierPurchaseBreakdown(
                supplierId: s.supplierId,
                supplierName: s.supplierName,
                purchaseCount: s.purchaseCount,
                totalPurchasedPaisa: s.totalPurchasedPaisa,
                totalPaidPaisa: s.totalPaidPaisa,
                totalDuePaisa: s.totalDuePaisa,
                returnedPaisa: s.returnedPaisa,
              ),
            )
            .toList()
          ..sort(
            (a, b) => b.totalPurchasedPaisa.compareTo(a.totalPurchasedPaisa),
          );

    return PurchaseReportSummary(
      fromMs: startMs,
      toMs: endMs,
      storeId: storeId,
      totalPurchasesCount: filteredPurchases.length,
      totalPurchaseReturnsCount: filteredReturns.length,
      grossSubtotalPaisa: subtotal,
      totalDiscountPaisa: discount,
      totalTaxPaisa: tax,
      grossPurchasesTotalPaisa: grossTotal,
      totalReturnsPaisa: totalReturns,
      netPurchasesPaisa: grossTotal - totalReturns,
      totalPaidPaisa: paid,
      totalDueOnPurchasesPaisa: due,
      supplierBreakdown: supList,
      purchases: filteredPurchases,
      returns: filteredReturns,
    );
  }

  // ---------------------------------------------------------------------------
  // Expense Report
  // ---------------------------------------------------------------------------

  Future<ExpenseReportSummary> getExpenseReport({
    required AuthenticatedStaffSession session,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    if (!session.hasPermission(HishabPermission.expenseManage) &&
        !session.hasPermission(HishabPermission.reportProfitMargin)) {
      throw const PermissionDeniedException(
        HishabPermission.expenseManage,
        'Role is not permitted to inspect business expense reports',
      );
    }
    final allowedStores = await _resolveAllowedStores(session, storeId);
    final startMs = fromMs ?? 0;
    final endMs = toMs ?? 9223372036854775807;

    final combined = <ExpenseEntity>[];
    for (final st in allowedStores) {
      combined.addAll(
        await _financeRepo.listExpenses(
          session: session,
          storeId: st.id,
          includeReversed: true,
        ),
      );
    }
    final filtered =
        combined
            .where((e) => e.incurredAtMs >= startMs && e.incurredAtMs <= endMs)
            .toList()
          ..sort((a, b) => b.incurredAtMs.compareTo(a.incurredAtMs));

    var activeCount = 0;
    var reversedCount = 0;
    var activeTotal = 0;
    var reversedTotal = 0;
    var drawerOut = 0;
    var otherOut = 0;

    final byCat = <String, _ExpCatAccum>{};
    for (final e in filtered) {
      if (e.isReversed) {
        reversedCount++;
        reversedTotal += e.amountPaisa;
        continue;
      }
      activeCount++;
      activeTotal += e.amountPaisa;
      if (e.paidFromCashDrawer) {
        drawerOut += e.amountPaisa;
      } else {
        otherOut += e.amountPaisa;
      }
      final acc = byCat.putIfAbsent(
        e.categoryId,
        () => _ExpCatAccum(
          categoryId: e.categoryId,
          categoryName: e.categoryName,
        ),
      );
      acc.count++;
      acc.totalPaisa += e.amountPaisa;
      if (e.paidFromCashDrawer) {
        acc.cashDrawerPaisa += e.amountPaisa;
      } else {
        acc.otherMethodsPaisa += e.amountPaisa;
      }
    }

    final catList =
        byCat.values
            .map(
              (c) => ExpenseCategorySummary(
                categoryId: c.categoryId,
                categoryName: c.categoryName,
                count: c.count,
                totalPaisa: c.totalPaisa,
                cashDrawerPaisa: c.cashDrawerPaisa,
                otherMethodsPaisa: c.otherMethodsPaisa,
              ),
            )
            .toList()
          ..sort((a, b) => b.totalPaisa.compareTo(a.totalPaisa));

    return ExpenseReportSummary(
      fromMs: startMs,
      toMs: endMs,
      storeId: storeId,
      activeExpenseCount: activeCount,
      reversedExpenseCount: reversedCount,
      totalActiveExpensesPaisa: activeTotal,
      totalReversedExpensesPaisa: reversedTotal,
      cashDrawerOutflowPaisa: drawerOut,
      nonDrawerOutflowPaisa: otherOut,
      byCategory: catList,
      expenses: filtered,
    );
  }

  // ---------------------------------------------------------------------------
  // Payment Reconciliation Report
  // ---------------------------------------------------------------------------

  Future<PaymentReconciliationReport> getPaymentReconciliationReport({
    required AuthenticatedStaffSession session,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    final canFullOps =
        session.hasPermission(HishabPermission.reportSalesOperational) ||
        session.hasPermission(HishabPermission.reportProfitMargin);
    final canOwnShift = session.hasPermission(HishabPermission.reportShiftOwn);
    if (!canFullOps && !canOwnShift) {
      throw const PermissionDeniedException(
        HishabPermission.reportShiftOwn,
        'Role cannot access payment reconciliation reports',
      );
    }

    final allowedStores = await _resolveAllowedStores(
      session,
      canFullOps ? storeId : (storeId ?? session.activeStore.id),
    );
    final allowedStoreIds = allowedStores.map((s) => s.id).toSet();
    final storeNames = {for (final s in allowedStores) s.id: s.name};
    final startMs = fromMs ?? 0;
    final endMs = toMs ?? 9223372036854775807;

    final entries = <PaymentHistoryEntry>[];
    if (canFullOps) {
      for (final st in allowedStores) {
        entries.addAll(
          await _financeRepo.listPaymentHistory(
            session: session,
            storeId: st.id,
            limit: 1000,
          ),
        );
      }
    } else {
      // Strictly cashier-scoped inflows/refunds from own sales & own returns only!
      final ownSales =
          await (_db.select(_db.sales)..where(
                (s) =>
                    s.businessId.equals(session.business.id) &
                    s.storeId.isIn(allowedStoreIds) &
                    s.cashierUserId.equals(session.staffUser.id) &
                    s.soldAt.isBiggerOrEqualValue(startMs) &
                    s.soldAt.isSmallerOrEqualValue(endMs) &
                    s.syncState.equals(SaleSyncState.rejected.code).not(),
              ))
              .get();
      final ownSaleMap = {for (final s in ownSales) s.id: s};
      if (ownSaleMap.isNotEmpty) {
        final pays =
            await (_db.select(_db.salePayments)..where(
                  (p) =>
                      p.businessId.equals(session.business.id) &
                      p.saleId.isIn(ownSaleMap.keys.toList()),
                ))
                .get();
        for (final p in pays) {
          final sale = ownSaleMap[p.saleId]!;
          final method = PosPaymentMethod.fromCode(p.paymentMethod);
          if (method == PosPaymentMethod.customerDue) continue;
          entries.add(
            PaymentHistoryEntry(
              id: p.id,
              category: PaymentHistoryCategory.salePayment,
              method: method,
              amountPaisa: p.amountPaisa,
              isInflow: true,
              partyName: sale.customerNameSnapshot ?? 'Walk-in Customer',
              referenceLabel: sale.invoiceNumber,
              storeId: sale.storeId,
              transactionRef: p.transactionRef,
              paidFromOrToCashDrawer: method == PosPaymentMethod.cash,
              occurredAtMs: p.receivedAt,
            ),
          );
        }
      }
      final ownReturns =
          await (_db.select(_db.saleReturns)..where(
                (r) =>
                    r.businessId.equals(session.business.id) &
                    r.storeId.isIn(allowedStoreIds) &
                    r.cashierUserId.equals(session.staffUser.id) &
                    r.createdAt.isBiggerOrEqualValue(startMs) &
                    r.createdAt.isSmallerOrEqualValue(endMs),
              ))
              .get();
      for (final r in ownReturns) {
        if (r.totalRefundPaisa <= 0 ||
            r.refundMethod == 'none' ||
            r.refundMethod == 'customer_due_credit') {
          continue;
        }
        final method = PosPaymentMethod.fromCode(r.refundMethod);
        entries.add(
          PaymentHistoryEntry(
            id: r.id,
            category: PaymentHistoryCategory.saleRefund,
            method: method,
            amountPaisa: r.totalRefundPaisa,
            isInflow: false,
            partyName: ownSaleMap[r.saleId]?.customerNameSnapshot ?? 'Customer',
            referenceLabel: r.returnNumber,
            storeId: r.storeId,
            notes: r.reason,
            paidFromOrToCashDrawer: method == PosPaymentMethod.cash,
            occurredAtMs: r.createdAt,
          ),
        );
      }
    }

    final filteredEntries =
        entries
            .where((e) => e.occurredAtMs >= startMs && e.occurredAtMs <= endMs)
            .toList()
          ..sort((a, b) => b.occurredAtMs.compareTo(a.occurredAtMs));

    var totalInflow = 0;
    var totalOutflow = 0;
    var drawerIn = 0;
    var drawerOut = 0;
    final methodMap = <PosPaymentMethod, ({int inP, int outP, int cnt})>{};

    for (final e in filteredEntries) {
      final absAmt = e.amountPaisa.abs();
      final prev = methodMap[e.method] ?? (inP: 0, outP: 0, cnt: 0);
      if (e.isInflow) {
        totalInflow += absAmt;
        if (e.method == PosPaymentMethod.cash && e.paidFromOrToCashDrawer) {
          drawerIn += absAmt;
        }
        methodMap[e.method] = (
          inP: prev.inP + absAmt,
          outP: prev.outP,
          cnt: prev.cnt + 1,
        );
      } else {
        totalOutflow += absAmt;
        if (e.method == PosPaymentMethod.cash && e.paidFromOrToCashDrawer) {
          drawerOut += absAmt;
        }
        methodMap[e.method] = (
          inP: prev.inP,
          outP: prev.outP + absAmt,
          cnt: prev.cnt + 1,
        );
      }
    }

    final staffNames = {
      for (final u in await (_db.select(
        _db.staffUsers,
      )..where((u) => u.businessId.equals(session.business.id))).get())
        u.id: u.fullName,
    };
    final shiftRows =
        await (_db.select(_db.cashShifts)
              ..where((sh) {
                var pred =
                    sh.businessId.equals(session.business.id) &
                    sh.storeId.isIn(allowedStoreIds) &
                    sh.openedAt.isBiggerOrEqualValue(startMs) &
                    sh.openedAt.isSmallerOrEqualValue(endMs);
                if (!canFullOps) {
                  pred = pred & sh.openedByUserId.equals(session.staffUser.id);
                }
                return pred;
              })
              ..orderBy([(sh) => OrderingTerm.desc(sh.openedAt)]))
            .get();

    var shiftExpectedSum = 0;
    var shiftCountedSum = 0;
    var shiftVarianceSum = 0;
    final shiftSummaries = <ShiftVarianceSummary>[];
    for (final sh in shiftRows) {
      shiftExpectedSum += sh.expectedCashPaisa;
      shiftCountedSum += sh.countedCashPaisa ?? 0;
      shiftVarianceSum += sh.variancePaisa ?? 0;
      shiftSummaries.add(
        ShiftVarianceSummary(
          shiftId: sh.id,
          storeId: sh.storeId,
          storeName: storeNames[sh.storeId] ?? sh.storeId,
          openedByName: staffNames[sh.openedByUserId] ?? 'Staff',
          status: CashShiftStatus.fromCode(sh.status),
          openingCashPaisa: sh.openingCashPaisa,
          expectedCashPaisa: sh.expectedCashPaisa,
          countedCashPaisa: sh.countedCashPaisa,
          variancePaisa: sh.variancePaisa,
          openedAtMs: sh.openedAt,
          closedAtMs: sh.closedAt,
        ),
      );
    }

    return PaymentReconciliationReport(
      fromMs: startMs,
      toMs: endMs,
      storeId: storeId,
      scopedToOwnCashier: !canFullOps,
      totalInflowPaisa: totalInflow,
      totalOutflowPaisa: totalOutflow,
      netCashFlowPaisa: totalInflow - totalOutflow,
      drawerCashInflowPaisa: drawerIn,
      drawerCashOutflowPaisa: drawerOut,
      drawerNetCashPaisa: drawerIn - drawerOut,
      totalShiftExpectedCashPaisa: shiftExpectedSum,
      totalShiftCountedCashPaisa: shiftCountedSum,
      totalShiftVariancePaisa: shiftVarianceSum,
      byMethod: _sortMethodMap(methodMap),
      shifts: shiftSummaries,
      entries: filteredEntries,
    );
  }

  // ---------------------------------------------------------------------------
  // Low-Stock, Expiry & Stock Discrepancy Reports
  // ---------------------------------------------------------------------------

  Future<LowStockExpiryReport> getLowStockExpiryReport({
    required AuthenticatedStaffSession session,
    String? storeId,
    int withinDays = 30,
  }) async {
    session.requirePermission(HishabPermission.inventoryViewStock);
    final allowedStores = await _resolveAllowedStores(session, storeId);
    final allowedIds = allowedStores.map((s) => s.id).toSet();
    final canCost = session.hasPermission(HishabPermission.catalogViewCost);

    final lowStockAll = await _catalogRepo.listLowStockAlerts(
      session: session,
      storeId: storeId,
    );
    final lowStock = lowStockAll
        .where((a) => allowedIds.contains(a.storeId))
        .toList();

    final expiryAll = await _catalogRepo.listExpiryAlerts(
      session: session,
      storeId: storeId,
      withinDays: withinDays,
    );
    final scopedExpiry = expiryAll
        .where((a) => allowedIds.contains(a.storeId))
        .toList();
    final expired = scopedExpiry.where((e) => e.isExpired).toList();
    final expiringSoon = scopedExpiry.where((e) => !e.isExpired).toList();

    if (!canCost) {
      return LowStockExpiryReport(
        storeId: storeId,
        withinDays: withinDays,
        lowStockItems: lowStock,
        expiredItems: expired,
        expiringSoonItems: expiringSoon,
        lowStockCostValuationPaisa: null,
        expiredStockCostLossPaisa: null,
      );
    }

    final balances =
        await (_db.select(_db.inventoryBalances)..where(
              (b) =>
                  b.businessId.equals(session.business.id) &
                  b.storeId.isIn(allowedIds),
            ))
            .get();

    final products = await _catalogRepo.listProducts(
      session: session,
      storeId: storeId,
    );
    final productCostByStore = <String, int>{};
    for (final p in products) {
      for (final st in p.storeStocks) {
        if (!allowedIds.contains(st.storeId)) continue;
        final avg = st.avgCostPaisa ?? 0;
        final fallbackCost = p.primaryVariant.purchasePricePaisa ?? 0;
        productCostByStore['${p.id}|${st.storeId}'] = avg > 0
            ? avg
            : fallbackCost;
      }
    }
    var lowCost = 0;
    for (final l in lowStock) {
      final unitCost = productCostByStore['${l.productId}|${l.storeId}'] ?? 0;
      lowCost += DecimalMoneyMath.lineValuePaisa(
        qtyScaled: l.onHandQtyScaled,
        unitAmountPaisa: unitCost,
      );
    }

    final balCostByBatch = <String, int>{};
    for (final b in balances) {
      if (b.batchId != null) {
        balCostByBatch['${b.storeId}|${b.batchId}'] = b.avgCostPaisa;
      }
    }
    var expiredCost = 0;
    for (final ex in expired) {
      final unitCost = balCostByBatch['${ex.storeId}|${ex.batchId}'] ?? 0;
      expiredCost += DecimalMoneyMath.lineValuePaisa(
        qtyScaled: ex.onHandQtyScaled,
        unitAmountPaisa: unitCost,
      );
    }

    return LowStockExpiryReport(
      storeId: storeId,
      withinDays: withinDays,
      lowStockItems: lowStock,
      expiredItems: expired,
      expiringSoonItems: expiringSoon,
      lowStockCostValuationPaisa: lowCost,
      expiredStockCostLossPaisa: expiredCost,
    );
  }

  Future<StockDiscrepancyReport> getStockDiscrepancyReport({
    required AuthenticatedStaffSession session,
    String? storeId,
    int? fromMs,
    int? toMs,
  }) async {
    if (!session.hasPermission(HishabPermission.inventoryAdjust) &&
        !session.hasPermission(HishabPermission.reportSalesOperational)) {
      throw const PermissionDeniedException(
        HishabPermission.inventoryAdjust,
        'Role is not permitted to inspect stock discrepancy reports',
      );
    }
    final allowedStores = await _resolveAllowedStores(session, storeId);
    final allowedIds = allowedStores.map((s) => s.id).toSet();
    final storeNames = {for (final s in allowedStores) s.id: s.name};
    final startMs = fromMs ?? 0;
    final endMs = toMs ?? 9223372036854775807;
    final canCost = session.hasPermission(HishabPermission.catalogViewCost);

    final staffNames = {
      for (final u in await (_db.select(
        _db.staffUsers,
      )..where((u) => u.businessId.equals(session.business.id))).get())
        u.id: u.fullName,
    };
    final variants = await (_db.select(
      _db.productVariants,
    )..where((v) => v.businessId.equals(session.business.id))).get();
    final variantMap = {for (final v in variants) v.id: v};
    final products = await (_db.select(
      _db.products,
    )..where((p) => p.businessId.equals(session.business.id))).get();
    final productNames = {for (final p in products) p.id: p.name};

    final audits =
        await (_db.select(_db.stockAudits)
              ..where(
                (a) =>
                    a.businessId.equals(session.business.id) &
                    a.storeId.isIn(allowedIds) &
                    a.createdAt.isBiggerOrEqualValue(startMs) &
                    a.createdAt.isSmallerOrEqualValue(endMs),
              )
              ..orderBy([(a) => OrderingTerm.desc(a.createdAt)]))
            .get();

    final discrepancyItems = <StockDiscrepancyItem>[];
    var totalShortageUnits = 0;
    var totalSurplusUnits = 0;
    var totalShortageCost = 0;
    var totalSurplusCost = 0;

    for (final a in audits) {
      final aItems = await (_db.select(
        _db.stockAuditItems,
      )..where((ai) => ai.stockAuditId.equals(a.id))).get();
      for (final ai in aItems) {
        if (ai.varianceQtyScaled == 0) continue;
        final v = variantMap[ai.variantId];
        final pName = productNames[ai.productId] ?? 'Product';
        if (ai.varianceQtyScaled < 0) {
          totalShortageUnits += -ai.varianceQtyScaled;
          totalShortageCost += -ai.varianceCostPaisa;
        } else {
          totalSurplusUnits += ai.varianceQtyScaled;
          totalSurplusCost += ai.varianceCostPaisa;
        }
        discrepancyItems.add(
          StockDiscrepancyItem(
            sourceType: 'stock_audit',
            referenceNumber: a.auditNumber,
            storeId: a.storeId,
            storeName: storeNames[a.storeId] ?? a.storeId,
            productId: ai.productId,
            variantId: ai.variantId,
            productName: pName,
            sku: v?.sku ?? '-',
            batchNumber: ai.batchNumber,
            reasonLabel: 'Cycle Count Variance (${ai.notes ?? 'Audit'})',
            varianceQtyScaled: ai.varianceQtyScaled,
            unitCostPaisa: canCost ? ai.unitCostPaisa : null,
            varianceCostPaisa: canCost ? ai.varianceCostPaisa : null,
            actorName: staffNames[a.conductedByUserId] ?? 'Staff',
            occurredAtMs: a.createdAt,
          ),
        );
      }
    }

    // Standalone write-offs (damage, expired, theft_loss, manual count_correction)
    // excluding stock_audit entries already accounted above so nothing is double-counted
    final discrepancyMoves =
        await (_db.select(_db.stockMovements)
              ..where(
                (m) =>
                    m.businessId.equals(session.business.id) &
                    m.storeId.isIn(allowedIds) &
                    m.reasonCode.isIn(const [
                      'damage',
                      'expired',
                      'theft_loss',
                      'count_correction',
                    ]) &
                    m.createdAt.isBiggerOrEqualValue(startMs) &
                    m.createdAt.isSmallerOrEqualValue(endMs),
              )
              ..orderBy([(m) => OrderingTerm.desc(m.createdAt)]))
            .get();

    for (final m in discrepancyMoves) {
      final v = variantMap[m.variantId];
      final pName = v != null
          ? (productNames[v.productId] ?? 'Product')
          : 'Product';
      final costImpact = DecimalMoneyMath.lineValuePaisa(
        qtyScaled: m.qtyDeltaScaled,
        unitAmountPaisa: m.unitCostPaisa,
      );
      if (m.qtyDeltaScaled < 0) {
        totalShortageUnits += -m.qtyDeltaScaled;
        totalShortageCost += -costImpact;
      } else if (m.qtyDeltaScaled > 0) {
        totalSurplusUnits += m.qtyDeltaScaled;
        totalSurplusCost += costImpact;
      }
      discrepancyItems.add(
        StockDiscrepancyItem(
          sourceType: 'write_off_adjustment',
          referenceNumber: m.referenceId ?? m.id.substring(0, 8),
          storeId: m.storeId,
          storeName: storeNames[m.storeId] ?? m.storeId,
          productId: v?.productId ?? m.variantId,
          variantId: m.variantId,
          productName: pName,
          sku: v?.sku ?? '-',
          reasonLabel:
              '${StockAdjustmentReason.fromCode(m.reasonCode ?? 'damage').displayName}${m.reasonNote != null ? ': ${m.reasonNote}' : ''}',
          varianceQtyScaled: m.qtyDeltaScaled,
          unitCostPaisa: canCost ? m.unitCostPaisa : null,
          varianceCostPaisa: canCost ? costImpact : null,
          actorName: staffNames[m.actorUserId] ?? 'Staff',
          occurredAtMs: m.createdAt,
        ),
      );
    }

    discrepancyItems.sort((a, b) => b.occurredAtMs.compareTo(a.occurredAtMs));

    return StockDiscrepancyReport(
      fromMs: startMs,
      toMs: endMs,
      storeId: storeId,
      auditsCount: audits.length,
      writeOffEventsCount: discrepancyMoves.length,
      totalShortageUnitsScaled: totalShortageUnits,
      totalSurplusUnitsScaled: totalSurplusUnits,
      netVarianceUnitsScaled: totalSurplusUnits - totalShortageUnits,
      totalShortageCostPaisa: canCost ? totalShortageCost : null,
      totalSurplusCostPaisa: canCost ? totalSurplusCost : null,
      netVarianceCostPaisa: canCost
          ? (totalSurplusCost - totalShortageCost)
          : null,
      items: discrepancyItems,
    );
  }

  // ---------------------------------------------------------------------------
  // Staff Activity Logs (Scoped + Filterable)
  // ---------------------------------------------------------------------------

  Future<List<StaffActivityLogEntry>> listStaffActivityLogs({
    required AuthenticatedStaffSession session,
    String? storeId,
    String? staffUserId,
    String? actionFilter,
    int? fromMs,
    int? toMs,
    int limit = 150,
  }) async {
    session.requirePermission(HishabPermission.auditView);
    final allowedStores = await _resolveAllowedStores(session, storeId);
    final allowedIds = allowedStores.map((s) => s.id).toSet();
    final includeBusinessWideNullStore =
        storeId == null && hasBusinessWideStoreScope(session);

    final startMs = fromMs ?? 0;
    final endMs = toMs ?? 9223372036854775807;

    final query = _db.select(_db.auditLogs)
      ..where((a) {
        var pred =
            a.businessId.equals(session.business.id) &
            a.createdAt.isBiggerOrEqualValue(startMs) &
            a.createdAt.isSmallerOrEqualValue(endMs);
        if (staffUserId != null && staffUserId.trim().isNotEmpty) {
          pred = pred & a.actorUserId.equals(staffUserId);
        }
        if (includeBusinessWideNullStore) {
          pred = pred & (a.storeId.isIn(allowedIds) | a.storeId.isNull());
        } else {
          pred = pred & a.storeId.isIn(allowedIds);
        }
        return pred;
      })
      ..orderBy([
        (a) => OrderingTerm.desc(a.createdAt),
        (a) => OrderingTerm(
          expression: const CustomExpression<int>('rowid'),
          mode: OrderingMode.desc,
        ),
      ])
      ..limit(limit * 2);

    final rawLogs = await query.get();
    final q = actionFilter?.trim().toLowerCase() ?? '';

    final staffRows = await (_db.select(
      _db.staffUsers,
    )..where((u) => u.businessId.equals(session.business.id))).get();
    final roleRows = await (_db.select(
      _db.roles,
    )..where((r) => r.businessId.equals(session.business.id))).get();
    final devRows = await (_db.select(
      _db.devices,
    )..where((d) => d.businessId.equals(session.business.id))).get();

    final staffMap = {for (final u in staffRows) u.id: u};
    final roleMap = {for (final r in roleRows) r.id: r.name};
    final storeNames = {for (final s in allowedStores) s.id: s.name};
    final devNames = {for (final d in devRows) d.id: d.deviceName};

    final entries = <StaffActivityLogEntry>[];
    for (final a in rawLogs) {
      final actor = staffMap[a.actorUserId];
      final actorName = actor?.fullName ?? a.actorUserId;
      final actorUsername = actor?.username ?? a.actorUserId;
      final actorRoleName = actor != null
          ? (roleMap[actor.roleId] ?? 'Staff')
          : 'System';

      if (q.isNotEmpty) {
        final match =
            a.actionCode.toLowerCase().contains(q) ||
            a.entityType.toLowerCase().contains(q) ||
            actorName.toLowerCase().contains(q) ||
            actorUsername.toLowerCase().contains(q) ||
            (a.reason?.toLowerCase().contains(q) ?? false);
        if (!match) continue;
      }

      entries.add(
        StaffActivityLogEntry(
          id: a.id,
          businessId: a.businessId,
          storeId: a.storeId,
          storeName: a.storeId != null
              ? storeNames[a.storeId!]
              : 'Business Wide',
          deviceId: a.deviceId,
          deviceName: devNames[a.deviceId],
          actorUserId: a.actorUserId,
          actorName: actorName,
          actorUsername: actorUsername,
          actorRoleName: actorRoleName,
          actionCode: a.actionCode,
          entityType: a.entityType,
          entityId: a.entityId,
          beforeJson: a.beforeJson,
          afterJson: a.afterJson,
          reason: a.reason,
          createdAtMs: a.createdAt,
        ),
      );
      if (entries.length >= limit) break;
    }
    return entries;
  }

  List<PaymentMethodSummary> _sortMethodMap(
    Map<PosPaymentMethod, ({int inP, int outP, int cnt})> buckets,
  ) {
    final list =
        buckets.entries
            .map(
              (e) => PaymentMethodSummary(
                method: e.key,
                inflowPaisa: e.value.inP,
                outflowPaisa: e.value.outP,
                netPaisa: e.value.inP - e.value.outP,
                transactionCount: e.value.cnt,
              ),
            )
            .toList()
          ..sort((a, b) => b.netPaisa.compareTo(a.netPaisa));
    return list;
  }

  CashShiftEntity _mapShift(CashShift row) {
    return CashShiftEntity(
      id: row.id,
      businessId: row.businessId,
      storeId: row.storeId,
      deviceId: row.deviceId,
      openedByUserId: row.openedByUserId,
      closedByUserId: row.closedByUserId,
      openingCashPaisa: row.openingCashPaisa,
      cashSalesPaisa: row.cashSalesPaisa,
      cashRefundsPaisa: row.cashRefundsPaisa,
      cashInPaisa: row.cashInPaisa,
      cashOutPaisa: row.cashOutPaisa,
      expectedCashPaisa: row.expectedCashPaisa,
      countedCashPaisa: row.countedCashPaisa,
      variancePaisa: row.variancePaisa,
      status: CashShiftStatus.fromCode(row.status),
      notes: row.notes,
      openedAtMs: row.openedAt,
      closedAtMs: row.closedAt,
    );
  }

  int get currentUtcMs => _clockUtcMs();
}

class _VariantPerfAccum {
  _VariantPerfAccum({
    required this.productId,
    required this.variantId,
    required this.productName,
    required this.variantName,
    required this.sku,
    required this.categoryName,
    required this.unitSymbol,
    required this.currentOnHandScaled,
  });

  final String productId;
  final String variantId;
  final String productName;
  final String variantName;
  final String sku;
  final String categoryName;
  final String unitSymbol;
  int currentOnHandScaled;
  int unitsSoldScaled = 0;
  int unitsReturnedScaled = 0;
  int grossSalesExTaxPaisa = 0;
  int returnsExTaxPaisa = 0;
  int grossCogsPaisa = 0;
  int returnedRestockCogsPaisa = 0;
}

class _CashierAccum {
  _CashierAccum({required this.staffUserId, required this.staffName});
  final String staffUserId;
  final String staffName;
  int invoicesCount = 0;
  int netSalesBilledPaisa = 0;
  int collectedPaisa = 0;
  int dueCreatedPaisa = 0;
}

class _SupplierAccum {
  _SupplierAccum({required this.supplierId, required this.supplierName});
  final String supplierId;
  final String supplierName;
  int purchaseCount = 0;
  int totalPurchasedPaisa = 0;
  int totalPaidPaisa = 0;
  int totalDuePaisa = 0;
  int returnedPaisa = 0;
}

class _ExpCatAccum {
  _ExpCatAccum({required this.categoryId, required this.categoryName});
  final String categoryId;
  final String categoryName;
  int count = 0;
  int totalPaisa = 0;
  int cashDrawerPaisa = 0;
  int otherMethodsPaisa = 0;
}
