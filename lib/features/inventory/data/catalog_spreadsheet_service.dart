import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart' as csv_pkg;
import 'package:excel/excel.dart' as xls;

import '../../../core/domain/catalog_inventory_models.dart';
import '../../../core/domain/rbac_permissions.dart';
import '../../../core/domain/tenancy_models.dart';
import '../../../core/domain/value_objects.dart';
import '../../../data/local/repositories/catalog_inventory_repository.dart';

class SpreadsheetImportRowError {
  const SpreadsheetImportRowError({
    required this.rowNumber,
    this.sku,
    required this.message,
  });

  final int rowNumber;
  final String? sku;
  final String message;
}

class SpreadsheetImportResult {
  const SpreadsheetImportResult({
    required this.importedCount,
    required this.updatedCount,
    required this.skippedCount,
    required this.errors,
  });

  final int importedCount;
  final int updatedCount;
  final int skippedCount;
  final List<SpreadsheetImportRowError> errors;

  bool get hasErrors => errors.isNotEmpty;
}

class ParsedSpreadsheetProductRow {
  const ParsedSpreadsheetProductRow({
    required this.rowNumber,
    required this.sku,
    required this.productName,
    this.brandName,
    this.categoryName,
    required this.variantName,
    required this.barcodes,
    this.unitSymbol,
    required this.purchasePricePaisa,
    required this.sellingPricePaisa,
    this.quantityScaled,
    required this.minStockScaled,
    this.supplierName,
    required this.storeCodes,
    required this.verticalType,
    required this.trackBatchExpiry,
    this.batchNumber,
    this.expiryDateMs,
    required this.isActive,
  });

  final int rowNumber;
  final String sku;
  final String productName;
  final String? brandName;
  final String? categoryName;
  final String variantName;
  final List<String> barcodes;
  final String? unitSymbol;
  final int purchasePricePaisa;
  final int sellingPricePaisa;
  final int? quantityScaled;
  final int minStockScaled;
  final String? supplierName;
  final List<String> storeCodes;
  final ProductVerticalType verticalType;
  final bool trackBatchExpiry;
  final String? batchNumber;
  final int? expiryDateMs;
  final bool isActive;
}

class CatalogSpreadsheetService {
  const CatalogSpreadsheetService({required this.catalogRepo});

  final CatalogInventoryRepository catalogRepo;

  static const List<String> _fullHeaders = <String>[
    'sku',
    'product_name',
    'brand',
    'category',
    'variant_name',
    'barcodes',
    'unit',
    'purchase_price',
    'selling_price',
    'quantity',
    'min_stock',
    'supplier',
    'stores',
    'vertical_type',
    'track_batch_expiry',
    'batch_number',
    'expiry_date',
    'is_active',
  ];

  static const List<String> _headersWithoutCost = <String>[
    'sku',
    'product_name',
    'brand',
    'category',
    'variant_name',
    'barcodes',
    'unit',
    'selling_price',
    'quantity',
    'min_stock',
    'supplier',
    'stores',
    'vertical_type',
    'track_batch_expiry',
    'batch_number',
    'expiry_date',
    'is_active',
  ];

  Uint8List generateTemplateCsv() {
    final rows = <List<dynamic>>[
      _fullHeaders,
      <dynamic>[
        'NAPA-500',
        'Napa Extra 500mg',
        'Beximco Pharma',
        'Analgesic',
        'Box of 10 Strips',
        '8901234567893|NAPA500QR',
        'strip',
        '18.50',
        '25.00',
        '100',
        '20',
        'Beximco Depot',
        'MAIN-01',
        'pharmacy',
        'true',
        'BCH-2026-01',
        '2028-06-30',
        'true',
      ],
    ];
    return Uint8List.fromList(utf8.encode(csv_pkg.csv.encode(rows)));
  }

