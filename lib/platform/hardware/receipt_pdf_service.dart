import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/domain/catalog_inventory_models.dart';
import '../../core/domain/pos_models.dart';
import '../../core/domain/tenancy_models.dart';
import '../../core/domain/value_objects.dart';

/// Generates offline A4 tax invoices, 80mm/58mm thermal PDF receipts, return
/// credit notes, and customer due collection receipts with embedded Inter +
/// NotoSansBengali typography, plus system print and PDF export triggers.
class ReceiptPdfService {
  ReceiptPdfService();

  pw.ThemeData? _cachedTheme;

  Future<pw.ThemeData> _loadPdfTheme() async {
    if (_cachedTheme != null) {
      return _cachedTheme!;
    }
    try {
      final interReg = await rootBundle.load('assets/fonts/Inter-400.ttf');
      final interBold = await rootBundle.load('assets/fonts/Inter-700.ttf');
      final bnReg = await rootBundle.load(
        'assets/fonts/NotoSansBengali-400.ttf',
      );
      final bnBold = await rootBundle.load(
        'assets/fonts/NotoSansBengali-700.ttf',
      );

      final regFont = pw.Font.ttf(interReg);
      final boldFont = pw.Font.ttf(interBold);
      final fallbackReg = pw.Font.ttf(bnReg);
      final fallbackBold = pw.Font.ttf(bnBold);

      _cachedTheme = pw.ThemeData.withFont(
        base: regFont,
        bold: boldFont,
        fontFallback: <pw.Font>[fallbackReg, fallbackBold],
      );
      return _cachedTheme!;
    } on Object {
      _cachedTheme = pw.ThemeData.withFont(
        base: pw.Font.helvetica(),
        bold: pw.Font.helveticaBold(),
      );
      return _cachedTheme!;
    }
  }

  String _formatMoney(RegionalCurrency curr, int paisa) {
    final prefix = curr == RegionalCurrency.bdt ? 'BDT ' : '${curr.code} ';
    final negative = paisa < 0;
    final val = (paisa.abs() / 100.0).toStringAsFixed(2);
    return '${negative ? '-' : ''}$prefix$val';
  }

