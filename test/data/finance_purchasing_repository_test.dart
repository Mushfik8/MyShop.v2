import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/finance_models.dart';
import 'package:hishabflow/core/domain/pos_models.dart';
import 'package:hishabflow/core/domain/rbac_permissions.dart';
import 'package:hishabflow/core/domain/tenancy_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/finance_purchasing_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/pos_repository.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late AppDatabase db;
  late TenancyAuthRepository authRepo;
  late CatalogInventoryRepository catalogRepo;
  late PosRepository posRepo;
  late FinancePurchasingRepository financeRepo;
  var nowMs = 1798500000000;

  setUp(() {
    nowMs = 1798500000000;
    db = AppDatabase.inMemory();
    final vault = LocalSecurityVaultService(InMemorySecureVault());
    final writer = LedgerAuditOutboxWriter(db: db);
    authRepo = TenancyAuthRepository(
      db: db,
      vaultService: vault,
      passwordHasher: PasswordHasher(defaultIterations: 1000),
      ledgerWriter: writer,
      clockUtcMs: () => nowMs++,
    );
    catalogRepo = CatalogInventoryRepository(
      db: db,
      ledgerWriter: writer,
      clockUtcMs: () => nowMs++,
    );
    posRepo = PosRepository(
      db: db,
      ledgerWriter: writer,
      clockUtcMs: () => nowMs++,
    );
    financeRepo = FinancePurchasingRepository(
      db: db,
      ledgerWriter: writer,
      clockUtcMs: () => nowMs++,
    );
  });

  tearDown(() async {
    await db.close();
  });

  Future<
    ({
      AuthenticatedStaffSession owner,
      AuthenticatedStaffSession cashier,
      MeasureUnitEntity pcsUnit,
      MeasureUnitEntity boxUnit,
      MeasureUnitEntity kgUnit,
      StoreEntity store1,
      StoreEntity store2,
    })
  >
  seedTwoStoreFixture() async {
    final owner = await authRepo.createBusinessOnboarding(
      businessName: 'Rupali Mart Ltd.',
      categories: [BusinessCategory.grocery],
      storeName: 'Dhanmondi Main',
      storeCode: 'DHN01',
      offlineStockMode: OfflineStockMode.strict,
      additionalStores: const [
        OnboardingStoreInput(
          name: 'Uttara Branch',
          code: 'UTR02',
          offlineStockMode: OfflineStockMode.strict,
        ),
      ],
      ownerFullName: 'Kamrul Hasan',
      ownerUsername: 'owner',
      ownerPassword: 'password123',
      ownerPin: '1234',
    );

    final roles = await authRepo.listRoles(owner);
    final cashierRole = roles.firstWhere((r) => r.code == 'cashier');
    await authRepo.createStaffUser(
      session: owner,
      fullName: 'Nadia Cashier',
      username: 'nadia',
      password: 'password123',
      pin: '5678',
      roleId: cashierRole.id,
      storeIds: [owner.accessibleStores[0].id],
    );
    final cashier = await authRepo.authenticateWithPassword(
      businessId: owner.business.id,
      username: 'nadia',
      password: 'password123',
    );

    final units = await catalogRepo.listUnits(owner);
    final pcsUnit = units.firstWhere((u) => u.symbol == 'pcs');
    final boxUnit = units.firstWhere((u) => u.symbol == 'box');
    final kgUnit = units.firstWhere((u) => u.symbol == 'kg');

    return (
      owner: owner,
      cashier: cashier,
      pcsUnit: pcsUnit,
      boxUnit: boxUnit,
      kgUnit: kgUnit,
      store1: owner.accessibleStores[0],
      store2: owner.accessibleStores[1],
    );
  }

  test('DecimalMoneyMath avoids binary float rounding errors and enforces exact half-up & MWAC arithmetic', () {
    // Classic binary float trap: 19.99 * 100 in double is 1998.9999999999998
    expect(DecimalMoneyMath.parseDecimalToPaisa('19.99'), 1999);
    expect(DecimalMoneyMath.parseDecimalToPaisa('0.29'), 29);
    expect(DecimalMoneyMath.parseDecimalToPaisa('1,234.565'), 123457);
    expect(
      () => DecimalMoneyMath.parseDecimalToPaisa('-42.10'),
      throwsFormatException,
    );
    expect(
      DecimalMoneyMath.parseDecimalToPaisa('-42.10', allowNegative: true),
      -4210,
    );
    expect(DecimalMoneyMath.parseDecimalToScaledQty('1.255'), 12550);
    expect(DecimalMoneyMath.parseDecimalToScaledQty('0.005'), 50);

    // Half-up division
    expect(
      DecimalMoneyMath.divideRoundHalfUp(BigInt.from(5), BigInt.from(2)),
      3,
    );
    expect(
      DecimalMoneyMath.divideRoundHalfUp(BigInt.from(-5), BigInt.from(2)),
      -3,
    );
    expect(
      DecimalMoneyMath.divideRoundHalfUp(BigInt.from(1), BigInt.from(3)),
      0,
    );
    expect(
      DecimalMoneyMath.divideRoundHalfUp(BigInt.from(2), BigInt.from(3)),
      1,
    );

    // Fractional quantity * odd price: 2.500 kg * 333 paisa = 832.5 -> 833 paisa
    expect(
      DecimalMoneyMath.lineValuePaisa(
        qtyScaled: DecimalMoneyMath.parseDecimalToScaledQty('2.5'),
        unitAmountPaisa: 333,
      ),
      833,
    );

    // Moving Weighted Average Cost:
    // 10 pcs @ 18.00 + 20 pcs @ 24.00 = (180.00 + 480.00) / 30 = 22.00
    expect(
      DecimalMoneyMath.movingWeightedAvgCostPaisa(
        existingQtyScaled: 10 * ScaledQty.scale,
        existingAvgCostPaisa: 1800,
        intakeQtyScaled: 20 * ScaledQty.scale,
        intakeUnitCostPaisa: 2400,
      ),
      2200,
    );

    // Non-divisible MWAC: (3 * 1000 + 2 * 1333) / 5 = 5666 / 5 = 1133.2 -> 1133
    expect(
      DecimalMoneyMath.movingWeightedAvgCostPaisa(
        existingQtyScaled: 3 * ScaledQty.scale,
        existingAvgCostPaisa: 1000,
        intakeQtyScaled: 2 * ScaledQty.scale,
        intakeUnitCostPaisa: 1333,
      ),
      1133,
    );

    // Deterministic proportional allocation: 100 paisa across [1, 1, 1] => sum = 100
    final alloc = DecimalMoneyMath.allocateProportionally(
      totalAmountPaisa: 100,
      weights: [1, 1, 1],
    );
    expect(alloc, [33, 33, 34]);
    expect(alloc.reduce((a, b) => a + b), 100);
  });

  test('Historical Cost Accounting Invariance: later purchase price changes NEVER alter historical sales COGS or profit', () async {
    final fx = await seedTwoStoreFixture();

    final rice = await catalogRepo.upsertProduct(
      session: fx.owner,
      input: ProductWriteInput(
        name: 'Miniket Rice',
        categoryName: 'Staples',
        baseUnitId: fx.kgUnit.id,
        verticalType: ProductVerticalType.grocery,
        assignedStoreIds: [fx.store1.id, fx.store2.id],
        variants: const [
          ProductVariantInput(
            sku: 'RICE-01',
            variantName: 'Bulk 1kg',
            purchasePricePaisa: 0,
            sellingPricePaisa: 9000, // 90.00 BDT
          ),
        ],
      ),
    );

    final sup = await financeRepo.upsertSupplier(
      session: fx.owner,
      name: 'Padma Agro Mills',
      phone: '01711111111',
    );

    // Step 1: Purchase #1 -> 10 kg @ 60.00 BDT/kg = 600.00 BDT
    // Stock = 10 kg, MWAC = 6000 paisa (60.00)
    await financeRepo.createPurchase(
      session: fx.owner,
      input: PurchaseCreateInput(
        idempotencyKey: 'pur-hc-1',
        storeId: fx.store1.id,
        supplierId: sup.id,
        items: [
          PurchaseLineInput(
            variantId: rice.primaryVariant.id,
            qtyScaled: 10 * ScaledQty.scale,
            unitCostPaisa: 6000,
          ),
        ],
      ),
    );

    // Step 2: Sale #1 -> Sell 4 kg @ 90.00 = 360.00 BDT
    // Locked Historical COGS = 4 * 60.00 = 240.00 (24000 paisa)
    // Historical Gross Profit = 360.00 - 240.00 = 120.00 (12000 paisa)
    final sale1Res = await posRepo.commitSale(
      session: fx.owner,
      input: SaleCheckoutInput(
        idempotencyKey: 'sale-hc-1',
        lines: [
          CartLineDraft(
            lineKey: 'rice-1',
            productId: rice.id,
            variantId: rice.primaryVariant.id,
            unitId: fx.kgUnit.id,
            unitSymbol: 'kg',
            productName: rice.name,
            qtyScaled: 4 * ScaledQty.scale,
            unitPricePaisa: 9000,
            originalUnitPricePaisa: 9000,
          ),
        ],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 36000),
        ],
      ),
    );
    expect(sale1Res.sale.cogsTotalPaisa, 24000);
    expect(sale1Res.sale.items.single.unitCostPaisa, 6000);

    // Step 3: Purchase #2 (Price Spike!) -> 14 kg @ 100.00 BDT/kg = 1400.00 BDT
    // Prior stock = 6 kg @ 60.00 (360.00). Incoming = 14 kg @ 100.00 (1400.00).
    // New stock = 20 kg. New MWAC = 176000 / 20 = 8800 paisa (88.00 BDT/kg).
    await financeRepo.createPurchase(
      session: fx.owner,
      input: PurchaseCreateInput(
        idempotencyKey: 'pur-hc-2',
        storeId: fx.store1.id,
        supplierId: sup.id,
        items: [
          PurchaseLineInput(
            variantId: rice.primaryVariant.id,
            qtyScaled: 14 * ScaledQty.scale,
            unitCostPaisa: 10000,
          ),
        ],
      ),
    );

    // Verify Sale #1 historical COGS was NEVER rewritten!
    final sale1AfterP2 = await posRepo.getSaleById(
      session: fx.owner,
      saleId: sale1Res.sale.id,
    );
    expect(sale1AfterP2!.cogsTotalPaisa, 24000);
    expect(sale1AfterP2.items.single.unitCostPaisa, 6000);

    // Step 4: Sale #2 -> Sell 5 kg @ 110.00 BDT/kg = 550.00 BDT
    // Locked Historical COGS = 5 * 88.00 = 440.00 (44000 paisa)
    final sale2Res = await posRepo.commitSale(
      session: fx.owner,
      input: SaleCheckoutInput(
        idempotencyKey: 'sale-hc-2',
        lines: [
          CartLineDraft(
            lineKey: 'rice-2',
            productId: rice.id,
            variantId: rice.primaryVariant.id,
            unitId: fx.kgUnit.id,
            unitSymbol: 'kg',
            productName: rice.name,
            qtyScaled: 5 * ScaledQty.scale,
            unitPricePaisa: 11000,
            originalUnitPricePaisa: 11000,
          ),
        ],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 55000),
        ],
      ),
    );
    expect(sale2Res.sale.cogsTotalPaisa, 44000);

    // Step 5: Purchase #3 (Huge Drop!) -> 15 kg @ 40.00 BDT/kg
    // Prior stock = 15 kg @ 88.00. New stock = 30 kg. New MWAC = (132000 + 60000)/30 = 6400 paisa.
    await financeRepo.createPurchase(
      session: fx.owner,
      input: PurchaseCreateInput(
        idempotencyKey: 'pur-hc-3',
        storeId: fx.store1.id,
        supplierId: sup.id,
        items: [
          PurchaseLineInput(
            variantId: rice.primaryVariant.id,
            qtyScaled: 15 * ScaledQty.scale,
            unitCostPaisa: 4000,
          ),
        ],
      ),
    );

    // Verify closed sales STILL hold exact historical COGS (240.00 & 440.00), NOT 64.00!
    final sale1Final = await posRepo.getSaleById(
      session: fx.owner,
      saleId: sale1Res.sale.id,
    );
    final sale2Final = await posRepo.getSaleById(
      session: fx.owner,
      saleId: sale2Res.sale.id,
    );
    expect(sale1Final!.cogsTotalPaisa, 24000);
    expect(sale2Final!.cogsTotalPaisa, 44000);

    // Verify P&L math independently:
    // Revenue = 36000 + 55000 = 91000 (910.00)
    // Historical COGS = 24000 + 44000 = 68000 (680.00)
    // Gross Profit = 91000 - 68000 = 23000 (230.00)
    // Gross Margin = 23000 * 10000 / 91000 = 2527.4725 -> 2527 bps (25.27%)
    // Inventory Cost Valuation = 30 kg * 6400 = 192000 (1920.00)
    final pnl = await financeRepo.generateProfitAndLossReport(
      session: fx.owner,
      storeId: fx.store1.id,
    );
    expect(pnl.netRevenuePaisa, 91000);
    expect(pnl.netCogsPaisa, 68000);
    expect(pnl.grossProfitPaisa, 23000);
    expect(pnl.grossMarginBps, 2527);
    expect(pnl.inventoryCostValuationPaisa, 192000);
  });

  test('Full end-to-end purchasing, returns, expenses, customer due, reconciliation, transfers, write-offs, stock audit, and P&L reconciliation', () async {
    final fx = await seedTwoStoreFixture();

    final widget = await catalogRepo.upsertProduct(
      session: fx.owner,
      input: ProductWriteInput(
        name: 'Widget Pack',
        categoryName: 'Hardware',
        baseUnitId: fx.pcsUnit.id,
        verticalType: ProductVerticalType.general,
        assignedStoreIds: [fx.store1.id, fx.store2.id],
        unitConversions: [
          ProductUnitConversionInput(
            unitId: fx.boxUnit.id,
            factorToBaseScaled: 10 * ScaledQty.scale,
          ),
        ],
        variants: const [
          ProductVariantInput(
            sku: 'WDG-100',
            variantName: 'Standard',
            purchasePricePaisa: 0,
            sellingPricePaisa: 8000, // 80.00 BDT/pc
          ),
        ],
      ),
    );

    // 1. Open Cash Shift on Store 1 with 3,000.00 BDT float (300000 paisa)
    final shift = await posRepo.openCashShift(
      session: fx.owner,
      openingCashPaisa: 300000,
      notes: 'Morning float',
    );

    // 2. Create Supplier Alpha with 100.00 opening payable (10000 paisa)
    final alpha = await financeRepo.upsertSupplier(
      session: fx.owner,
      name: 'Alpha Wholesalers',
      phone: '01722222222',
      openingPayablePaisa: 10000,
    );
    expect(alpha.currentPayablePaisa, 10000);

    // 3. Purchase P1: Buy 10 Box (= 100 pcs) @ 500.00/Box = 5,000.00 (500000 paisa)
    // Effective base unit cost = 5000 paisa (50.00/pc).
    // Pay 2,000.00 upfront in Cash from Drawer -> remaining bill due = 3,000.00 (300000).
    // Supplier Alpha payable becomes 10000 + 300000 = 310000.
    final p1 = await financeRepo.createPurchase(
      session: fx.owner,
      input: PurchaseCreateInput(
        idempotencyKey: 'pur-e2e-1',
        storeId: fx.store1.id,
        supplierId: alpha.id,
        supplierInvoiceNo: 'SUP-INV-99',
        paidPaisa: 200000,
        paymentMethod: PosPaymentMethod.cash,
        paidFromCashDrawer: true,
        items: [
          PurchaseLineInput(
            variantId: widget.primaryVariant.id,
            unitId: fx.boxUnit.id,
            qtyScaled: 10 * ScaledQty.scale,
            unitCostPaisa: 50000,
          ),
        ],
      ),
    );
    expect(p1.totalPaisa, 500000);
    expect(p1.duePaisa, 300000);
    expect(p1.status, PurchaseStatus.partialPaid);

    // 4. Purchase Return PR1: Return 1 Box (= 10 pcs) via supplier_credit -> 500.00 (50000)
    // Stock: 100 -> 90 pcs. Alpha Payable: 310000 -> 260000. P1 due: 300000 -> 250000.
    final pr1 = await financeRepo.createPurchaseReturn(
      session: fx.owner,
      input: PurchaseReturnCreateInput(
        idempotencyKey: 'pr-e2e-1',
        purchaseId: p1.id,
        settlementMethod: 'supplier_credit',
        reason: 'Damaged outer box on arrival',
        items: [
          PurchaseReturnLineInput(
            purchaseItemId: p1.items.single.id,
            qtyScaled: 1 * ScaledQty.scale,
          ),
        ],
      ),
    );
    expect(pr1.totalRefundPaisa, 50000);
    final p1AfterRet = await financeRepo.getPurchaseById(
      session: fx.owner,
      purchaseId: p1.id,
    );
    expect(p1AfterRet!.duePaisa, 250000);
    expect(p1AfterRet.status, PurchaseStatus.partiallyReturned);

    // 5. Supplier Payment SP1: Pay 1,100.00 (110000) via Bank Transfer against P1
    // Alpha Payable: 260000 -> 150000.
    final sp1 = await financeRepo.recordSupplierPayment(
      session: fx.owner,
      idempotencyKey: 'sp-e2e-1',
      supplierId: alpha.id,
      purchaseId: p1.id,
      amountPaisa: 110000,
      method: PosPaymentMethod.bankTransfer,
      paidFromCashDrawer: false,
      notes: 'BEFTN settlement',
    );
    expect(sp1.balanceAfterPaisa, 150000);

    // 6. Customer C1 Sale S1: Sell 20 pcs @ 80.00 = 1,600.00 (160000)
    // Paid 1,000.00 (100000) Cash + 600.00 (60000) Due.
    // COGS = 20 * 5000 = 100000. Stock: 90 -> 70 pcs.
    final cust = await posRepo.upsertCustomer(
      session: fx.owner,
      name: 'Karim Traders',
      phone: '01811111111',
      creditLimitPaisa: 200000,
    );
    await posRepo.commitSale(
      session: fx.owner,
      input: SaleCheckoutInput(
        idempotencyKey: 'sale-e2e-1',
        customerId: cust.id,
        allowPartialDue: true,
        lines: [
          CartLineDraft(
            lineKey: 'w-1',
            productId: widget.id,
            variantId: widget.primaryVariant.id,
            unitId: fx.pcsUnit.id,
            unitSymbol: 'pcs',
            productName: widget.name,
            qtyScaled: 20 * ScaledQty.scale,
            unitPricePaisa: 8000,
            originalUnitPricePaisa: 8000,
          ),
        ],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 100000),
        ],
      ),
    );

    // 7. Customer Due Collection (400.00 Cash -> due 600 -> 200)
    // & Manual Ledger Adjustment (-50.00 goodwill write-off -> due 200 -> 150)
    await posRepo.collectCustomerDue(
      session: fx.owner,
      customerId: cust.id,
      amountPaisa: 40000,
      method: PosPaymentMethod.cash,
      notes: 'Cash recovery',
      idempotencyKey: 'due-e2e-1',
    );
    final adjEntry = await posRepo.adjustCustomerLedger(
      session: fx.owner,
      customerId: cust.id,
      deltaPaisa: -5000,
      reason: 'Loyal customer rounding waiver',
      idempotencyKey: 'adj-e2e-1',
    );
    expect(adjEntry.balanceAfterPaisa, 15000);

    // 8. Operating Expenses:
    // E1: 150.00 (15000) Cash from drawer
    // E2: 80.00 (8000) Cash from drawer, then REVERSED cleanly
    final cats = await financeRepo.ensureDefaultExpenseCategories(
      fx.owner.business.id,
    );
    final utilCat = cats.firstWhere((c) => c.name == 'Utilities');
    await financeRepo.recordExpense(
      session: fx.owner,
      idempotencyKey: 'exp-e2e-1',
      storeId: fx.store1.id,
      categoryId: utilCat.id,
      title: 'DESCO Electricity',
      amountPaisa: 15000,
      paymentMethod: PosPaymentMethod.cash,
      paidFromCashDrawer: true,
    );
    final expDup = await financeRepo.recordExpense(
      session: fx.owner,
      idempotencyKey: 'exp-e2e-2',
      storeId: fx.store1.id,
      categoryId: utilCat.id,
      title: 'Duplicate Water Voucher',
      amountPaisa: 8000,
      paymentMethod: PosPaymentMethod.cash,
      paidFromCashDrawer: true,
    );
    final reversedExp = await financeRepo.reverseExpense(
      session: fx.owner,
      expenseId: expDup.id,
      reason: 'Entered twice by mistake',
    );
    expect(reversedExp.isReversed, isTrue);

    // 9. Sale S2: Sell 10 pcs @ 90.00 = 900.00 (90000) paid via bKash (COGS = 50000)
    // Stock: 70 -> 60 pcs.
    final s2 = await posRepo.commitSale(
      session: fx.owner,
      input: SaleCheckoutInput(
        idempotencyKey: 'sale-e2e-2',
        lines: [
          CartLineDraft(
            lineKey: 'w-2',
            productId: widget.id,
            variantId: widget.primaryVariant.id,
            unitId: fx.pcsUnit.id,
            unitSymbol: 'pcs',
            productName: widget.name,
            qtyScaled: 10 * ScaledQty.scale,
            unitPricePaisa: 9000,
            originalUnitPricePaisa: 9000,
          ),
        ],
        payments: const [
          SalePaymentInput(
            method: PosPaymentMethod.bkash,
            amountPaisa: 90000,
            transactionRef: 'BK999',
          ),
        ],
      ),
    );

    // 10. Partial Sale Return R1 on S2: Return 3 pcs (2 restock + 1 damaged) -> 270.00 (27000) Cash refund
    // Stock: 60 + 2 = 62 pcs (the 1 damaged unit is not returned to sellable stock).
    await posRepo.processSaleReturn(
      session: fx.owner,
      input: SaleReturnInput(
        idempotencyKey: 'ret-e2e-1',
        saleId: s2.sale.id,
        items: [
          SaleReturnLineInput(
            saleItemId: s2.sale.items.single.id,
            qtyScaled: 2 * ScaledQty.scale,
            restockCondition: ReturnRestockCondition.restock,
          ),
          SaleReturnLineInput(
            saleItemId: s2.sale.items.single.id,
            qtyScaled: 1 * ScaledQty.scale,
            restockCondition: ReturnRestockCondition.damaged,
          ),
        ],
        refundMethod: 'cash',
        reason: '2 unopened + 1 cracked casing',
      ),
    );

    // 11. Inter-Store Transfer: Move 10 pcs Store 1 (62 -> 52) -> Store 2 (0 -> 10)
    await catalogRepo.transferStockBetweenStores(
      session: fx.owner,
      fromStoreId: fx.store1.id,
      toStoreId: fx.store2.id,
      variantId: widget.primaryVariant.id,
      inputQtyScaled: 10 * ScaledQty.scale,
      note: 'Replenish Uttara branch',
    );
    var wReloaded = await catalogRepo.getProductById(
      session: fx.owner,
      productId: widget.id,
    );
    expect(wReloaded!.totalOnHandForStore(fx.store1.id), 52 * ScaledQty.scale);
    expect(wReloaded.totalOnHandForStore(fx.store2.id), 10 * ScaledQty.scale);

    // 12. Damaged Stock Write-Off on Store 1: -2 pcs -> 50 pcs left (Loss = 2 * 5000 = 10000)
    await catalogRepo.adjustStock(
      session: fx.owner,
      storeId: fx.store1.id,
      variantId: widget.primaryVariant.id,
      inputQtyDeltaScaled: -2 * ScaledQty.scale,
      reason: StockAdjustmentReason.damage,
      reasonNote: 'Forklift puncture in warehouse',
    );

    // 13. Physical Stock Audit on Store 1: Count 49 pcs vs system 50 pcs (-1 pc shrinkage = -5000)
    final audit = await financeRepo.createAndPostStockAudit(
      session: fx.owner,
      idempotencyKey: 'audit-e2e-1',
      storeId: fx.store1.id,
      notes: 'Monthly cycle count',
      lines: [
        StockAuditCountLineInput(
          variantId: widget.primaryVariant.id,
          countedQtyScaled: 49 * ScaledQty.scale,
          notes: '1 unit missing on rack',
        ),
      ],
    );
    expect(audit.totalVarianceQtyScaled, -1 * ScaledQty.scale);
    expect(audit.totalVarianceCostPaisa, -5000);

    wReloaded = await catalogRepo.getProductById(
      session: fx.owner,
      productId: widget.id,
    );
    expect(wReloaded!.totalOnHandForStore(fx.store1.id), 49 * ScaledQty.scale);

    // 14. Verify EXACT Store 1 Cash Reconciliation before closing:
    // Expected cash =
    //   + 300000 (Opening Float)
    //   + 100000 (S1 Cash Sale)
    //   +  40000 (C1 Cash Due Collection)
    //   +   8000 (Reversal return of E2 duplicate cash voucher into drawer)
    //   -  27000 (R1 Cash Refund)
    //   - 200000 (P1 Upfront Cash Payment from drawer)
    //   -  15000 (E1 DESCO Electricity cash voucher)
    //   -   8000 (E2 original voucher out before reversal)
    //   = 198000 paisa (1,980.00 BDT)
    final preCloseRecon = await financeRepo.getShiftReconciliation(
      session: fx.owner,
      shiftId: shift.id,
    );
    expect(preCloseRecon.shift.expectedCashPaisa, 198000);
    expect(preCloseRecon.cashDueCollectionsPaisa, 40000);
    expect(preCloseRecon.cashExpensesPaisa, 15000);
    expect(preCloseRecon.cashSupplierOutflowsPaisa, 200000);
    expect(
      preCloseRecon.nonCashMethodTotalsPaisa[PosPaymentMethod.bkash],
      90000,
    );

    // Close shift with physical count = 197000 (10.00 BDT shortage -> variance = -1000)
    final closedShift = await posRepo.closeCashShift(
      session: fx.owner,
      shiftId: shift.id,
      countedCashPaisa: 197000,
      notes: 'Missing 10 BDT coin',
    );
    expect(closedShift.variancePaisa, -1000);

    // 15. Verify EXACT Store 1 Profit & Loss Statement:
    // Gross Sales Revenue (Ex-Tax) = 160000 (S1) + 90000 (S2) = 250000
    // Less Sales Returns (Ex-Tax)  =  27000 (R1)
    // Net Revenue                  = 223000 (2,230.00)
    // Gross Historical COGS        = 100000 (S1: 20*50) + 50000 (S2: 10*50) = 150000
    // Less Restocked Return COGS   =  10000 (R1: 2 restocked * 50)
    // Net Historical COGS          = 140000 (1,400.00)
    // Gross Profit                 = 223000 - 140000 = 83000 (830.00)
    // Less Operating Expenses      =  15000 (E1 active; E2 reversed)
    // Operating Net Profit         =  83000 - 15000 = 68000 (680.00)
    // Less Damage & Audit Shrinkage=  10000 (2 pcs dmg) + 5000 (1 pc audit) = 15000
    // Net Profit After Write-Offs  =  68000 - 15000 = 53000 (530.00)
    // Store 1 Stock Valuation      =  49 pcs * 5000 = 245000 (2,450.00)
    final store1Pnl = await financeRepo.generateProfitAndLossReport(
      session: fx.owner,
      storeId: fx.store1.id,
    );
    expect(store1Pnl.grossSalesRevenueExTaxPaisa, 250000);
    expect(store1Pnl.salesReturnsExTaxPaisa, 27000);
    expect(store1Pnl.netRevenuePaisa, 223000);
    expect(store1Pnl.grossCogsPaisa, 150000);
    expect(store1Pnl.returnedRestockCogsPaisa, 10000);
    expect(store1Pnl.netCogsPaisa, 140000);
    expect(store1Pnl.grossProfitPaisa, 83000);
    expect(store1Pnl.operatingExpensesPaisa, 15000);
    expect(store1Pnl.operatingNetProfitPaisa, 68000);
    expect(store1Pnl.inventoryWriteOffLossPaisa, 15000);
    expect(store1Pnl.inventoryAuditSurplusPaisa, 0);
    expect(store1Pnl.netProfitAfterWriteOffsPaisa, 53000);
    expect(store1Pnl.customerReceivableBalancePaisa, 15000);
    expect(store1Pnl.supplierPayableBalancePaisa, 150000);
    expect(store1Pnl.inventoryCostValuationPaisa, 245000);

    // Business-wide Valuation across BOTH Store 1 (49 pcs) + Store 2 (10 pcs) = 59 * 5000 = 295000
    final bizPnl = await financeRepo.generateProfitAndLossReport(
      session: fx.owner,
    );
    expect(bizPnl.inventoryCostValuationPaisa, 295000);

    // 16. Verify Unified Payment History & RBAC Filtering
    final ownerPayHist = await financeRepo.listPaymentHistory(
      session: fx.owner,
    );
    expect(
      ownerPayHist.map((e) => e.category).toSet(),
      containsAll({
        PaymentHistoryCategory.salePayment,
        PaymentHistoryCategory.saleRefund,
        PaymentHistoryCategory.customerDueCollection,
        PaymentHistoryCategory.purchasePayment,
        PaymentHistoryCategory.supplierPayment,
        PaymentHistoryCategory.expenseOutflow,
      }),
    );

    // 17. Strict Cashier RBAC Checks (REQ-SEC-001)
    await expectLater(
      () => financeRepo.listSuppliers(session: fx.cashier),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      () => financeRepo.listPurchases(session: fx.cashier),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      () => financeRepo.listExpenses(session: fx.cashier),
      throwsA(isA<PermissionDeniedException>()),
    );
    await expectLater(
      () => financeRepo.generateProfitAndLossReport(session: fx.cashier),
      throwsA(isA<PermissionDeniedException>()),
    );
    final cashierHist = await financeRepo.listPaymentHistory(
      session: fx.cashier,
    );
    expect(
      cashierHist.any(
        (h) =>
            h.category == PaymentHistoryCategory.purchasePayment ||
            h.category == PaymentHistoryCategory.supplierPayment ||
            h.category == PaymentHistoryCategory.expenseOutflow,
      ),
      isFalse,
    );
  });
}
