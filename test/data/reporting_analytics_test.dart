import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/finance_models.dart';
import 'package:hishabflow/core/domain/pos_models.dart';
import 'package:hishabflow/core/domain/rbac_permissions.dart';
import 'package:hishabflow/core/domain/reporting_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/finance_purchasing_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/pos_repository.dart';
import 'package:hishabflow/data/local/repositories/reporting_analytics_repository.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  test('Multi-store dataset reconciles P&L, Consolidated, Product Performance, Sales, Purchases, Expenses, Payment Reconciliation, Low-Stock/Expiry, Stock Discrepancy & Staff Management down to exact paisa', () async {
    var fakeClockMs = DateTime.utc(2026, 12, 15, 10, 0).millisecondsSinceEpoch;
    final db = AppDatabase.inMemory();
    addTearDown(db.close);

    final vault = LocalSecurityVaultService(InMemorySecureVault());
    final writer = LedgerAuditOutboxWriter(db: db);
    final authRepo = TenancyAuthRepository(
      db: db,
      vaultService: vault,
      passwordHasher: PasswordHasher(defaultIterations: 1000),
      ledgerWriter: writer,
      clockUtcMs: () => fakeClockMs,
    );
    final catalogRepo = CatalogInventoryRepository(
      db: db,
      ledgerWriter: writer,
      clockUtcMs: () => fakeClockMs,
    );
    final posRepo = PosRepository(
      db: db,
      ledgerWriter: writer,
      clockUtcMs: () => fakeClockMs,
    );
    final financeRepo = FinancePurchasingRepository(
      db: db,
      ledgerWriter: writer,
      clockUtcMs: () => fakeClockMs,
    );
    final reportingRepo = ReportingAnalyticsRepository(
      db: db,
      catalogRepo: catalogRepo,
      financeRepo: financeRepo,
      clockUtcMs: () => fakeClockMs,
    );

    // 1. Setup 2 stores + Owner + Manager (Store A only) + Cashier (Store A only)
    final owner = await authRepo.createBusinessOnboarding(
      businessName: 'Padma Multi-Branch Mart',
      categories: [BusinessCategory.grocery, BusinessCategory.pharmacy],
      storeName: 'Dhaka Flagship',
      storeCode: 'DHK01',
      offlineStockMode: OfflineStockMode.strict,
      additionalStores: const [
        OnboardingStoreInput(
          name: 'Chattogram Branch',
          code: 'CTG02',
          offlineStockMode: OfflineStockMode.strict,
        ),
      ],
      ownerFullName: 'Karim Owner',
      ownerUsername: 'owner',
      ownerPassword: 'password123',
      ownerPin: '1234',
    );
    final storeA = owner.accessibleStores[0];
    final storeB = owner.accessibleStores[1];

    final roles = await authRepo.listRoles(owner);
    final managerRole = roles.firstWhere((r) => r.code == 'manager');
    final cashierRole = roles.firstWhere((r) => r.code == 'cashier');

    final managerStaff = await authRepo.createStaffUser(
      session: owner,
      fullName: 'Mina Manager',
      username: 'mina',
      password: 'password123',
      pin: '2222',
      roleId: managerRole.id,
      storeIds: [storeA.id],
    );
    await authRepo.createStaffUser(
      session: owner,
      fullName: 'Rafi Cashier',
      username: 'rafi',
      password: 'password123',
      pin: '3333',
      roleId: cashierRole.id,
      storeIds: [storeA.id],
    );

    // Verify updateStore & updateStaffUser & audit trail
    final updatedStoreB = await authRepo.updateStore(
      session: owner,
      storeId: storeB.id,
      name: 'Chattogram Port Branch',
      code: 'CTG02',
      address: 'Agrabad',
    );
    expect(updatedStoreB.name, 'Chattogram Port Branch');

    await authRepo.updateStaffUser(
      session: owner,
      staffUserId: managerStaff.id,
      fullName: 'Mina Store A Manager',
      phone: '01799999999',
    );

    final managerSession = await authRepo.authenticateWithPassword(
      businessId: owner.business.id,
      username: 'mina',
      password: 'password123',
    );
    final cashierSession = await authRepo.authenticateWithPin(
      businessId: owner.business.id,
      staffUserId: (await authRepo.listStaffForLogin(owner.business.id))
          .firstWhere((c) => c.username == 'rafi')
          .id,
      pin: '3333',
    );

    // 2. Seed deterministic catalog across both stores
    final units = await catalogRepo.listUnits(owner);
    final pcs = units.firstWhere((u) => u.symbol == 'pcs');

    final milk = await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Fresh Milk 1L',
        categoryName: 'Dairy',
        baseUnitId: pcs.id,
        verticalType: ProductVerticalType.grocery,
        lowStockThresholdScaled: 3 * ScaledQty.scale,
        assignedStoreIds: [storeA.id, storeB.id],
        variants: [
          ProductVariantInput(
            sku: 'MLK-1',
            variantName: 'Default',
            purchasePricePaisa: 6000, // ৳60 cost
            sellingPricePaisa: 10000, // ৳100 sell
            initialStockByStoreScaled: {
              storeA.id: 20 * ScaledQty.scale,
              storeB.id: 10 * ScaledQty.scale,
            },
          ),
        ],
      ),
    );
    final tea = await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Sylhet Tea 200g',
        categoryName: 'Beverages',
        baseUnitId: pcs.id,
        verticalType: ProductVerticalType.grocery,
        lowStockThresholdScaled: 5 * ScaledQty.scale,
        assignedStoreIds: [storeA.id, storeB.id],
        variants: [
          ProductVariantInput(
            sku: 'TEA-1',
            variantName: 'Default',
            purchasePricePaisa: 12000, // ৳120 cost
            sellingPricePaisa: 20000, // ৳200 sell
            initialStockByStoreScaled: {
              storeA.id: 10 * ScaledQty.scale,
              storeB.id: 6 * ScaledQty.scale,
            },
          ),
        ],
      ),
    );
    // (saffron added for slow-moving verification — zero sales)
    await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Kashmiri Saffron 5g',
        categoryName: 'Spices',
        baseUnitId: pcs.id,
        verticalType: ProductVerticalType.grocery,
        lowStockThresholdScaled: 1 * ScaledQty.scale,
        assignedStoreIds: [storeA.id],
        variants: [
          ProductVariantInput(
            sku: 'SAF-5',
            variantName: 'Default',
            purchasePricePaisa: 30000, // ৳300 cost
            sellingPricePaisa: 50000, // ৳500 sell
            initialStockByStoreScaled: {storeA.id: 5 * ScaledQty.scale},
          ),
        ],
      ),
    );
    final medicine = await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Vitamin C Box',
        categoryName: 'Pharmacy',
        baseUnitId: pcs.id,
        verticalType: ProductVerticalType.pharmacy,
        trackBatchExpiry: true,
        lowStockThresholdScaled: 5 * ScaledQty.scale,
        assignedStoreIds: [storeA.id],
        variants: [
          ProductVariantInput(
            sku: 'VIT-C',
            variantName: 'Default',
            purchasePricePaisa: 4000, // ৳40 cost
            sellingPricePaisa: 6500, // ৳65 sell
            initialStockByStoreScaled: {storeA.id: 4 * ScaledQty.scale},
            initialBatchNumber: 'EXP-OLD',
            initialExpiryDateMs:
                fakeClockMs - const Duration(days: 2).inMilliseconds,
          ),
        ],
      ),
    );

    final customer = await posRepo.upsertCustomer(
      session: owner,
      name: 'Hasan Enterprise',
      phone: '01711000001',
      creditLimitPaisa: 100000,
    );

    // 3. Execute known transactions
    // Store A Cash Shift by Cashier Rafi
    await posRepo.openCashShift(
      session: cashierSession,
      openingCashPaisa: 50000, // ৳500 opening
    );

    // Sale #1 (Owner in Store A): 10 Milk (@100) + 4 Tea (@200) = ৳1,800 (Cash ৳1,000 + bKash ৳800)
    // COGS = 10*60 + 4*120 = 600 + 480 = ৳1,080; GP = ৳720
    fakeClockMs += 1000;
    await posRepo.commitSale(
      session: owner,
      input: SaleCheckoutInput(
        idempotencyKey: 'ds-sale-1',
        lines: [
          CartLineDraft(
            lineKey: 'l1',
            productId: milk.id,
            variantId: milk.primaryVariant.id,
            unitId: pcs.id,
            unitSymbol: 'pcs',
            productName: milk.name,
            qtyScaled: 10 * ScaledQty.scale,
            unitPricePaisa: 10000,
            originalUnitPricePaisa: 10000,
          ),
          CartLineDraft(
            lineKey: 'l2',
            productId: tea.id,
            variantId: tea.primaryVariant.id,
            unitId: pcs.id,
            unitSymbol: 'pcs',
            productName: tea.name,
            qtyScaled: 4 * ScaledQty.scale,
            unitPricePaisa: 20000,
            originalUnitPricePaisa: 20000,
          ),
        ],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 100000),
          SalePaymentInput(method: PosPaymentMethod.bkash, amountPaisa: 80000),
        ],
      ),
    );

    // Sale #2 (Cashier Rafi in Store A): 2 Tea (@200, 10% tax-excl => exTax ৳400, tax ৳40, total ৳440)
    // Paid Card ৳240 + Customer Due ৳200; COGS = 2*120 = ৳240
    fakeClockMs += 1000;
    final sale2Res = await posRepo.commitSale(
      session: cashierSession,
      input: SaleCheckoutInput(
        idempotencyKey: 'ds-sale-2',
        customerId: customer.id,
        cartTaxRateBps: 1000,
        allowPartialDue: true,
        lines: [
          CartLineDraft(
            lineKey: 'l3',
            productId: tea.id,
            variantId: tea.primaryVariant.id,
            unitId: pcs.id,
            unitSymbol: 'pcs',
            productName: tea.name,
            qtyScaled: 2 * ScaledQty.scale,
            unitPricePaisa: 20000,
            originalUnitPricePaisa: 20000,
          ),
        ],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.card, amountPaisa: 24000),
          SalePaymentInput(
            method: PosPaymentMethod.customerDue,
            amountPaisa: 20000,
          ),
        ],
      ),
    );

    // Partial Return on Sale #2 (Manager approves, Cash refund): 1 Tea returned
    // Ex-tax refund = ৳200, tax refund = ৳20, cash refund = ৳220, restocked COGS = ৳120
    fakeClockMs += 1000;
    await posRepo.processSaleReturn(
      session: managerSession,
      input: SaleReturnInput(
        idempotencyKey: 'ds-ret-1',
        saleId: sale2Res.sale.id,
        refundMethod: PosPaymentMethod.cash.code,
        reason: 'Opened pack swapped',
        items: [
          SaleReturnLineInput(
            saleItemId: sale2Res.sale.items.first.id,
            qtyScaled: 1 * ScaledQty.scale,
            restockCondition: ReturnRestockCondition.restock,
          ),
        ],
      ),
    );

    // Sale #3 (Owner switched to Store B): 6 Milk @ ৳110 = ৳660 Nagad; COGS = 6*60 = ৳360
    fakeClockMs += 1000;
    final ownerStoreB = await authRepo.switchActiveStore(
      session: owner,
      storeId: storeB.id,
    );
    await posRepo.commitSale(
      session: ownerStoreB,
      input: SaleCheckoutInput(
        idempotencyKey: 'ds-sale-3',
        lines: [
          CartLineDraft(
            lineKey: 'l4',
            productId: milk.id,
            variantId: milk.primaryVariant.id,
            unitId: pcs.id,
            unitSymbol: 'pcs',
            productName: milk.name,
            qtyScaled: 6 * ScaledQty.scale,
            unitPricePaisa: 11000,
            originalUnitPricePaisa: 11000,
          ),
        ],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.nagad, amountPaisa: 66000),
        ],
      ),
    );

    // Purchase on Store B + Return (historical COGS of Store B sale must remain ৳360!):
    // Buy 5 Milk @ ৳75 = ৳375 (paid ৳200 cash), then return 1 Milk for ৳75 supplier credit
    // Net purchases = ৳375 - ৳75 = ৳300
    fakeClockMs += 1000;
    final sup = await financeRepo.upsertSupplier(
      session: owner,
      name: 'Bengal Dairy Traders',
      phone: '01811223344',
    );
    final purchase = await financeRepo.createPurchase(
      session: ownerStoreB,
      input: PurchaseCreateInput(
        idempotencyKey: 'ds-pur-1',
        storeId: storeB.id,
        supplierId: sup.id,
        paidPaisa: 20000,
        paymentMethod: PosPaymentMethod.cash,
        items: [
          PurchaseLineInput(
            variantId: milk.primaryVariant.id,
            qtyScaled: 5 * ScaledQty.scale,
            unitCostPaisa: 7500,
          ),
        ],
      ),
    );
    await financeRepo.createPurchaseReturn(
      session: ownerStoreB,
      input: PurchaseReturnCreateInput(
        idempotencyKey: 'ds-pret-1',
        purchaseId: purchase.id,
        settlementMethod: 'supplier_credit',
        reason: 'Leaking bottle',
        items: [
          PurchaseReturnLineInput(
            purchaseItemId: purchase.items.first.id,
            qtyScaled: 1 * ScaledQty.scale,
          ),
        ],
      ),
    );

    // Expenses:
    // Store A Rent ৳150 (Bank), Store A Reversed ৳99 (excluded), Store B Electricity ৳50 (Cash)
    fakeClockMs += 1000;
    final expCats = await financeRepo.ensureDefaultExpenseCategories(
      owner.business.id,
    );
    await financeRepo.recordExpense(
      session: owner,
      idempotencyKey: 'ds-exp-a1',
      storeId: storeA.id,
      categoryId: expCats.first.id,
      title: 'Store A Rent',
      amountPaisa: 15000,
      paymentMethod: PosPaymentMethod.bankTransfer,
    );
    final revExp = await financeRepo.recordExpense(
      session: owner,
      idempotencyKey: 'ds-exp-a-rev',
      storeId: storeA.id,
      categoryId: expCats.first.id,
      title: 'Typo Expense',
      amountPaisa: 9900,
      paymentMethod: PosPaymentMethod.cash,
    );
    await financeRepo.reverseExpense(
      session: owner,
      expenseId: revExp.id,
      reason: 'Wrong voucher',
    );
    await financeRepo.recordExpense(
      session: ownerStoreB,
      idempotencyKey: 'ds-exp-b1',
      storeId: storeB.id,
      categoryId: expCats.first.id,
      title: 'Store B Electric',
      amountPaisa: 5000,
      paymentMethod: PosPaymentMethod.cash,
    );

    // Discrepancies on Store A:
    // 1) Stock Audit: Milk in Store A has 10 units remaining; count 9 (-1 unit => -৳60 cost)
    // 2) Damage Write-off: Medicine Batch EXP-OLD (-2 units @ avgCost ৳40 => -৳80 cost)
    fakeClockMs += 1000;
    await financeRepo.createAndPostStockAudit(
      session: owner,
      idempotencyKey: 'ds-audit-a',
      storeId: storeA.id,
      notes: 'Cycle count discrepancy test',
      lines: [
        StockAuditCountLineInput(
          variantId: milk.primaryVariant.id,
          countedQtyScaled: 9 * ScaledQty.scale,
        ),
      ],
    );
    await catalogRepo.adjustStock(
      session: owner,
      storeId: storeA.id,
      variantId: medicine.primaryVariant.id,
      batchNumber: 'EXP-OLD',
      inputQtyDeltaScaled: -2 * ScaledQty.scale,
      reason: StockAdjustmentReason.expired,
      reasonNote: 'Expired strip',
      idempotencyKey: 'ds-dmg-a',
    );

    // 4. ASSERT EXACT NUMBERS ACROSS EVERY REPORT!
    // Store A:
    //   netRevenue = 1800 + 400 - 200 = 2000 BDT (200000 paisa)
    //   netCOGS = 1080 + 240 - 120 = 1200 BDT (120000 paisa)
    //   grossProfit = 800 BDT (80000 paisa)
    //   operatingExpenses = 150 BDT (15000 paisa)
    //   writeOffs = 60 + 80 = 140 BDT (14000 paisa)
    //   netProfit = 800 - 150 - 140 = 510 BDT (51000 paisa)
    final sumA = await reportingRepo.getStorePerformanceSummary(
      session: owner,
      storeId: storeA.id,
    );
    expect(sumA.salesCount, 2);
    expect(sumA.returnsCount, 1);
    expect(sumA.netRevenueExTaxPaisa, 200000);
    expect(sumA.cogsPaisa, 120000);
    expect(sumA.grossProfitPaisa, 80000);
    expect(sumA.operatingExpensesPaisa, 15000);
    expect(sumA.netProfitPaisa, 51000);

    // Store B:
    //   netRevenue = 660 BDT (66000 paisa)
    //   netCOGS = 360 BDT (36000 paisa) — untouched by later 75 BDT purchase!
    //   grossProfit = 300 BDT (30000 paisa)
    //   expenses = 50 BDT (5000 paisa) -> netProfit = 250 BDT (25000 paisa)
    final sumB = await reportingRepo.getStorePerformanceSummary(
      session: owner,
      storeId: storeB.id,
    );
    expect(sumB.salesCount, 1);
    expect(sumB.netRevenueExTaxPaisa, 66000);
    expect(sumB.cogsPaisa, 36000);
    expect(sumB.grossProfitPaisa, 30000);
    expect(sumB.operatingExpensesPaisa, 5000);
    expect(sumB.netProfitPaisa, 25000);

    // Consolidated Business Report == Sum(Store A + Store B):
    //   netRevenue = 266000, netCOGS = 156000, grossProfit = 110000,
    //   expenses = 20000, writeOff = 14000, netProfit = 76000, netPurchases = 30000
    final consolidated = await reportingRepo.getConsolidatedBusinessReport(
      session: owner,
    );
    expect(consolidated.storeCount, 2);
    expect(consolidated.totalSalesCount, 3);
    expect(consolidated.pnl.netRevenuePaisa, 266000);
    expect(consolidated.pnl.netCogsPaisa, 156000);
    expect(consolidated.pnl.grossProfitPaisa, 110000);
    expect(consolidated.pnl.operatingExpensesPaisa, 20000);
    expect(consolidated.pnl.inventoryWriteOffLossPaisa, 14000);
    expect(consolidated.pnl.netProfitAfterWriteOffsPaisa, 76000);
    expect(consolidated.totalPurchasesPaisa, 30000);

    // Product Performance + Best & Slow Moving
    final prodPerf = await reportingRepo.getProductPerformanceReport(
      session: owner,
    );
    expect(prodPerf.totalNetRevenueExTaxPaisa, 266000);
    expect(prodPerf.totalCogsPaisa, 156000);
    expect(prodPerf.totalGrossProfitPaisa, 110000);
    expect(prodPerf.bestMovingProducts.first.productName, 'Fresh Milk 1L');
    expect(
      prodPerf.bestMovingProducts.first.netUnitsSoldScaled,
      16 * ScaledQty.scale,
    );
    expect(prodPerf.bestMovingProducts.first.netRevenueExTaxPaisa, 166000);
    expect(
      prodPerf.slowMovingProducts.any(
        (r) =>
            r.productName == 'Kashmiri Saffron 5g' && r.netUnitsSoldScaled == 0,
      ),
      isTrue,
    );

    // Sales Report
    final salesRpt = await reportingRepo.getSalesReport(session: owner);
    expect(salesRpt.totalInvoices, 3);
    expect(salesRpt.grossSalesExTaxPaisa, 286000);
    expect(salesRpt.returnsExTaxPaisa, 20000);
    expect(salesRpt.netSalesExTaxPaisa, 266000);
    expect(salesRpt.totalDueCreatedPaisa, 20000);

    // Purchase Report
    final purRpt = await reportingRepo.getPurchaseReport(session: owner);
    expect(purRpt.totalPurchasesCount, 1);
    expect(purRpt.grossPurchasesTotalPaisa, 37500);
    expect(purRpt.totalReturnsPaisa, 7500);
    expect(purRpt.netPurchasesPaisa, 30000);
    expect(purRpt.totalPaidPaisa, 20000);

    // Expense Report (excludes reversed 99 BDT)
    final expRpt = await reportingRepo.getExpenseReport(session: owner);
    expect(expRpt.activeExpenseCount, 2);
    expect(expRpt.reversedExpenseCount, 1);
    expect(expRpt.totalActiveExpensesPaisa, 20000);
    expect(expRpt.totalReversedExpensesPaisa, 9900);

    // Payment Reconciliation (Cashier sees strictly own shift & own sale!)
    final ownerPayRec = await reportingRepo.getPaymentReconciliationReport(
      session: owner,
    );
    // Inflows: Cash 1000 + bKash 800 + Card 240 + Nagad 660 = 2700 BDT (270000)
    // Outflows: Cash Sale Return 220 + Cash Pur Paid 200 + Bank Exp 150 + Cash Exp 50 = 620 BDT (62000)
    // Net Flow = 2080 BDT (208000)
    expect(ownerPayRec.totalInflowPaisa, 270000);
    expect(ownerPayRec.totalOutflowPaisa, 62000);
    expect(ownerPayRec.netCashFlowPaisa, 208000);
    expect(ownerPayRec.scopedToOwnCashier, isFalse);

    final cashierPayRec = await reportingRepo.getPaymentReconciliationReport(
      session: cashierSession,
    );
    expect(cashierPayRec.scopedToOwnCashier, isTrue);
    // Cashier only created Sale #2 (Card 240 BDT, Cash 0, returns handled by Manager)
    expect(cashierPayRec.totalInflowPaisa, 24000);
    expect(cashierPayRec.totalOutflowPaisa, 0);

    // Low Stock & Expiry Report + Discrepancy Report
    final lowExpOwner = await reportingRepo.getLowStockExpiryReport(
      session: owner,
    );
    expect(lowExpOwner.expiredItems.length, 1);
    expect(lowExpOwner.expiredItems.first.productName, 'Vitamin C Box');
    expect(
      lowExpOwner.lowStockItems.any((a) => a.productName == 'Vitamin C Box'),
      isTrue,
    );
    expect(lowExpOwner.expiredStockCostLossPaisa, 8000); // 2 left * 40 cost

    final lowExpCashier = await reportingRepo.getLowStockExpiryReport(
      session: cashierSession,
    );
    expect(lowExpCashier.lowStockCostValuationPaisa, isNull);
    expect(lowExpCashier.expiredStockCostLossPaisa, isNull);

    final discRpt = await reportingRepo.getStockDiscrepancyReport(
      session: owner,
    );
    expect(discRpt.auditsCount, 1);
    expect(discRpt.writeOffEventsCount, 1);
    expect(discRpt.totalShortageUnitsScaled, 3 * ScaledQty.scale);
    expect(discRpt.totalShortageCostPaisa, 14000);

    // Dashboard Role Modes & Cross-Store Manager Isolation
    final ownerDash = await reportingRepo.getDashboardSnapshot(session: owner);
    final mgrDash = await reportingRepo.getDashboardSnapshot(
      session: managerSession,
    );
    final cashierDash = await reportingRepo.getDashboardSnapshot(
      session: cashierSession,
    );
    expect(ownerDash.workspaceRole, DashboardWorkspaceRole.owner);
    expect(ownerDash.isConsolidatedAllStores, isTrue);
    expect(ownerDash.netProfitPaisa, 76000);

    expect(mgrDash.workspaceRole, DashboardWorkspaceRole.manager);
    expect(mgrDash.isConsolidatedAllStores, isFalse);
    expect(
      mgrDash.netRevenueExTaxPaisa,
      200000,
    ); // Store A only, never Store B!

    expect(cashierDash.workspaceRole, DashboardWorkspaceRole.cashier);
    expect(cashierDash.grossProfitPaisa, isNull);
    expect(cashierDash.netProfitPaisa, isNull);
    expect(cashierDash.netCogsPaisa, isNull);
    expect(cashierDash.operatingExpensesPaisa, isNull);
    expect(cashierDash.supplierPayablePaisa, isNull);
    expect(cashierDash.salesCount, 1); // Only Cashier's own sale #2!

    // Manager & Cashier strictly blocked from Store B & Consolidated & Cashier blocked from owner reports
    await expectLater(
      reportingRepo.getSalesReport(session: managerSession, storeId: storeB.id),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      reportingRepo.getConsolidatedBusinessReport(session: managerSession),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      reportingRepo.getSalesReport(session: cashierSession),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      reportingRepo.getPurchaseReport(session: cashierSession),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      reportingRepo.getExpenseReport(session: cashierSession),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      reportingRepo.getStockDiscrepancyReport(session: cashierSession),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      reportingRepo.listStaffActivityLogs(session: cashierSession),
      throwsA(isA<PermissionDeniedException>()),
    );

    // Staff Activity Logs enriched & filtered cleanly
    final allLogs = await reportingRepo.listStaffActivityLogs(session: owner);
    expect(allLogs.any((l) => l.actionCode == 'STAFF_USER_UPDATED'), isTrue);
    expect(allLogs.any((l) => l.actionCode == 'STORE_UPDATED'), isTrue);
    final mgrLogs = await reportingRepo.listStaffActivityLogs(
      session: managerSession,
    );
    expect(mgrLogs.every((l) => l.storeId == storeA.id), isTrue);
  });
}