  Future<Uint8List> buildSalePdf({
    required BusinessEntity business,
    required StoreEntity store,
    required SaleRecord sale,
    required ReceiptFormat format,
  }) async {
    final theme = await _loadPdfTheme();
    final curr = RegionalCurrency.fromCode(business.currencyCode);
    final doc = pw.Document(
      title: 'Invoice ${sale.invoiceNumber}',
      author: business.name,
    );

    final soldDt = DateTime.fromMillisecondsSinceEpoch(
      sale.soldAtMs,
      isUtc: true,
    ).toLocal();
    final dateText = DateFormat('dd MMM yyyy, hh:mm a').format(soldDt);

    if (format == ReceiptFormat.a4) {
      doc.addPage(
        pw.MultiPage(
          theme: theme,
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (ctx) => <pw.Widget>[
            _buildA4Header(business, store, sale, dateText),
            pw.SizedBox(height: 16),
            _buildA4ItemsTable(sale, curr),
            pw.SizedBox(height: 16),
            _buildA4SummaryAndPayments(sale, curr),
            if (sale.returns.isNotEmpty) ...[
              pw.SizedBox(height: 16),
              _buildReturnsSection(sale, curr),
            ],
            pw.SizedBox(height: 24),
            pw.Divider(color: PdfColors.grey400),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Generated offline by HishabFlow POS',
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: PdfColors.grey700,
                  ),
                ),
                pw.Text(
                  'Sync Status: ${sale.syncState.displayName}',
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: PdfColors.grey700,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    } else {
      final pageWidth = format == ReceiptFormat.mm80
          ? 80 * PdfPageFormat.mm
          : 58 * PdfPageFormat.mm;
      final fontSize = format == ReceiptFormat.mm80 ? 9.0 : 7.8;
      final estimatedHeight =
          (260 +
                  (sale.items.length * 36) +
                  (sale.payments.length * 18) +
                  (sale.returns.length * 24))
              .toDouble();
      final pageFormat = PdfPageFormat(
        pageWidth,
        estimatedHeight.clamp(280.0, 2000.0),
        marginLeft: 6 * PdfPageFormat.mm,
        marginRight: 6 * PdfPageFormat.mm,
        marginTop: 6 * PdfPageFormat.mm,
        marginBottom: 8 * PdfPageFormat.mm,
      );

      doc.addPage(
        pw.Page(
          theme: theme,
          pageFormat: pageFormat,
          build: (ctx) => _buildThermalRollContent(
            business: business,
            store: store,
            sale: sale,
            curr: curr,
            dateText: dateText,
            fontSize: fontSize,
          ),
        ),
      );
    }

    return doc.save();
  }

  pw.Widget _buildA4Header(
    BusinessEntity business,
    StoreEntity store,
    SaleRecord sale,
    String dateText,
  ) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    business.name,
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  if (business.legalName != null &&
                      business.legalName!.isNotEmpty)
                    pw.Text(
                      business.legalName!,
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                  pw.Text(
                    'Branch: ${store.name} (${store.code})',
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                  if ((store.address ?? business.address) != null)
                    pw.Text(
                      (store.address ?? business.address)!,
                      style: const pw.TextStyle(fontSize: 9.5),
                    ),
                  if ((store.phone ?? business.phone) != null)
                    pw.Text(
                      'Phone: ${store.phone ?? business.phone}',
                      style: const pw.TextStyle(fontSize: 9.5),
                    ),
                  if (business.binVatNumber != null &&
                      business.binVatNumber!.isNotEmpty)
                    pw.Text(
                      'BIN / VAT Reg: ${business.binVatNumber}',
                      style: const pw.TextStyle(fontSize: 9.5),
                    ),
                ],
              ),
            ),
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey400),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    sale.status == SaleStatus.voided
                        ? 'VOIDED INVOICE'
                        : 'SALES INVOICE',
                    style: pw.TextStyle(
                      fontSize: 13,
                      fontWeight: pw.FontWeight.bold,
                      color: sale.status == SaleStatus.voided
                          ? PdfColors.red700
                          : PdfColors.blue800,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'No: ${sale.invoiceNumber}',
                    style: pw.TextStyle(
                      fontSize: 10.5,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(dateText, style: const pw.TextStyle(fontSize: 9.5)),
                  pw.Text(
                    'Sync: ${sale.syncState.displayName}',
                    style: const pw.TextStyle(
                      fontSize: 9,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 12),
        pw.Container(
          padding: const pw.EdgeInsets.all(8),
          color: PdfColors.grey100,
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Customer: ${sale.customerNameSnapshot ?? 'Walk-in Customer'}',
                style: const pw.TextStyle(fontSize: 10),
              ),
              pw.Text(
                'Cashier: ${sale.cashierName ?? sale.cashierUserId} · Stock Policy: ${sale.stockModeUsed.displayName}',
                style: const pw.TextStyle(fontSize: 10),
              ),
            ],
          ),
        ),
      ],
    );
  }

  pw.Widget _buildA4ItemsTable(SaleRecord sale, RegionalCurrency curr) {
    return pw.TableHelper.fromTextArray(
      headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold),
      cellStyle: const pw.TextStyle(fontSize: 9),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      cellAlignment: pw.Alignment.centerLeft,
      cellAlignments: {
        2: pw.Alignment.centerRight,
        3: pw.Alignment.centerRight,
        4: pw.Alignment.centerRight,
        5: pw.Alignment.centerRight,
        6: pw.Alignment.centerRight,
      },
      headers: const <String>[
        '#',
        'Product / Item',
        'Qty',
        'Rate',
        'Disc',
        'VAT',
        'Total',
      ],
      data: List<List<String>>.generate(sale.items.length, (idx) {
        final item = sale.items[idx];
        final name = item.variantNameSnapshot == 'Default'
            ? item.productNameSnapshot
            : '${item.productNameSnapshot} (${item.variantNameSnapshot})';
        final qty =
            '${UnitConversionCalculator.formatScaledQty(item.qtyScaled)} ${item.unitSymbolSnapshot}';
        return <String>[
          '${idx + 1}',
          item.skuSnapshot != null ? '$name\nSKU: ${item.skuSnapshot}' : name,
          qty,
          _formatMoney(curr, item.unitPricePaisa),
          _formatMoney(curr, item.discountPaisa),
          _formatMoney(curr, item.taxPaisa),
          _formatMoney(curr, item.lineTotalPaisa),
        ];
      }),
    );
  }

  pw.Widget _buildA4SummaryAndPayments(SaleRecord sale, RegionalCurrency curr) {
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'Payments',
                style: pw.TextStyle(
                  fontSize: 10.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 4),
              for (final p in sale.payments)
                pw.Text(
                  '${p.method.displayName}${p.transactionRef != null ? ' (${p.transactionRef})' : ''}: ${_formatMoney(curr, p.tenderedPaisa)}',
                  style: const pw.TextStyle(fontSize: 9.5),
                ),
              if (sale.notes != null && sale.notes!.isNotEmpty) ...[
                pw.SizedBox(height: 6),
                pw.Text(
                  'Note: ${sale.notes}',
                  style: const pw.TextStyle(fontSize: 9),
                ),
              ],
            ],
          ),
        ),
        pw.SizedBox(width: 24),
        pw.SizedBox(
          width: 220,
          child: pw.Column(
            children: [
              _summaryRow('Subtotal', _formatMoney(curr, sale.subtotalPaisa)),
              if (sale.discountPaisa > 0)
                _summaryRow(
                  'Discount',
                  _formatMoney(curr, -sale.discountPaisa),
                ),
              if (sale.taxPaisa > 0)
                _summaryRow(
                  sale.taxInclusive ? 'VAT (Included)' : 'VAT / Tax',
                  _formatMoney(curr, sale.taxPaisa),
                ),
              if (sale.roundingPaisa != 0)
                _summaryRow('Rounding', _formatMoney(curr, sale.roundingPaisa)),
              pw.Divider(),
              _summaryRow(
                'Grand Total',
                _formatMoney(curr, sale.totalPaisa),
                bold: true,
              ),
              _summaryRow('Total Paid', _formatMoney(curr, sale.paidPaisa)),
              if (sale.changeGivenPaisa > 0)
                _summaryRow(
                  'Change Returned',
                  _formatMoney(curr, sale.changeGivenPaisa),
                ),
              if (sale.duePaisa > 0)
                _summaryRow(
                  'Due (Baki)',
                  _formatMoney(curr, sale.duePaisa),
                  bold: true,
                ),
            ],
          ),
        ),
      ],
    );
  }

  pw.Widget _buildReturnsSection(SaleRecord sale, RegionalCurrency curr) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Returns / Void History',
          style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 4),
        for (final ret in sale.returns)
          pw.Text(
            '${ret.returnNumber} (${ret.returnType.displayName}) · Refund ${_formatMoney(curr, ret.totalRefundPaisa)} via ${ret.refundMethod} · Reason: ${ret.reason}',
            style: const pw.TextStyle(fontSize: 8.5),
          ),
      ],
    );
  }

  pw.Widget _buildThermalRollContent({
    required BusinessEntity business,
    required StoreEntity store,
    required SaleRecord sale,
    required RegionalCurrency curr,
    required String dateText,
    required double fontSize,
  }) {
    final sReg = pw.TextStyle(fontSize: fontSize);
    final sBold = pw.TextStyle(
      fontSize: fontSize,
      fontWeight: pw.FontWeight.bold,
    );

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            business.name,
            style: pw.TextStyle(
              fontSize: fontSize + 2.5,
              fontWeight: pw.FontWeight.bold,
            ),
            textAlign: pw.TextAlign.center,
          ),
        ),
        pw.Center(
          child: pw.Text(
            '${store.name} (${store.code})',
            style: sReg,
            textAlign: pw.TextAlign.center,
          ),
        ),
        if (business.binVatNumber != null && business.binVatNumber!.isNotEmpty)
          pw.Center(
            child: pw.Text('BIN: ${business.binVatNumber}', style: sReg),
          ),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        pw.Text('Invoice: ${sale.invoiceNumber}', style: sBold),
        pw.Text('Date: $dateText', style: sReg),
        pw.Text(
          'Customer: ${sale.customerNameSnapshot ?? 'Walk-in'}',
          style: sReg,
        ),
        pw.Text('Sync: ${sale.syncState.displayName}', style: sReg),
        if (sale.status == SaleStatus.voided)
          pw.Center(child: pw.Text('*** VOIDED INVOICE ***', style: sBold)),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        for (final item in sale.items) ...[
          pw.Text(
            item.variantNameSnapshot == 'Default'
                ? item.productNameSnapshot
                : '${item.productNameSnapshot} (${item.variantNameSnapshot})',
            style: sBold,
          ),
          _summaryRow(
            '${UnitConversionCalculator.formatScaledQty(item.qtyScaled)} ${item.unitSymbolSnapshot} x ${_formatMoney(curr, item.unitPricePaisa)}',
            _formatMoney(curr, item.lineTotalPaisa),
            fontSize: fontSize,
          ),
        ],
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        _summaryRow(
          'Subtotal',
          _formatMoney(curr, sale.subtotalPaisa),
          fontSize: fontSize,
        ),
        if (sale.discountPaisa > 0)
          _summaryRow(
            'Discount',
            _formatMoney(curr, -sale.discountPaisa),
            fontSize: fontSize,
          ),
        if (sale.taxPaisa > 0)
          _summaryRow(
            'VAT / Tax',
            _formatMoney(curr, sale.taxPaisa),
            fontSize: fontSize,
          ),
        _summaryRow(
          'TOTAL',
          _formatMoney(curr, sale.totalPaisa),
          fontSize: fontSize + 1,
          bold: true,
        ),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        for (final p in sale.payments)
          _summaryRow(
            p.method.displayName,
            _formatMoney(curr, p.tenderedPaisa),
            fontSize: fontSize,
          ),
        _summaryRow(
          'Paid',
          _formatMoney(curr, sale.paidPaisa),
          fontSize: fontSize,
        ),
        if (sale.changeGivenPaisa > 0)
          _summaryRow(
            'Change',
            _formatMoney(curr, sale.changeGivenPaisa),
            fontSize: fontSize,
          ),
        if (sale.duePaisa > 0)
          _summaryRow(
            'Due (Baki)',
            _formatMoney(curr, sale.duePaisa),
            fontSize: fontSize,
            bold: true,
          ),
        pw.SizedBox(height: 8),
        pw.Center(
          child: pw.Text('Thank you! Powered by HishabFlow', style: sReg),
        ),
      ],
    );
  }

  Future<Uint8List> buildDueCollectionPdf({
    required BusinessEntity business,
    required StoreEntity store,
    required CustomerEntity customer,
    required CustomerLedgerEntryEntity entry,
  }) async {
    final theme = await _loadPdfTheme();
    final curr = RegionalCurrency.fromCode(business.currencyCode);
    final doc = pw.Document(title: 'Due Payment Receipt ${entry.id}');
    final dt = DateFormat('dd MMM yyyy, hh:mm a').format(
      DateTime.fromMillisecondsSinceEpoch(
        entry.createdAtMs,
        isUtc: true,
      ).toLocal(),
    );

    doc.addPage(
      pw.Page(
        theme: theme,
        pageFormat: PdfPageFormat.a5,
        margin: const pw.EdgeInsets.all(20),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(
              business.name,
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              '${store.name} (${store.code})',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.SizedBox(height: 8),
            pw.Text(
              'CUSTOMER DUE COLLECTION RECEIPT',
              style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            ),
            pw.Divider(),
            _summaryRow('Date', dt),
            _summaryRow('Customer', customer.name),
            if (customer.phone != null) _summaryRow('Phone', customer.phone!),
            _summaryRow(
              'Payment Method',
              PosPaymentMethod.fromCode(entry.paymentMethod ?? 'cash')
                  .displayName,
            ),
            pw.Divider(),
            _summaryRow(
              'Amount Collected',
              _formatMoney(curr, -entry.amountPaisa),
              bold: true,
            ),
            _summaryRow(
              'Remaining Due (Baki)',
              _formatMoney(curr, entry.balanceAfterPaisa),
              bold: true,
            ),
            if (entry.notes != null && entry.notes!.isNotEmpty) ...[
              pw.SizedBox(height: 8),
              pw.Text(
                'Notes: ${entry.notes}',
                style: const pw.TextStyle(fontSize: 9.5),
              ),
            ],
          ],
        ),
      ),
    );
    return doc.save();
  }

  pw.Widget _summaryRow(
    String label,
    String value, {
    double fontSize = 9.5,
    bool bold = false,
  }) {
    final style = pw.TextStyle(
      fontSize: fontSize,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Expanded(child: pw.Text(label, style: style)),
          pw.Text(value, style: style),
        ],
      ),
    );
  }

  Future<bool> printSalePdf({
    required BusinessEntity business,
    required StoreEntity store,
    required SaleRecord sale,
    required ReceiptFormat format,
  }) {
    return Printing.layoutPdf(
      name: 'Invoice_${sale.invoiceNumber}.pdf',
      onLayout: (_) => buildSalePdf(
        business: business,
        store: store,
        sale: sale,
        format: format,
      ),
    );
  }

  Future<bool> shareSalePdf({
    required BusinessEntity business,
    required StoreEntity store,
    required SaleRecord sale,
    required ReceiptFormat format,
  }) async {
    final bytes = await buildSalePdf(
      business: business,
      store: store,
      sale: sale,
      format: format,
    );
    return Printing.sharePdf(
      bytes: bytes,
      filename: 'Invoice_${sale.invoiceNumber}_${format.code}.pdf',
    );
  }

  Future<File> writePdfFile({
    required String targetPath,
    required Uint8List bytes,
  }) async {
    final file = File(targetPath);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }
}
