import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/rbac_permissions.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/state/app_database_provider.dart';
import '../../data/catalog_spreadsheet_service.dart';

class SpreadsheetImportExportSheetBody extends StatefulWidget {
  const SpreadsheetImportExportSheetBody({
    super.key,
    required this.ref,
    required this.session,
    required this.products,
    required this.selectedStoreId,
  });

  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final List<ProductAggregate> products;
  final String selectedStoreId;

  @override
  State<SpreadsheetImportExportSheetBody> createState() =>
      _SpreadsheetImportExportSheetBodyState();
}

class _SpreadsheetImportExportSheetBodyState
    extends State<SpreadsheetImportExportSheetBody> {
  bool _busy = false;
  String? _statusMessage;
  bool _changedData = false;

  Future<void> _exportFile({required bool isExcel}) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final repo = await widget.ref.read(
        catalogInventoryRepositoryProvider.future,
      );
      final service = CatalogSpreadsheetService(catalogRepo: repo);
      final bytes = isExcel
          ? service.exportCatalogXlsx(
              session: widget.session,
              products: widget.products,
              storeId: widget.selectedStoreId,
            )
          : service.exportCatalogCsv(
              session: widget.session,
              products: widget.products,
              storeId: widget.selectedStoreId,
            );
      final fileName = isExcel
          ? 'hishabflow_catalog.xlsx'
          : 'hishabflow_catalog.csv';

      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Export Catalog',
        fileName: fileName,
        bytes: bytes,
      );
      if (mounted) {
        setState(
          () => _statusMessage = savedUri != null
              ? 'Exported ${widget.products.length} product(s) cleanly.'
              : 'Export cancelled.',
        );
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _statusMessage = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _downloadTemplate({required bool isExcel}) async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final repo = await widget.ref.read(
        catalogInventoryRepositoryProvider.future,
      );
      final service = CatalogSpreadsheetService(catalogRepo: repo);
      final bytes = isExcel
          ? service.generateTemplateXlsx()
          : service.generateTemplateCsv();
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Save Import Template',
        fileName: isExcel
            ? 'hishabflow_template.xlsx'
            : 'hishabflow_template.csv',
        bytes: bytes,
      );
      if (mounted) {
        setState(
          () => _statusMessage = savedUri != null
              ? 'Template saved cleanly.'
              : 'Save cancelled.',
        );
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _statusMessage = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _importSpreadsheet() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: 'Import Excel (.xlsx) or CSV (.csv)',
        type: FileType.custom,
        allowedExtensions: const <String>['xlsx', 'csv'],
      );
      if (file == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }

      final bytes = await file.readAsBytes();

      final repo = await widget.ref.read(
        catalogInventoryRepositoryProvider.future,
      );
      final service = CatalogSpreadsheetService(catalogRepo: repo);
      final isXlsx = file.name.toLowerCase().endsWith('.xlsx');
      final result = isXlsx
          ? await service.importXlsxBytes(
              session: widget.session,
              bytes: bytes,
              defaultStoreId: widget.selectedStoreId,
            )
          : await service.importCsvBytes(
              session: widget.session,
              bytes: bytes,
              defaultStoreId: widget.selectedStoreId,
            );

      _changedData = result.importedCount > 0 || result.updatedCount > 0;
      final errSummary = result.errors.isEmpty
          ? ''
          : '\nFirst error (Row ${result.errors.first.rowNumber}): ${result.errors.first.message}';
      if (mounted) {
        setState(
          () => _statusMessage =
              'Imported: ${result.importedCount}, Updated: ${result.updatedCount}, Skipped: ${result.skippedCount}$errSummary',
        );
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _statusMessage = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canManage = widget.session.hasPermission(
      HishabPermission.catalogManage,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_statusMessage != null) ...[
          HishabCard(
            padding: const EdgeInsets.all(HishabSpacing.sm),
            child: Text(_statusMessage!, style: HishabTypography.bodyCompact),
          ),
          const SizedBox(height: HishabSpacing.sm),
        ],
        Wrap(
          spacing: HishabSpacing.xs,
          runSpacing: HishabSpacing.xs,
          children: [
            HishabSecondaryButton(
              label: 'Export CSV',
              icon: LucideIcons.fileSpreadsheet,
              isLoading: _busy,
              onPressed: () => _exportFile(isExcel: false),
            ),
            HishabSecondaryButton(
              label: 'Export Excel (.xlsx)',
              icon: LucideIcons.table,
              isLoading: _busy,
              onPressed: () => _exportFile(isExcel: true),
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.sm),
        if (canManage) ...[
          const Divider(),
          const SizedBox(height: HishabSpacing.sm),
          Wrap(
            spacing: HishabSpacing.xs,
            runSpacing: HishabSpacing.xs,
            children: [
              HishabPrimaryButton(
                label: 'Import CSV / Excel (.xlsx)',
                icon: LucideIcons.upload,
                isLoading: _busy,
                onPressed: _importSpreadsheet,
              ),
              HishabGhostButton(
                label: 'Template CSV',
                onPressed: () => _downloadTemplate(isExcel: false),
              ),
              HishabGhostButton(
                label: 'Template Excel',
                onPressed: () => _downloadTemplate(isExcel: true),
              ),
            ],
          ),
        ],
        const SizedBox(height: HishabSpacing.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            HishabSecondaryButton(
              label: 'Close',
              onPressed: () => Navigator.of(context).pop(_changedData),
            ),
          ],
        ),
      ],
    );
  }
}