  Uint8List generateTemplateXlsx() {
    final book = xls.Excel.createExcel();
    final defaultName = book.getDefaultSheet();
    if (defaultName != null && defaultName != 'Products') {
      book.rename(defaultName, 'Products');
    }
    final sheet = book['Products'];
    _writeXlsxRow(sheet, 0, _fullHeaders);
    _writeXlsxRow(sheet, 1, <dynamic>[
      'NAPA-500',
      'Napa Extra 500mg',
      'Beximco Pharma',
      'Analgesic',
      'Box of 10 Strips',
      '8901234567893|NAPA500QR',
      'strip',
      18.50,
      25.00,
      100,
      20,
      'Beximco Depot',
      'MAIN-01',
      'pharmacy',
      'true',
      'BCH-2026-01',
      '2028-06-30',
      'true',
    ]);
    return Uint8List.fromList(book.encode()!);
  }

  Uint8List exportCatalogCsv({
    required AuthenticatedStaffSession session,
    required List<ProductAggregate> products,
    String? storeId,
  }) {
    session.requirePermission(HishabPermission.catalogViewSell);
    final includeCost = session.hasPermission(HishabPermission.catalogViewCost);
    final rows = _buildExportMatrix(
      products: products,
      storeId: storeId ?? session.activeStore.id,
      includeCost: includeCost,
    );
    final encoded = csv_pkg.csv.encode(rows);
    return Uint8List.fromList(utf8.encode(encoded));
  }

  Uint8List exportCatalogXlsx({
    required AuthenticatedStaffSession session,
    required List<ProductAggregate> products,
    String? storeId,
  }) {
    session.requirePermission(HishabPermission.catalogViewSell);
    final includeCost = session.hasPermission(HishabPermission.catalogViewCost);
    final rows = _buildExportMatrix(
      products: products,
      storeId: storeId ?? session.activeStore.id,
      includeCost: includeCost,
    );

    final book = xls.Excel.createExcel();
    final defaultName = book.getDefaultSheet();
    if (defaultName != null && defaultName != 'Products') {
      book.rename(defaultName, 'Products');
    }
    final sheet = book['Products'];
    for (var r = 0; r < rows.length; r++) {
      _writeXlsxRow(sheet, r, rows[r]);
    }
    return Uint8List.fromList(book.encode()!);
  }

  List<List<dynamic>> _buildExportMatrix({
    required List<ProductAggregate> products,
    required String storeId,
    required bool includeCost,
  }) {
    final headers = includeCost ? _fullHeaders : _headersWithoutCost;
    final matrix = <List<dynamic>>[headers];

    for (final p in products) {
      final assignedCodes = p.storeStocks
          .where((s) => s.isAssigned)
          .map((s) => s.storeCode)
          .join('|');
      final storeSummary = p.storeStocks
          .where((s) => s.storeId == storeId)
          .firstOrNull;
      final firstBatch = storeSummary?.batches
          .where((b) => b.onHandQtyScaled > 0)
          .firstOrNull;

      for (final v in p.variants) {
        final barcodes = p.barcodes
            .where((b) => b.variantId == v.id)
            .map((b) => b.barcodeValue)
            .join('|');
        final qtyStr = UnitConversionCalculator.formatScaledQty(
          p.totalOnHandForStore(storeId),
        );
        final minStr = UnitConversionCalculator.formatScaledQty(
          p.effectiveMinStockForStore(storeId),
        );
        final sellingStr = MoneyPaisa(v.sellingPricePaisa).asBdt
            .toStringAsFixed(2);
        final expiryStr = firstBatch?.expiryDateMs != null
            ? DateTime.fromMillisecondsSinceEpoch(
                firstBatch!.expiryDateMs!,
                isUtc: true,
              ).toIso8601String().split('T').first
            : '';

        final row = <dynamic>[
          v.sku,
          p.name,
          p.brand?.name ?? '',
          p.category?.name ?? '',
          v.variantName,
          barcodes,
          p.baseUnit?.symbol ?? 'pcs',
          if (includeCost)
            MoneyPaisa(v.purchasePricePaisa ?? 0).asBdt.toStringAsFixed(2),
          sellingStr,
          qtyStr,
          minStr,
          p.supplier?.name ?? '',
          assignedCodes,
          p.verticalType.code,
          p.trackBatchExpiry ? 'true' : 'false',
          firstBatch?.batchNumber ?? '',
          expiryStr,
          p.isActive ? 'true' : 'false',
        ];
        matrix.add(row);
      }
    }
    return matrix;
  }

