import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/database/app_database.dart';
import '../../data/local/repositories/backup_restore_repository.dart';
import '../../data/local/repositories/catalog_inventory_repository.dart';
import '../../data/local/repositories/finance_purchasing_repository.dart';
import '../../data/local/repositories/ledger_audit_outbox_writer.dart';
import '../../data/local/repositories/pos_repository.dart';
import '../../data/local/repositories/reporting_analytics_repository.dart';
import '../../data/local/repositories/tenancy_auth_repository.dart';
import '../../platform/hardware/receipt_pdf_service.dart';
import '../security/google_auth_port.dart';
import '../security/secure_vault_port.dart';

final secureVaultPortProvider = Provider<SecureVaultPort>(
  (ref) => FlutterSecureVaultAdapter(),
);

final googleAuthPortProvider = Provider<GoogleAuthPort>(
  (ref) => PlatformGoogleAuthAdapter(vault: ref.watch(secureVaultPortProvider)),
);

final localSecurityVaultServiceProvider = Provider<LocalSecurityVaultService>(
  (ref) => LocalSecurityVaultService(ref.watch(secureVaultPortProvider)),
);

final appDatabaseProvider = FutureProvider<AppDatabase>((ref) async {
  final vault = ref.watch(localSecurityVaultServiceProvider);
  final dbKeyHex = await vault.getOrCreateDatabaseKeyHex();
  final db = await AppDatabase.openEncrypted(encryptionKeyHex: dbKeyHex);
  ref.onDispose(db.close);
  return db;
});

final ledgerAuditOutboxWriterProvider = Provider<LedgerAuditOutboxWriter>((
  ref,
) {
  throw UnimplementedError('Await appDatabaseProvider before building writer');
});

final tenancyAuthRepositoryProvider = FutureProvider<TenancyAuthRepository>((
  ref,
) async {
  final db = await ref.watch(appDatabaseProvider.future);
  final vault = ref.watch(localSecurityVaultServiceProvider);
  final writer = LedgerAuditOutboxWriter(db: db);
  return TenancyAuthRepository(
    db: db,
    vaultService: vault,
    ledgerWriter: writer,
  );
});

final catalogInventoryRepositoryProvider =
    FutureProvider<CatalogInventoryRepository>((ref) async {
      final db = await ref.watch(appDatabaseProvider.future);
      return CatalogInventoryRepository(
        db: db,
        ledgerWriter: LedgerAuditOutboxWriter(db: db),
      );
    });

final posRepositoryProvider = FutureProvider<PosRepository>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  return PosRepository(
    db: db,
    ledgerWriter: LedgerAuditOutboxWriter(db: db),
  );
});

final receiptPdfServiceProvider = Provider<ReceiptPdfService>(
  (ref) => ReceiptPdfService(),
);

final financePurchasingRepositoryProvider =
    FutureProvider<FinancePurchasingRepository>((ref) async {
      final db = await ref.watch(appDatabaseProvider.future);
      return FinancePurchasingRepository(
        db: db,
        ledgerWriter: LedgerAuditOutboxWriter(db: db),
      );
    });

final reportingAnalyticsRepositoryProvider =
    FutureProvider<ReportingAnalyticsRepository>((ref) async {
      final db = await ref.watch(appDatabaseProvider.future);
      final catalogRepo = await ref.watch(
        catalogInventoryRepositoryProvider.future,
      );
      final financeRepo = await ref.watch(
        financePurchasingRepositoryProvider.future,
      );
      return ReportingAnalyticsRepository(
        db: db,
        catalogRepo: catalogRepo,
        financeRepo: financeRepo,
      );
    });

/// Resolves an already-populated [FutureProvider] synchronously via [AsyncValue.requireValue]
/// to avoid Riverpod 3 `ProviderElementProxy` flush stalls when an offstage `IndexedStack`
/// branch pauses `.future` subscriptions under `TickerMode(enabled: false)`.
Future<T> resolveWidgetProviderFuture<T>(
  WidgetRef ref,
  FutureProvider<T> provider,
) {
  final current = ref.read(provider);
  if (current.hasValue) {
    return Future<T>.value(current.requireValue);
  }
  return ref.read(provider.future);
}

/// Variant of [resolveWidgetProviderFuture] for [Notifier] / [Ref] callers.
Future<T> resolveRefProviderFuture<T>(Ref ref, FutureProvider<T> provider) {
  final current = ref.read(provider);
  if (current.hasValue) {
    return Future<T>.value(current.requireValue);
  }
  return ref.read(provider.future);
}

final backupRestoreRepositoryProvider = FutureProvider<BackupRestoreRepository>(
  (ref) async {
    final db = await ref.watch(appDatabaseProvider.future);
    final vault = ref.watch(localSecurityVaultServiceProvider);
    return BackupRestoreRepository(
      db: db,
      vaultService: vault,
      ledgerWriter: LedgerAuditOutboxWriter(db: db),
    );
  },
);
