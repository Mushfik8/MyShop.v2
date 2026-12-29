import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../../core/hardware/esc_pos_receipt_builder.dart';
import '../../../../core/state/app_database_provider.dart';

Future<void> showReceiptPreviewDialog({
  required BuildContext context,
  required WidgetRef ref,
  required BusinessEntity business,
  required StoreEntity store,
  required SaleRecord sale,
  ReceiptFormat initialFormat = ReceiptFormat.mm80,
}) {
  return showHishabAdaptiveSheetOrDialog<void>(
    context: context,
    title: 'Invoice ${sale.invoiceNumber}',
    subtitle: '${business.name} · ${store.name}',
    desktopMaxWidth: 640,
    bodyBuilder: (modalCtx) => _ReceiptPreviewBody(
      modalCtx: modalCtx,
      ref: ref,
      business: business,
      store: store,
      sale: sale,
      initialFormat: initialFormat,
    ),
  );
}

class _ReceiptPreviewBody extends StatefulWidget {
  const _ReceiptPreviewBody({
    required this.modalCtx,
    required this.ref,
    required this.business,
    required this.store,
    required this.sale,
    required this.initialFormat,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final BusinessEntity business;
  final StoreEntity store;
  final SaleRecord sale;
  final ReceiptFormat initialFormat;

  @override
  State<_ReceiptPreviewBody> createState() => _ReceiptPreviewBodyState();
}

class _ReceiptPreviewBodyState extends State<_ReceiptPreviewBody> {
  late ReceiptFormat _format = widget.initialFormat;
  bool _busy = false;
  bool _showEscPosRaw = false;
  bool _kickCashDrawer = false;
  final _printerIpCtrl = TextEditingController(text: '192.168.1.100');
  final _printerPortCtrl = TextEditingController(text: '9100');

  @override
  void dispose() {
    _printerIpCtrl.dispose();
    _printerPortCtrl.dispose();
    super.dispose();
  }

  Future<void> _printSystem() async {
    setState(() => _busy = true);
    try {
      final pdfSvc = widget.ref.read(receiptPdfServiceProvider);
      await pdfSvc.printSalePdf(
        business: widget.business,
        store: widget.store,
        sale: widget.sale,
        format: _format,
      );
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(context, message: 'Print error: $e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveOrSharePdf() async {
    setState(() => _busy = true);
    try {
      final pdfSvc = widget.ref.read(receiptPdfServiceProvider);
      final bytes = await pdfSvc.buildSalePdf(
        business: widget.business,
        store: widget.store,
        sale: widget.sale,
        format: _format,
      );
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Export Invoice PDF',
        fileName: 'Invoice_${widget.sale.invoiceNumber}_${_format.code}.pdf',
        bytes: bytes,
      );
      if (savedUri != null) {
        if (mounted) {
          showHishabSnackBar(
            context,
            message: 'PDF exported (${bytes.length} bytes).',
          );
        }
      } else {
        await pdfSvc.shareSalePdf(
          business: widget.business,
          store: widget.store,
          sale: widget.sale,
          format: _format,
        );
      }
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(
          context,
          message: 'PDF export error: $e',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendLanThermal() async {
    setState(() => _busy = true);
    try {
      final paper = _format == ReceiptFormat.mm58
          ? EscPosPaperWidth.mm58
          : EscPosPaperWidth.mm80;
      final escBytes = EscPosReceiptBuilder.buildSaleReceipt(
        business: widget.business,
        store: widget.store,
        sale: widget.sale,
        paperWidth: paper,
        kickCashDrawer: _kickCashDrawer,
      );
      final port = int.tryParse(_printerPortCtrl.text.trim()) ?? 9100;
      await EscPosReceiptBuilder.sendToNetworkPrinter(
        host: _printerIpCtrl.text.trim(),
        port: port,
        bytes: escBytes,
      );
      if (mounted) {
        showHishabSnackBar(
          context,
          message:
              'Sent ${escBytes.length} ESC/POS bytes to ${_printerIpCtrl.text.trim()}:$port',
        );
      }
    } on Object catch (e) {
      if (mounted) {
        showHishabSnackBar(
          context,
          message: 'Thermal print failed: $e',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final curr = RegionalCurrency.fromCode(widget.business.currencyCode);
    final sale = widget.sale;
    final soldDt = DateFormat('dd MMM yyyy, hh:mm a').format(
      DateTime.fromMillisecondsSinceEpoch(sale.soldAtMs, isUtc: true).toLocal(),
    );

    final (syncTone, syncIcon) = switch (sale.syncState) {
      SaleSyncState.confirmedCloud => (
        HishabStatusTone.success,
        LucideIcons.cloudCheck,
      ),
      SaleSyncState.pendingSync => (
        HishabStatusTone.warning,
        LucideIcons.cloudUpload,
      ),
      SaleSyncState.conflict || SaleSyncState.rejected => (
        HishabStatusTone.error,
        LucideIcons.triangleAlert,
      ),
      SaleSyncState.localOnly => (
        HishabStatusTone.neutral,
        LucideIcons.hardDrive,
      ),
    };

    final escAsciiPreview = utf8.decode(
      EscPosReceiptBuilder.buildSaleReceipt(
        business: widget.business,
        store: widget.store,
        sale: sale,
        paperWidth: _format == ReceiptFormat.mm58
            ? EscPosPaperWidth.mm58
            : EscPosPaperWidth.mm80,
      ).where((b) => b == 0x0A || (b >= 0x20 && b <= 0x7E)).toList(),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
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
              children: [
                HishabStatusBadge(
                  label: sale.syncState.displayName,
                  tone: syncTone,
                  icon: syncIcon,
                ),
                HishabStatusBadge(
                  label: sale.status.displayName,
                  tone: sale.status == SaleStatus.completed
                      ? HishabStatusTone.success
                      : HishabStatusTone.error,
                ),
                HishabStatusBadge(label: sale.stockModeUsed.displayName),
              ],
            ),
            SegmentedButton<ReceiptFormat>(
              showSelectedIcon: false,
              segments: ReceiptFormat.values
                  .map(
                    (f) => ButtonSegment<ReceiptFormat>(
                      value: f,
                      label: Text(f.displayName),
                    ),
                  )
                  .toList(),
              selected: <ReceiptFormat>{_format},
              onSelectionChanged: (sel) => setState(() => _format = sel.first),
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        if (_showEscPosRaw) ...[
          Container(
            padding: const EdgeInsets.all(HishabSpacing.md),
            decoration: BoxDecoration(
              color: colors.canvas,
              borderRadius: BorderRadius.circular(HishabRadius.sm),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: SelectableText(
              escAsciiPreview,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
          const SizedBox(height: HishabSpacing.sm),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: HishabTextField(
                  label: 'LAN Thermal Printer IP',
                  controller: _printerIpCtrl,
                ),
              ),
              const SizedBox(width: HishabSpacing.xs),
              Expanded(
                child: HishabTextField(
                  label: 'Port',
                  controller: _printerPortCtrl,
                  tabularNumbers: true,
                ),
              ),
            ],
          ),
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Send Cash Drawer Kick Pulse (ESC p)'),
            value: _kickCashDrawer,
            onChanged: (v) => setState(() => _kickCashDrawer = v ?? false),
          ),
        ] else
          Container(
            padding: const EdgeInsets.all(HishabSpacing.md),
            decoration: BoxDecoration(
              color: colors.surfaceSubtle,
              borderRadius: BorderRadius.circular(HishabRadius.sm),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.business.name,
                  style: HishabTypography.sectionHeader,
                  textAlign: TextAlign.center,
                ),
                Text(
                  '${widget.store.name} (${widget.store.code}) · $soldDt',
                  style: HishabTypography.captionMeta,
                  textAlign: TextAlign.center,
                ),
                Text(
                  'Customer: ${sale.customerNameSnapshot ?? 'Walk-in Customer'}',
                  style: HishabTypography.captionMeta,
                  textAlign: TextAlign.center,
                ),
                const Divider(),
                for (final item in sale.items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${item.productNameSnapshot} (${UnitConversionCalculator.formatScaledQty(item.qtyScaled)} ${item.unitSymbolSnapshot} × ${curr.symbol}${(item.unitPricePaisa / 100.0).toStringAsFixed(2)})',
                            style: HishabTypography.bodyCompact,
                          ),
                        ),
                        Text(
                          '${curr.symbol}${(item.lineTotalPaisa / 100.0).toStringAsFixed(2)}',
                          style: HishabTypography.numericCell,
                        ),
                      ],
                    ),
                  ),
                const Divider(),
                _receiptSummaryRow(
                  'Subtotal',
                  '${curr.symbol}${(sale.subtotalPaisa / 100.0).toStringAsFixed(2)}',
                ),
                if (sale.discountPaisa > 0)
                  _receiptSummaryRow(
                    'Discount',
                    '-${curr.symbol}${(sale.discountPaisa / 100.0).toStringAsFixed(2)}',
                  ),
                if (sale.taxPaisa > 0)
                  _receiptSummaryRow(
                    sale.taxInclusive ? 'VAT (Incl.)' : 'VAT / Tax',
                    '${curr.symbol}${(sale.taxPaisa / 100.0).toStringAsFixed(2)}',
                  ),
                _receiptSummaryRow(
                  'Total',
                  '${curr.symbol}${(sale.totalPaisa / 100.0).toStringAsFixed(2)}',
                  bold: true,
                ),
                const SizedBox(height: HishabSpacing.xxs),
                for (final p in sale.payments)
                  _receiptSummaryRow(
                    'Paid (${p.method.displayName}${p.transactionRef != null ? ' #${p.transactionRef}' : ''})',
                    '${curr.symbol}${(p.tenderedPaisa / 100.0).toStringAsFixed(2)}',
                  ),
                if (sale.changeGivenPaisa > 0)
                  _receiptSummaryRow(
                    'Change Returned',
                    '${curr.symbol}${(sale.changeGivenPaisa / 100.0).toStringAsFixed(2)}',
                  ),
                if (sale.duePaisa > 0)
                  _receiptSummaryRow(
                    'Customer Due (Baki)',
                    '${curr.symbol}${(sale.duePaisa / 100.0).toStringAsFixed(2)}',
                    bold: true,
                  ),
              ],
            ),
          ),
        const SizedBox(height: HishabSpacing.md),
        Wrap(
          spacing: HishabSpacing.xs,
          runSpacing: HishabSpacing.xs,
          alignment: WrapAlignment.spaceBetween,
          children: [
            HishabGhostButton(
              label: _showEscPosRaw ? 'Receipt View' : 'ESC/POS Thermal',
              icon: LucideIcons.terminal,
              compact: true,
              onPressed: () => setState(() => _showEscPosRaw = !_showEscPosRaw),
            ),
            Wrap(
              spacing: HishabSpacing.xs,
              runSpacing: HishabSpacing.xs,
              children: [
                if (_showEscPosRaw)
                  HishabSecondaryButton(
                    label: 'Send to LAN Printer',
                    icon: LucideIcons.printer,
                    isLoading: _busy,
                    onPressed: _sendLanThermal,
                  )
                else ...[
                  HishabSecondaryButton(
                    label: 'Export PDF',
                    icon: LucideIcons.fileDown,
                    isLoading: _busy,
                    onPressed: _saveOrSharePdf,
                  ),
                  HishabSecondaryButton(
                    label: 'Print',
                    icon: LucideIcons.printer,
                    isLoading: _busy,
                    onPressed: _printSystem,
                  ),
                ],
                HishabPrimaryButton(
                  label: 'Done',
                  icon: LucideIcons.check,
                  onPressed: () => Navigator.of(widget.modalCtx).pop(),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _receiptSummaryRow(String label, String val, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: bold
                ? HishabTypography.bodyStrong
                : HishabTypography.bodyCompact,
          ),
          Text(
            val,
            style: bold
                ? HishabTypography.numericCell.copyWith(fontSize: 15)
                : HishabTypography.numericCell,
          ),
        ],
      ),
    );
  }
}