  void _writeXlsxRow(xls.Sheet sheet, int rowIndex, List<dynamic> values) {
    for (var col = 0; col < values.length; col++) {
      final val = values[col];
      final cell = sheet.cell(
        xls.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rowIndex),
      );
      if (val is int) {
        cell.value = xls.IntCellValue(val);
      } else if (val is double) {
        cell.value = xls.DoubleCellValue(val);
      } else {
        cell.value = xls.TextCellValue(val.toString());
      }
    }
  }

  ({
    List<ParsedSpreadsheetProductRow> validRows,
    List<SpreadsheetImportRowError> errors,
  })
  parseCsvBytes(Uint8List bytes) {
    var content = utf8.decode(bytes);
    if (content.startsWith('\uFEFF')) {
      content = content.substring(1);
    }
    final decoded = csv_pkg.csv.decode(content);
    final normalizedRows = decoded
        .map((row) => row.map((cell) => cell?.toString() ?? '').toList())
        .toList();
    return _parseStringMatrix(normalizedRows);
  }

  ({
    List<ParsedSpreadsheetProductRow> validRows,
    List<SpreadsheetImportRowError> errors,
  })
  parseXlsxBytes(Uint8List bytes) {
    final book = xls.Excel.decodeBytes(bytes);
    if (book.tables.isEmpty) {
      return (
        validRows: const <ParsedSpreadsheetProductRow>[],
        errors: const <SpreadsheetImportRowError>[
          SpreadsheetImportRowError(
            rowNumber: 1,
            message: 'Workbook has no sheets',
          ),
        ],
      );
    }
    final sheet = book.tables.values.first;
    final matrix = <List<String>>[];
    for (final row in sheet.rows) {
      matrix.add(row.map((cell) => _cellValueToString(cell?.value)).toList());
    }
    return _parseStringMatrix(matrix);
  }

  Future<SpreadsheetImportResult> importCsvBytes({
    required AuthenticatedStaffSession session,
    required Uint8List bytes,
    String? defaultStoreId,
  }) {
    session.requirePermission(HishabPermission.catalogManage);
    final parsed = parseCsvBytes(bytes);
    return _commitParsedRows(
      session: session,
      parsed: parsed,
      defaultStoreId: defaultStoreId,
    );
  }

  Future<SpreadsheetImportResult> importXlsxBytes({
    required AuthenticatedStaffSession session,
    required Uint8List bytes,
    String? defaultStoreId,
  }) {
    session.requirePermission(HishabPermission.catalogManage);
    final parsed = parseXlsxBytes(bytes);
    return _commitParsedRows(
      session: session,
      parsed: parsed,
      defaultStoreId: defaultStoreId,
    );
  }

  Future<SpreadsheetImportResult> _commitParsedRows({
    required AuthenticatedStaffSession session,
    required ({
      List<ParsedSpreadsheetProductRow> validRows,
      List<SpreadsheetImportRowError> errors,
    })
    parsed,
    String? defaultStoreId,
  }) async {
    final errors = List<SpreadsheetImportRowError>.from(parsed.errors);
    if (parsed.validRows.isEmpty) {
      return SpreadsheetImportResult(
        importedCount: 0,
        updatedCount: 0,
        skippedCount: errors.length,
        errors: errors,
      );
    }

    final existingProducts = await catalogRepo.listProducts(session: session);
    final existingBySku = <String, ProductAggregate>{};
    for (final p in existingProducts) {
      existingBySku[p.primarySku] = p;
      for (final v in p.variants) {
        existingBySku[v.sku] = p;
      }
    }

    final targetStoreId = defaultStoreId ?? session.activeStore.id;
    final storeCodeToId = <String, String>{
      for (final s in session.accessibleStores) s.code.toUpperCase(): s.id,
    };

    var imported = 0;
    var updated = 0;
    var skipped = parsed.errors.length;

    for (final row in parsed.validRows) {
      try {
        final existing = existingBySku[row.sku];
        final assignedStoreIds = <String>[];
        for (final code in row.storeCodes) {
          final id = storeCodeToId[code.toUpperCase()];
          if (id != null && !assignedStoreIds.contains(id)) {
            assignedStoreIds.add(id);
          }
        }
        if (assignedStoreIds.isEmpty) {
          assignedStoreIds.add(targetStoreId);
        }

        final barcodeInputs = row.barcodes
            .asMap()
            .entries
            .map(
              (e) => BarcodeAliasInput(value: e.value, isPrimary: e.key == 0),
            )
            .toList();

        if (existing == null) {
          final initialQtyMap =
              row.quantityScaled != null && row.quantityScaled! > 0
              ? <String, int>{assignedStoreIds.first: row.quantityScaled!}
              : const <String, int>{};

          final created = await catalogRepo.upsertProduct(
            session: session,
            input: ProductWriteInput(
              name: row.productName,
              brandName: row.brandName,
              categoryName: row.categoryName,
              supplierName: row.supplierName,
              baseUnitSymbol: row.unitSymbol,
              verticalType: row.verticalType,
              trackInventory: true,
              trackBatchExpiry: row.trackBatchExpiry,
              lowStockThresholdScaled: row.minStockScaled,
              isActive: row.isActive,
              assignedStoreIds: assignedStoreIds,
              variants: <ProductVariantInput>[
                ProductVariantInput(
                  sku: row.sku,
                  variantName: row.variantName,
                  purchasePricePaisa: row.purchasePricePaisa,
                  sellingPricePaisa: row.sellingPricePaisa,
                  isActive: row.isActive,
                  barcodes: barcodeInputs,
                  initialStockByStoreScaled: initialQtyMap,
                  initialBatchNumber: row.batchNumber,
                  initialExpiryDateMs: row.expiryDateMs,
                ),
              ],
            ),
          );
          existingBySku[row.sku] = created;
          imported++;
        } else {
          final saved = await catalogRepo.upsertProduct(
            session: session,
            input: ProductWriteInput(
              existingProductId: existing.id,
              name: row.productName,
              brandName: row.brandName ?? existing.brand?.name,
              categoryName: row.categoryName ?? existing.category?.name,
              supplierName: row.supplierName ?? existing.supplier?.name,
              baseUnitSymbol: row.unitSymbol ?? existing.baseUnit?.symbol,
              verticalType: row.verticalType,
              trackInventory: existing.trackInventory,
              trackBatchExpiry: row.trackBatchExpiry,
              lowStockThresholdScaled: row.minStockScaled,
              imagePath: existing.imagePath,
              isActive: row.isActive,
              assignedStoreIds: assignedStoreIds,
              variants: <ProductVariantInput>[
                ProductVariantInput(
                  id: existing.primaryVariant.id,
                  sku: row.sku,
                  variantName: row.variantName,
                  purchasePricePaisa: row.purchasePricePaisa,
                  sellingPricePaisa: row.sellingPricePaisa,
                  isActive: row.isActive,
                  barcodes: barcodeInputs,
                ),
              ],
            ),
          );
          if (row.quantityScaled != null) {
            final currentQty = saved.totalOnHandForStore(
              assignedStoreIds.first,
            );
            final delta = row.quantityScaled! - currentQty;
            if (delta != 0) {
              await catalogRepo.adjustStock(
                session: session,
                storeId: assignedStoreIds.first,
                variantId: saved.primaryVariant.id,
                inputQtyDeltaScaled: delta,
                reason: delta > 0
                    ? StockAdjustmentReason.bulkImport
                    : StockAdjustmentReason.countCorrection,
                reasonNote:
                    'Updated from spreadsheet import row ${row.rowNumber}',
                batchNumber: row.batchNumber,
                expiryDateMs: row.expiryDateMs,
                unitCostPaisa: row.purchasePricePaisa,
              );
            }
          }
          updated++;
        }
      } on Object catch (error) {
        skipped++;
        errors.add(
          SpreadsheetImportRowError(
            rowNumber: row.rowNumber,
            sku: row.sku,
            message: error.toString(),
          ),
        );
      }
    }

    return SpreadsheetImportResult(
      importedCount: imported,
      updatedCount: updated,
      skippedCount: skipped,
      errors: errors,
    );
  }

  ({
    List<ParsedSpreadsheetProductRow> validRows,
    List<SpreadsheetImportRowError> errors,
  })
  _parseStringMatrix(List<List<String>> matrix) {
    final validRows = <ParsedSpreadsheetProductRow>[];
    final errors = <SpreadsheetImportRowError>[];

    if (matrix.isEmpty) {
      errors.add(
        const SpreadsheetImportRowError(
          rowNumber: 1,
          message: 'Spreadsheet is empty',
        ),
      );
      return (validRows: validRows, errors: errors);
    }

    final headerIdx = <String, int>{};
    final rawHeader = matrix.first;
    for (var i = 0; i < rawHeader.length; i++) {
      final norm = _normalizeHeader(rawHeader[i]);
      if (norm.isNotEmpty) {
        headerIdx[norm] = i;
      }
    }

    if (!headerIdx.containsKey('product_name') &&
        !headerIdx.containsKey('name')) {
      errors.add(
        const SpreadsheetImportRowError(
          rowNumber: 1,
          message: 'Missing required "product_name" column header',
        ),
      );
      return (validRows: validRows, errors: errors);
    }

    String col(List<String> row, List<String> aliases) {
      for (final alias in aliases) {
        final idx = headerIdx[alias];
        if (idx != null && idx < row.length) {
          return row[idx].trim();
        }
      }
      return '';
    }

    for (var r = 1; r < matrix.length; r++) {
      final rawRow = matrix[r];
      if (rawRow.every((cell) => cell.trim().isEmpty)) {
        continue;
      }
      final rowNumber = r + 1;
      final sku = col(rawRow, const ['sku', 'product_code']).toUpperCase();
      final name = col(rawRow, const ['product_name', 'name']);

      if (sku.isEmpty) {
        errors.add(
          SpreadsheetImportRowError(
            rowNumber: rowNumber,
            message: 'SKU is required',
          ),
        );
        continue;
      }
      if (name.isEmpty) {
        errors.add(
          SpreadsheetImportRowError(
            rowNumber: rowNumber,
            sku: sku,
            message: 'Product name is required',
          ),
        );
        continue;
      }

      try {
        final purchaseRaw = col(rawRow, const [
          'purchase_price',
          'cost_price',
          'cost',
        ]);
        final sellingRaw = col(rawRow, const [
          'selling_price',
          'sale_price',
          'price',
        ]);
        if (sellingRaw.isEmpty) {
          throw const FormatException('Selling price is required');
        }
        final purchasePricePaisa = purchaseRaw.isEmpty
            ? 0
            : UnitConversionCalculator.parseMoneyToPaisa(purchaseRaw);
        final sellingPricePaisa = UnitConversionCalculator.parseMoneyToPaisa(
          sellingRaw,
        );

        final qtyRaw = col(rawRow, const ['quantity', 'qty', 'stock']);
        final quantityScaled = qtyRaw.isEmpty
            ? null
            : UnitConversionCalculator.parseQtyToScaled(qtyRaw);
        if (quantityScaled != null && quantityScaled < 0) {
          throw const FormatException('Quantity cannot be negative');
        }

        final minRaw = col(rawRow, const ['min_stock', 'minimum_stock']);
        final minStockScaled = minRaw.isEmpty
            ? 0
            : UnitConversionCalculator.parseQtyToScaled(minRaw);
        if (minStockScaled < 0) {
          throw const FormatException('Minimum stock cannot be negative');
        }

        final barcodesRaw = col(rawRow, const ['barcodes', 'barcode']);
        final barcodes = barcodesRaw.isEmpty
            ? const <String>[]
            : barcodesRaw
                  .split(RegExp(r'[|;,]'))
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();

        final storesRaw = col(rawRow, const ['stores', 'store_codes', 'store']);
        final storeCodes = storesRaw.isEmpty
            ? const <String>[]
            : storesRaw
                  .split(RegExp(r'[|;,]'))
                  .map((e) => e.trim().toUpperCase())
                  .where((e) => e.isNotEmpty)
                  .toList();

        final verticalRaw = col(rawRow, const ['vertical_type', 'vertical']);
        final verticalType = verticalRaw.isEmpty
            ? ProductVerticalType.general
            : ProductVerticalType.fromCode(verticalRaw.toLowerCase());

        final trackBatchRaw = col(rawRow, const [
          'track_batch_expiry',
          'batch_tracked',
        ]).toLowerCase();
        final trackBatchExpiry =
            trackBatchRaw == 'true' ||
            trackBatchRaw == '1' ||
            trackBatchRaw == 'yes' ||
            verticalType.defaultsToBatchExpiry;

        final batchNumber = col(rawRow, const ['batch_number', 'batch']);
        final expiryRaw = col(rawRow, const ['expiry_date', 'expiry']);
        int? expiryDateMs;
        if (expiryRaw.isNotEmpty) {
          final parsedDate = DateTime.tryParse(expiryRaw);
          if (parsedDate == null) {
            throw FormatException(
              'Invalid expiry_date "$expiryRaw" (expected YYYY-MM-DD)',
            );
          }
          expiryDateMs = DateTime.utc(
            parsedDate.year,
            parsedDate.month,
            parsedDate.day,
          ).millisecondsSinceEpoch;
        }

        if (trackBatchExpiry &&
            (quantityScaled ?? 0) > 0 &&
            batchNumber.isEmpty) {
          throw const FormatException(
            'Batch number is required when importing stock for batch/expiry-tracked pharmacy products',
          );
        }

        final activeRaw = col(rawRow, const [
          'is_active',
          'active',
        ]).toLowerCase();
        final isActive =
            activeRaw.isEmpty ||
            activeRaw == 'true' ||
            activeRaw == '1' ||
            activeRaw == 'yes';

        String? optCol(List<String> aliases) {
          final v = col(rawRow, aliases);
          return v.isEmpty ? null : v;
        }

        validRows.add(
          ParsedSpreadsheetProductRow(
            rowNumber: rowNumber,
            sku: sku,
            productName: name,
            brandName: optCol(const ['brand']),
            categoryName: optCol(const ['category']),
            variantName: optCol(const ['variant_name', 'variant']) ?? 'Default',
            barcodes: barcodes,
            unitSymbol: optCol(const ['unit']),
            purchasePricePaisa: purchasePricePaisa,
            sellingPricePaisa: sellingPricePaisa,
            quantityScaled: quantityScaled,
            minStockScaled: minStockScaled,
            supplierName: optCol(const ['supplier']),
            storeCodes: storeCodes,
            verticalType: verticalType,
            trackBatchExpiry: trackBatchExpiry,
            batchNumber: batchNumber.isEmpty ? null : batchNumber,
            expiryDateMs: expiryDateMs,
            isActive: isActive,
          ),
        );
      } on Object catch (error) {
        errors.add(
          SpreadsheetImportRowError(
            rowNumber: rowNumber,
            sku: sku,
            message: error.toString(),
          ),
        );
      }
    }

    return (validRows: validRows, errors: errors);
  }

  String _normalizeHeader(String raw) =>
      raw.trim().toLowerCase().replaceAll(' ', '_').replaceAll('-', '_');

  String _cellValueToString(xls.CellValue? val) {
    if (val == null) return '';
    return switch (val) {
      xls.TextCellValue() => val.value.text ?? val.value.toString(),
      xls.IntCellValue() => val.value.toString(),
      xls.DoubleCellValue() => val.value.toString(),
      xls.BoolCellValue() => val.value.toString(),
      xls.DateCellValue() => DateTime.utc(
        val.year,
        val.month,
        val.day,
      ).toIso8601String().split('T').first,
      xls.DateTimeCellValue() =>
        val.asDateTimeUtc().toIso8601String().split('T').first,
      xls.TimeCellValue() => val.toString(),
      xls.FormulaCellValue() => val.formula,
    };
  }
}
