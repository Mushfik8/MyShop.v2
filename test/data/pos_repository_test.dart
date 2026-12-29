import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/pos_models.dart';
import 'package:hishabflow/core/domain/rbac_permissions.dart';
import 'package:hishabflow/core/domain/tenancy_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/hardware/esc_pos_receipt_builder.dart';
import 'package:hishabflow/core/security/password_hasher.dart';
import 'package:hishabflow/core/security/secure_vault_port.dart';
import 'package:hishabflow/data/local/database/app_database.dart';
import 'package:hishabflow/data/local/repositories/catalog_inventory_repository.dart';
import 'package:hishabflow/data/local/repositories/ledger_audit_outbox_writer.dart';
import 'package:hishabflow/data/local/repositories/pos_repository.dart';
import 'package:hishabflow/data/local/repositories/tenancy_auth_repository.dart';
import 'package:hishabflow/platform/hardware/receipt_pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late AppDatabase db;
  late TenancyAuthRepository authRepo;
  late CatalogInventoryRepository catalogRepo;
  late PosRepository posRepo;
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
  });

  tearDown(() async {
    await db.close();
  });

  Future<
    ({
      AuthenticatedStaffSession owner,
      AuthenticatedStaffSession cashier,
      ProductAggregate napa,
      ProductAggregate milk,
      MeasureUnitEntity boxUnit,
    })
  >
  seedRetailFixture({
    OfflineStockMode primaryStoreMode = OfflineStockMode.strict,
  }) async {
    final owner = await authRepo.createBusinessOnboarding(
      businessName: 'Sonar Bangla Super Shop',
      legalName: 'Sonar Bangla Enterprise Ltd.',
      binVatNumber: '001234567-0201',
      businessPhone: '01711000000',
      categories: [BusinessCategory.grocery, BusinessCategory.pharmacy],
      storeName: 'Dhanmondi Counter',
      storeCode: 'DHN01',
      offlineStockMode: primaryStoreMode,
      additionalStores: const [
        OnboardingStoreInput(
          name: 'Uttara Allocated Branch',
          code: 'UTR02',
          offlineStockMode: OfflineStockMode.allocated,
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
      storeIds: [owner.activeStore.id],
    );

    final cashier = await authRepo.authenticateWithPassword(
      businessId: owner.business.id,
      username: 'nadia',
      password: 'password123',
    );

    final units = await catalogRepo.listUnits(owner);
    final pcsUnit = units.firstWhere((u) => u.symbol == 'pcs');
    final boxUnit = units.firstWhere((u) => u.symbol == 'box');

    final napa = await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Napa Extra 500mg',
        categoryName: 'Pharmacy',
        baseUnitId: pcsUnit.id,
        verticalType: ProductVerticalType.pharmacy,
        trackInventory: true,
        trackBatchExpiry: true,
        lowStockThresholdScaled: ScaledQty.fromDouble(5).scaled,
        assignedStoreIds: [for (final s in owner.accessibleStores) s.id],
        unitConversions: [
          ProductUnitConversionInput(
            unitId: boxUnit.id,
            factorToBaseScaled: ScaledQty.fromDouble(10).scaled,
          ),
        ],
        variants: [
          ProductVariantInput(
            sku: 'MED-NAPA',
            variantName: 'Strip 10s',
            purchasePricePaisa: 1800,
            sellingPricePaisa: 2500, // 25.00 BDT
            barcodes: const [
              BarcodeAliasInput(value: '8901234567893', isPrimary: true),
              BarcodeAliasInput(value: 'NAPA-500-C128'),
            ],
            initialStockByStoreScaled: {
              owner.accessibleStores[0].id: ScaledQty.fromDouble(50).scaled,
              owner.accessibleStores[1].id: ScaledQty.fromDouble(50).scaled,
            },
            initialBatchNumber: 'B-2027A',
            initialExpiryDateMs: 1830000000000,
          ),
        ],
      ),
    );

    final milk = await catalogRepo.upsertProduct(
      session: owner,
      input: ProductWriteInput(
        name: 'Fresh Milk 1L',
        categoryName: 'Grocery',
        baseUnitId: pcsUnit.id,
        verticalType: ProductVerticalType.grocery,
        trackInventory: true,
        lowStockThresholdScaled: ScaledQty.fromDouble(2).scaled,
        assignedStoreIds: [for (final s in owner.accessibleStores) s.id],
        variants: [
          ProductVariantInput(
            sku: 'GRC-MILK',
            variantName: 'Default',
            purchasePricePaisa: 7500,
            sellingPricePaisa: 9500, // 95.00 BDT
            barcodes: const [
              BarcodeAliasInput(value: 'MILK-1L-88', isPrimary: true),
            ],
            initialStockByStoreScaled: {
              owner.accessibleStores[0].id: ScaledQty.fromDouble(1).scaled,
              owner.accessibleStores[1].id: ScaledQty.fromDouble(12).scaled,
            },
          ),
        ],
      ),
    );

    return (
      owner: owner,
      cashier: cashier,
      napa: napa,
      milk: milk,
      boxUnit: boxUnit,
    );
  }

  test('Cash sale with unit conversion, manual item, VAT & durable stock/outbox/audit reconciliation', () async {
    final fx = await seedRetailFixture();

    final res = await posRepo.commitSale(
      session: fx.cashier,
      input: SaleCheckoutInput(
        idempotencyKey: 'sale-unit-1',
        lines: [
          // Sell 2 boxes = 20 pcs @ 250 BDT/box = 500.00 BDT
          CartLineDraft(
            lineKey: 'napa_box',
            productId: fx.napa.id,
            variantId: fx.napa.primaryVariant.id,
            unitId: fx.boxUnit.id,
            unitSymbol: fx.boxUnit.symbol,
            unitMultiplierScaled: ScaledQty.fromDouble(10).scaled,
            productName: fx.napa.name,
            variantName: fx.napa.primaryVariant.variantName,
            sku: fx.napa.primaryVariant.sku,
            qtyScaled: ScaledQty.fromDouble(2).scaled,
            unitPricePaisa: 25000,
            originalUnitPricePaisa: 25000,
          ),
          // Manual service item @ 50.00 BDT
          const CartLineDraft(
            lineKey: 'manual_bag',
            productName: 'Gift Wrapping Service',
            qtyScaled: ScaledQty.scale,
            unitPricePaisa: 5000,
            originalUnitPricePaisa: 5000,
            trackInventory: false,
            isManualItem: true,
          ),
        ],
        cartTaxRateBps: 500, // 5% VAT on 550 = 27.50 -> Total = 577.50
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 60000),
        ],
      ),
    );

    expect(res.wasIdempotentReplay, isFalse);
    expect(res.sale.subtotalPaisa, 55000);
    expect(res.sale.taxPaisa, 2750);
    expect(res.sale.totalPaisa, 57750);
    expect(res.sale.paidPaisa, 57750);
    expect(res.sale.changeGivenPaisa, 2250);
    expect(res.sale.duePaisa, 0);
    expect(res.sale.syncState, SaleSyncState.localOnly);
    // Cashier must NEVER see COGS or unit cost!
    expect(res.sale.cogsTotalPaisa, isNull);
    expect(res.sale.items.first.unitCostPaisa, isNull);

    // Owner DOES see COGS snapshot (20 pcs * 18.00 = 360.00 BDT)
    final ownerView = await posRepo.getSaleById(
      session: fx.owner,
      saleId: res.sale.id,
    );
    expect(ownerView!.cogsTotalPaisa, 36000);
    expect(ownerView.items.first.unitCostPaisa, 1800);

    // Stock balance & ledger algebraic check (AC-INV-001): 50 - 20 = 30 pcs remaining
    final reloadedNapa = await catalogRepo.getProductById(
      session: fx.owner,
      productId: fx.napa.id,
    );
    expect(
      reloadedNapa!.totalOnHandForStore(fx.owner.activeStore.id),
      ScaledQty.fromDouble(30).scaled,
    );

    final movements = await catalogRepo.listStockMovements(
      session: fx.owner,
      storeId: fx.owner.activeStore.id,
    );
    final sumDelta = movements
        .where((m) => m.variantId == fx.napa.primaryVariant.id)
        .fold<int>(0, (acc, m) => acc + m.qtyDeltaScaled);
    expect(sumDelta, ScaledQty.fromDouble(30).scaled);

    // Verify outbox + hash-chained audit logs atomically recorded
    final outbox = await authRepo.listPendingOutbox(fx.owner.business.id);
    expect(outbox.any((o) => o.operationType == 'COMMIT_SALE'), isTrue);
    final chainCheck = await authRepo.verifyDeviceAuditIntegrity(fx.owner);
    expect(chainCheck.isValid, isTrue);
  });

  test('Split multi-tender (Cash + bKash + Nagad + Rocket + Card + Due) and Baki collection', () async {
    final fx = await seedRetailFixture();
    final customer = await posRepo.upsertCustomer(
      session: fx.cashier,
      name: 'Rahim Uddin',
      phone: '01712345678',
      creditLimitPaisa: 50000, // 500 BDT limit
    );

    final res = await posRepo.commitSale(
      session: fx.cashier,
      input: SaleCheckoutInput(
        idempotencyKey: 'sale-split-1',
        customerId: customer.id,
        allowPartialDue: true,
        lines: [
          CartLineDraft(
            lineKey: 'napa_40',
            productId: fx.napa.id,
            variantId: fx.napa.primaryVariant.id,
            unitId: fx.napa.baseUnit?.id,
            unitSymbol: 'pcs',
            productName: fx.napa.name,
            qtyScaled: ScaledQty.fromDouble(40).scaled,
            unitPricePaisa: 2500, // 40 * 25 = 1,000.00 BDT
            originalUnitPricePaisa: 2500,
          ),
        ],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 20000),
          SalePaymentInput(
            method: PosPaymentMethod.bkash,
            amountPaisa: 20000,
            transactionRef: 'BKX100',
          ),
          SalePaymentInput(
            method: PosPaymentMethod.nagad,
            amountPaisa: 15000,
            transactionRef: 'NGD200',
          ),
          SalePaymentInput(
            method: PosPaymentMethod.rocket,
            amountPaisa: 10000,
            transactionRef: 'RKT300',
          ),
          SalePaymentInput(
            method: PosPaymentMethod.card,
            amountPaisa: 10000,
            transactionRef: 'POS400',
          ),
        ], // Immediate = 750.00 BDT, Due (Baki) = 250.00 BDT
      ),
    );

    expect(res.sale.totalPaisa, 100000);
    expect(res.sale.paidPaisa, 75000);
    expect(res.sale.duePaisa, 25000);
    expect(res.sale.payments.length, 6); // 5 immediate + 1 customer_due

    var customers = await posRepo.listCustomers(
      session: fx.cashier,
      dueOnly: true,
    );
    expect(customers.single.currentBalancePaisa, 25000);

    // Collect 150.00 BDT partial due in bKash -> remaining Baki = 100.00 BDT
    final ledgerEntry = await posRepo.collectCustomerDue(
      session: fx.cashier,
      customerId: customer.id,
      amountPaisa: 15000,
      method: PosPaymentMethod.bkash,
      notes: 'Partial settlement',
      idempotencyKey: 'due-col-1',
    );
    expect(ledgerEntry.balanceAfterPaisa, 10000);

    customers = await posRepo.listCustomers(session: fx.cashier, dueOnly: true);
    expect(customers.single.currentBalancePaisa, 10000);
  });

  test('Failed payments, Walk-in Due, discount cap & credit limit rollback cleanly with zero discard', () async {
    final fx = await seedRetailFixture();
    final milkLine = CartLineDraft(
      lineKey: 'milk_1',
      productId: fx.milk.id,
      variantId: fx.milk.primaryVariant.id,
      unitId: fx.milk.baseUnit?.id,
      unitSymbol: 'pcs',
      productName: fx.milk.name,
      qtyScaled: ScaledQty.scale,
      unitPricePaisa: 9500,
      originalUnitPricePaisa: 9500,
    );

    // 1. Shortfall without partial due -> PaymentShortfallException + rollback
    await expectLater(
      () => posRepo.commitSale(
        session: fx.cashier,
        input: SaleCheckoutInput(
          idempotencyKey: 'fail-shortfall',
          lines: [milkLine],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 5000),
          ],
        ),
      ),
      throwsA(isA<PaymentShortfallException>()),
    );

    // 2. Partial due with Walk-in (no customer) -> rejected
    await expectLater(
      () => posRepo.commitSale(
        session: fx.cashier,
        input: SaleCheckoutInput(
          idempotencyKey: 'fail-walkin-due',
          allowPartialDue: true,
          lines: [milkLine],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 5000),
          ],
        ),
      ),
      throwsA(isA<ValidationDomainException>()),
    );

    // 3. Cashier exceeding 5% discount ceiling -> DiscountCapExceededException
    await expectLater(
      () => posRepo.commitSale(
        session: fx.cashier,
        input: SaleCheckoutInput(
          idempotencyKey: 'fail-disc',
          lines: [milkLine],
          cartDiscountKind: DiscountKind.percentBps,
          cartDiscountValue: 2000, // 20% > 5% Cashier cap
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 7600),
          ],
        ),
      ),
      throwsA(isA<DiscountCapExceededException>()),
    );

    // 4. Stock MUST remain untouched (1 unit intact) & zero sales persisted
    final sales = await posRepo.listSales(session: fx.owner);
    expect(sales, isEmpty);
    final milkAfter = await catalogRepo.getProductById(
      session: fx.owner,
      productId: fx.milk.id,
    );
    expect(
      milkAfter!.totalOnHandForStore(fx.owner.activeStore.id),
      ScaledQty.scale,
    );

    // 5. Retrying discount with Supervisor (Owner) approval succeeds without elevating Cashier
    final supOk = await authRepo.verifySupervisorOverride(
      currentSession: fx.cashier,
      supervisorUsername: 'owner',
      secretPinOrPassword: '1234',
      requiredPermission: HishabPermission.posDiscountApply,
      reason: 'VIP regular customer',
    );
    final approvedRes = await posRepo.commitSale(
      session: fx.cashier,
      input: SaleCheckoutInput(
        idempotencyKey: 'pass-disc-override',
        lines: [milkLine],
        cartDiscountKind: DiscountKind.percentBps,
        cartDiscountValue: 2000,
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 7600),
        ],
        supervisorOverrideUserId: supOk.id,
        supervisorOverrideReason: 'VIP regular customer',
      ),
    );
    expect(approvedRes.sale.totalPaisa, 7600);
    expect(approvedRes.sale.discountApprovedByUserId, fx.owner.staffUser.id);
  });

  test('Concurrent checkout contention on 1 remaining unit allows strictly ONE winner (zero negative stock)', () async {
    final fx = await seedRetailFixture();
    final milkLine = CartLineDraft(
      lineKey: 'milk_1',
      productId: fx.milk.id,
      variantId: fx.milk.primaryVariant.id,
      unitId: fx.milk.baseUnit?.id,
      unitSymbol: 'pcs',
      productName: fx.milk.name,
      qtyScaled: ScaledQty.scale,
      unitPricePaisa: 9500,
      originalUnitPricePaisa: 9500,
    );

    final f1 = posRepo
        .commitSale(
          session: fx.cashier,
          input: SaleCheckoutInput(
            idempotencyKey: 'concurrent-A',
            lines: [milkLine],
            payments: const [
              SalePaymentInput(
                method: PosPaymentMethod.cash,
                amountPaisa: 9500,
              ),
            ],
          ),
        )
        .then<Object>((v) => v)
        .catchError((Object e) => e);

    final f2 = posRepo
        .commitSale(
          session: fx.owner,
          input: SaleCheckoutInput(
            idempotencyKey: 'concurrent-B',
            lines: [milkLine],
            payments: const [
              SalePaymentInput(
                method: PosPaymentMethod.cash,
                amountPaisa: 9500,
              ),
            ],
          ),
        )
        .then<Object>((v) => v)
        .catchError((Object e) => e);

    final outcomes = await Future.wait([f1, f2]);
    final successes = outcomes.whereType<SaleCheckoutResult>().toList();
    final policyErrors = outcomes.whereType<PosStockPolicyException>().toList();

    expect(successes.length, 1);
    expect(policyErrors.length, 1);
    expect(
      policyErrors.single.code,
      StockPolicyViolationCode.insufficientStock,
    );

    final milkAfter = await catalogRepo.getProductById(
      session: fx.owner,
      productId: fx.milk.id,
    );
    expect(milkAfter!.totalOnHandForStore(fx.owner.activeStore.id), 0);
  });

  test('Duplicate submission idempotency sequentially and concurrently produces exactly ONE sale & ONE stock deduction', () async {
    final fx = await seedRetailFixture();
    final line = CartLineDraft(
      lineKey: 'milk_idemp',
      productId: fx.milk.id,
      variantId: fx.milk.primaryVariant.id,
      unitId: fx.milk.baseUnit?.id,
      unitSymbol: 'pcs',
      productName: fx.milk.name,
      qtyScaled: ScaledQty.scale,
      unitPricePaisa: 9500,
      originalUnitPricePaisa: 9500,
    );

    final input = SaleCheckoutInput(
      idempotencyKey: 'dup-retry-key-777',
      lines: [line],
      payments: const [
        SalePaymentInput(method: PosPaymentMethod.bkash, amountPaisa: 9500),
      ],
    );

    // Concurrent 3x identical submit
    final batch = await Future.wait([
      posRepo.commitSale(session: fx.cashier, input: input),
      posRepo.commitSale(session: fx.cashier, input: input),
      posRepo.commitSale(session: fx.cashier, input: input),
    ]);

    final firstSaleId = batch.first.sale.id;
    expect(batch.every((r) => r.sale.id == firstSaleId), isTrue);
    expect(batch.where((r) => !r.wasIdempotentReplay).length, 1);
    expect(batch.where((r) => r.wasIdempotentReplay).length, 2);

    // Sequential 4th retry also returns same sale
    final fourth = await posRepo.commitSale(session: fx.cashier, input: input);
    expect(fourth.sale.id, firstSaleId);
    expect(fourth.wasIdempotentReplay, isTrue);

    final allSales = await posRepo.listSales(session: fx.owner);
    expect(allSales.length, 1);
    final milkAfter = await catalogRepo.getProductById(
      session: fx.owner,
      productId: fx.milk.id,
    );
    expect(milkAfter!.totalOnHandForStore(fx.owner.activeStore.id), 0);
  });

  test(
    'Strict offline block vs Allocated offline quota stock policy enforcement',
    () async {
      final fx = await seedRetailFixture();
      // Switch business to cloud_synced mode
      await (db.update(
        db.businesses,
      )..where((b) => b.id.equals(fx.owner.business.id))).write(
        const BusinessesCompanion(deploymentMode: Value('cloud_synced')),
      );
      final strictOwner = await authRepo.switchActiveStore(
        session: fx.owner,
        storeId: fx.owner.accessibleStores[0].id,
      );
      final allocOwner = await authRepo.switchActiveStore(
        session: fx.owner,
        storeId: fx.owner.accessibleStores[1].id,
      );

      final trackedLine = CartLineDraft(
        lineKey: 'milk_tracked',
        productId: fx.milk.id,
        variantId: fx.milk.primaryVariant.id,
        unitId: fx.milk.baseUnit?.id,
        unitSymbol: 'pcs',
        productName: fx.milk.name,
        qtyScaled: ScaledQty.scale,
        unitPricePaisa: 9500,
        originalUnitPricePaisa: 9500,
      );

      // 1. Strict Stock Mode offline -> blocks tracked items cleanly (with canParkCart)
      await expectLater(
        () => posRepo.commitSale(
          session: strictOwner,
          input: SaleCheckoutInput(
            idempotencyKey: 'strict-offline-fail',
            isOnline: false,
            lines: [trackedLine],
            payments: const [
              SalePaymentInput(
                method: PosPaymentMethod.cash,
                amountPaisa: 9500,
              ),
            ],
          ),
        ),
        throwsA(
          predicate<PosStockPolicyException>(
            (e) =>
                e.code == StockPolicyViolationCode.strictOfflineBlocked &&
                e.canParkCart,
          ),
        ),
      );

      // Manual non-inventory item STILL commits offline under strict mode (AC-INV-004)
      final manualStrict = await posRepo.commitSale(
        session: strictOwner,
        input: const SaleCheckoutInput(
          idempotencyKey: 'strict-offline-manual',
          isOnline: false,
          lines: [
            CartLineDraft(
              lineKey: 'svc_1',
              productName: 'Consultation Fee',
              qtyScaled: ScaledQty.scale,
              unitPricePaisa: 20000,
              originalUnitPricePaisa: 20000,
              trackInventory: false,
              isManualItem: true,
            ),
          ],
          payments: [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 20000),
          ],
        ),
      );
      expect(manualStrict.sale.syncState, SaleSyncState.pendingSync);

      // 2. Allocated Offline Stock Mode on Store 2 (12 Milk in stock -> grant 10 to device)
      final alloc = await posRepo.grantOfflineAllocation(
        session: allocOwner,
        storeId: allocOwner.activeStore.id,
        deviceId: allocOwner.device.id,
        variantId: fx.milk.primaryVariant.id,
        allocatedQtyScaled: ScaledQty.fromDouble(10).scaled,
      );

      // Online store pool now has only 2 unallocated units (cannot sell 3 online!)
      await expectLater(
        () => posRepo.commitSale(
          session: allocOwner,
          input: SaleCheckoutInput(
            idempotencyKey: 'online-oversell-alloc',
            isOnline: true,
            lines: [
              trackedLine.copyWith(qtyScaled: ScaledQty.fromDouble(3).scaled),
            ],
            payments: const [
              SalePaymentInput(
                method: PosPaymentMethod.cash,
                amountPaisa: 28500,
              ),
            ],
          ),
        ),
        throwsA(isA<PosStockPolicyException>()),
      );

      // Offline allocated sells all 10 allocated units cleanly as Pending Cloud Sync
      final offSale = await posRepo.commitSale(
        session: allocOwner,
        input: SaleCheckoutInput(
          idempotencyKey: 'alloc-offline-10',
          isOnline: false,
          lines: [
            trackedLine.copyWith(qtyScaled: ScaledQty.fromDouble(10).scaled),
          ],
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 95000),
          ],
        ),
      );
      expect(offSale.sale.stockModeUsed, SaleStockModeUsed.allocatedOffline);
      expect(offSale.sale.syncState, SaleSyncState.pendingSync);
      expect(offSale.sale.allocationEpochId, alloc.allocationEpochId);

      // Selling 11th unit offline exceeds quota -> blocked cleanly
      await expectLater(
        () => posRepo.commitSale(
          session: allocOwner,
          input: SaleCheckoutInput(
            idempotencyKey: 'alloc-offline-11th',
            isOnline: false,
            lines: [trackedLine],
            payments: const [
              SalePaymentInput(
                method: PosPaymentMethod.cash,
                amountPaisa: 9500,
              ),
            ],
          ),
        ),
        throwsA(
          predicate<PosStockPolicyException>(
            (e) => e.code == StockPolicyViolationCode.allocationExceeded,
          ),
        ),
      );
    },
  );

  test('Sales returns (restock vs damaged), voiding, RBAC guard, cash shift variance, and PDF + ESC/POS generation', () async {
    final fx = await seedRetailFixture();
    final customer = await posRepo.upsertCustomer(
      session: fx.cashier,
      name: 'Karim Enterprise',
    );

    // Open cash shift with 1,000 BDT float
    final openedShift = await posRepo.openCashShift(
      session: fx.cashier,
      openingCashPaisa: 100000,
    );

    // Sale #1: 4 Napa @ 25.00 = 100.00 paid in Cash
    final sale1 = await posRepo.commitSale(
      session: fx.cashier,
      input: SaleCheckoutInput(
        idempotencyKey: 'sale-for-return',
        customerId: customer.id,
        lines: [
          CartLineDraft(
            lineKey: 'napa_4',
            productId: fx.napa.id,
            variantId: fx.napa.primaryVariant.id,
            unitId: fx.napa.baseUnit?.id,
            unitSymbol: 'pcs',
            productName: fx.napa.name,
            qtyScaled: ScaledQty.fromDouble(4).scaled,
            unitPricePaisa: 2500,
            originalUnitPricePaisa: 2500,
          ),
        ],
        payments: const [
          SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 10000),
        ],
      ),
    );

    // Cashier return attempt WITHOUT supervisor override fails
    await expectLater(
      () => posRepo.processSaleReturn(
        session: fx.cashier,
        input: SaleReturnInput(
          idempotencyKey: 'ret-unauth',
          saleId: sale1.sale.id,
          items: [
            SaleReturnLineInput(
              saleItemId: sale1.sale.items.single.id,
              qtyScaled: ScaledQty.scale,
            ),
          ],
          refundMethod: 'cash',
          reason: 'Customer changed mind',
        ),
      ),
      throwsA(isA<PermissionDeniedException>()),
    );

    // Cashier gets Supervisor approval and returns 1 pc (restock) in Cash
    final sup = await authRepo.verifySupervisorOverride(
      currentSession: fx.cashier,
      supervisorUsername: 'owner',
      secretPinOrPassword: '1234',
      requiredPermission: HishabPermission.posSaleReturnVoid,
      reason: 'Customer bought extra strip',
    );
    final ret = await posRepo.processSaleReturn(
      session: fx.cashier,
      input: SaleReturnInput(
        idempotencyKey: 'ret-auth-1',
        saleId: sale1.sale.id,
        items: [
          SaleReturnLineInput(
            saleItemId: sale1.sale.items.single.id,
            qtyScaled: ScaledQty.scale,
            restockCondition: ReturnRestockCondition.restock,
          ),
        ],
        refundMethod: 'cash',
        reason: 'Customer bought extra strip',
        supervisorOverrideUserId: sup.id,
      ),
    );
    expect(ret.totalRefundPaisa, 2500);
    expect(ret.returnType, SaleReturnType.partialReturn);

    // Stock: 50 - 4 + 1 = 47
    final afterRetProd = await catalogRepo.getProductById(
      session: fx.owner,
      productId: fx.napa.id,
    );
    expect(
      afterRetProd!.totalOnHandForStore(fx.owner.activeStore.id),
      ScaledQty.fromDouble(47).scaled,
    );

    // Over-return (>3 left) blocked cleanly
    await expectLater(
      () => posRepo.processSaleReturn(
        session: fx.owner,
        input: SaleReturnInput(
          idempotencyKey: 'ret-over',
          saleId: sale1.sale.id,
          items: [
            SaleReturnLineInput(
              saleItemId: sale1.sale.items.single.id,
              qtyScaled: ScaledQty.fromDouble(4).scaled,
            ),
          ],
          refundMethod: 'cash',
          reason: 'Over return attempt',
        ),
      ),
      throwsA(isA<SaleStateException>()),
    );

    // Sale #2 (Due): Voided cleanly -> restores stock & reverses Customer Baki
    final sale2 = await posRepo.commitSale(
      session: fx.cashier,
      input: SaleCheckoutInput(
        idempotencyKey: 'sale-for-void',
        customerId: customer.id,
        allowPartialDue: true,
        lines: [
          CartLineDraft(
            lineKey: 'napa_2',
            productId: fx.napa.id,
            variantId: fx.napa.primaryVariant.id,
            unitId: fx.napa.baseUnit?.id,
            unitSymbol: 'pcs',
            productName: fx.napa.name,
            qtyScaled: ScaledQty.fromDouble(2).scaled,
            unitPricePaisa: 2500,
            originalUnitPricePaisa: 2500,
          ),
        ],
        payments: const [], // Full 50.00 Due
      ),
    );
    final voidRec = await posRepo.voidSale(
      session: fx.owner,
      input: SaleVoidInput(
        idempotencyKey: 'void-sale-2',
        saleId: sale2.sale.id,
        reason: 'Wrong customer billed',
      ),
    );
    expect(voidRec.returnType, SaleReturnType.voidSale);

    // Original sale still exists & status is voided (never hard-deleted!)
    final voidedSale = await posRepo.getSaleById(
      session: fx.owner,
      saleId: sale2.sale.id,
    );
    expect(voidedSale!.status, SaleStatus.voided);
    final custAfterVoid = (await posRepo.listCustomers(session: fx.owner))
        .singleWhere((c) => c.id == customer.id);
    expect(custAfterVoid.currentBalancePaisa, 0);

    // Close cash shift: opening 1000 + sales 100 - refund 25 = 1075 expected; count 1070 -> -5 variance
    await posRepo.recordCashDrawerMovement(
      session: fx.cashier,
      shiftId: openedShift.id,
      type: CashDrawerMovementType.payOut,
      amountPaisa: 500, // 5.00 BDT tea petty cash -> expected = 1070.00
      reason: 'Staff tea',
    );
    final closedShift = await posRepo.closeCashShift(
      session: fx.cashier,
      shiftId: openedShift.id,
      countedCashPaisa: 106500,
    );
    expect(closedShift.expectedCashPaisa, 107000);
    expect(closedShift.variancePaisa, -500);

    // Invoice PDF Generation (A4, 80mm, 58mm) + ESC/POS Thermal Bytes
    final reloadedSale1 = await posRepo.getSaleById(
      session: fx.owner,
      saleId: sale1.sale.id,
    );
    final pdfSvc = ReceiptPdfService();
    for (final fmt in ReceiptFormat.values) {
      final pdfBytes = await pdfSvc.buildSalePdf(
        business: fx.owner.business,
        store: fx.owner.activeStore,
        sale: reloadedSale1!,
        format: fmt,
      );
      expect(pdfBytes.length, greaterThan(500));
      expect(utf8.decode(pdfBytes.sublist(0, 5)), '%PDF-');
    }

    final escBytes = EscPosReceiptBuilder.buildSaleReceipt(
      business: fx.owner.business,
      store: fx.owner.activeStore,
      sale: reloadedSale1!,
      paperWidth: EscPosPaperWidth.mm80,
      kickCashDrawer: true,
    );
    expect(escBytes.sublist(0, 2), <int>[0x1B, 0x40]); // ESC @ init
    final escText = latin1.decode(escBytes);
    expect(escText, contains(reloadedSale1.invoiceNumber));
    expect(escText, contains('SONAR BANGLA SUPER SHOP'));
  });

  test(
    'Hold and resume cart keeps inventory untouched until checkout',
    () async {
      final fx = await seedRetailFixture();
      final held = await posRepo.holdCart(
        session: fx.cashier,
        label: 'Counter Wait #1',
        payload: HeldCartPayload(
          lines: [
            CartLineDraft(
              lineKey: 'milk_hold',
              productId: fx.milk.id,
              variantId: fx.milk.primaryVariant.id,
              unitSymbol: 'pcs',
              productName: fx.milk.name,
              qtyScaled: ScaledQty.scale,
              unitPricePaisa: 9500,
              originalUnitPricePaisa: 9500,
            ),
          ],
        ),
      );
      expect((await posRepo.listHeldCarts(session: fx.cashier)).length, 1);

      // Inventory still 1
      final milkBefore = await catalogRepo.getProductById(
        session: fx.owner,
        productId: fx.milk.id,
      );
      expect(
        milkBefore!.totalOnHandForStore(fx.owner.activeStore.id),
        ScaledQty.scale,
      );

      // Checkout with heldCartIdToDelete removes held cart automatically
      await posRepo.commitSale(
        session: fx.cashier,
        input: SaleCheckoutInput(
          idempotencyKey: 'resume-checkout',
          lines: held.payload.lines,
          heldCartIdToDelete: held.id,
          payments: const [
            SalePaymentInput(method: PosPaymentMethod.cash, amountPaisa: 9500),
          ],
        ),
      );
      expect(await posRepo.listHeldCarts(session: fx.cashier), isEmpty);
    },
  );
}
