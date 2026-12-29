import 'dart:io';
import 'dart:typed_data';

import 'package:intl/intl.dart';

import '../domain/catalog_inventory_models.dart';
import '../domain/pos_models.dart';
import '../domain/tenancy_models.dart';
import '../domain/value_objects.dart';

enum EscPosPaperWidth {
  mm58(32, '58mm Thermal (32 cols)'),
  mm80(48, '80mm Thermal (48 cols)');

  const EscPosPaperWidth(this.columns, this.displayName);

  final int columns;
  final String displayName;
}

/// Pure-Dart ESC/POS thermal command generator supporting 58mm and 80mm receipt
/// rolls, cash-drawer kick pulses, Bangladesh BDT/Taka formatting, and plain
/// ASCII preview rendering without native printer driver lock-in.
abstract final class EscPosReceiptBuilder {
  static const List<int> _cmdInit = <int>[0x1B, 0x40]; // ESC @
  static const List<int> _cmdAlignLeft = <int>[0x1B, 0x61, 0x00];
  static const List<int> _cmdAlignCenter = <int>[0x1B, 0x61, 0x01];
  static const List<int> _cmdBoldOn = <int>[0x1B, 0x45, 0x01];
  static const List<int> _cmdBoldOff = <int>[0x1B, 0x45, 0x00];
  static const List<int> _cmdSizeDouble = <int>[0x1D, 0x21, 0x11];
  static const List<int> _cmdSizeNormal = <int>[0x1D, 0x21, 0x00];
  static const List<int> _cmdFeedCut = <int>[
    0x1D,
    0x56,
    0x42,
    0x03,
  ]; // GS V B 3
  static const List<int> _cmdDrawerKick = <int>[
    0x1B,
    0x70,
    0x00,
    0x19,
    0xFA,
  ]; // ESC p 0 25 250

  static Uint8List buildSaleReceipt({
    required BusinessEntity business,
    required StoreEntity store,
    required SaleRecord sale,
    EscPosPaperWidth paperWidth = EscPosPaperWidth.mm80,
    bool kickCashDrawer = false,
  }) {
    final buf = BytesBuilder(copy: false);
    final cols = paperWidth.columns;
    final curr = RegionalCurrency.fromCode(business.currencyCode);
    final currAscii = curr == RegionalCurrency.bdt ? 'Tk ' : '${curr.code} ';
    final dtStr = DateFormat('dd/MM/yyyy hh:mm a').format(
      DateTime.fromMillisecondsSinceEpoch(sale.soldAtMs, isUtc: true).toLocal(),
    );

    void addText(String text) {
      // Normalize Bangla/Unicode Taka glyph to ASCII Tk for hardware thermal codepages
      final safe = text.replaceAll('৳', 'Tk ').replaceAll('·', '-');
      for (final unit in safe.codeUnits) {
        if (unit == 0x0A) {
          buf.addByte(0x0A);
        } else if (unit >= 0x20 && unit <= 0x7E) {
          buf.addByte(unit);
        } else {
          buf.addByte(0x20);
        }
      }
      buf.addByte(0x0A);
    }

    String lrLine(String left, String right) {
      final cleanLeft = left.trim();
      final cleanRight = right.trim();
      if (cleanLeft.length + cleanRight.length + 1 <= cols) {
        final spaces = cols - cleanLeft.length - cleanRight.length;
        return '$cleanLeft${' ' * spaces}$cleanRight';
      }
      final maxLeft = (cols - cleanRight.length - 1).clamp(4, cols);
      final clipped = cleanLeft.length > maxLeft
          ? cleanLeft.substring(0, maxLeft)
          : cleanLeft;
      final spaces = (cols - clipped.length - cleanRight.length).clamp(1, cols);
      return '$clipped${' ' * spaces}$cleanRight';
    }

    final divider = '-' * cols;

    buf.add(_cmdInit);
    buf.add(_cmdAlignCenter);
    buf.add(_cmdBoldOn);
    buf.add(_cmdSizeDouble);
    addText(business.name.toUpperCase());
    buf.add(_cmdSizeNormal);
    buf.add(_cmdBoldOff);
    addText('${store.name} (${store.code})');
    final addr = store.address ?? business.address;
    if (addr != null && addr.trim().isNotEmpty) {
      addText(addr.trim());
    }
    final phone = store.phone ?? business.phone;
    if (phone != null && phone.trim().isNotEmpty) {
      addText('Tel: ${phone.trim()}');
    }
    if (business.binVatNumber != null &&
        business.binVatNumber!.trim().isNotEmpty) {
      addText('BIN/VAT: ${business.binVatNumber!.trim()}');
    }
    addText(divider);

    buf.add(_cmdAlignLeft);
    addText('Inv: ${sale.invoiceNumber}');
    addText('Date: $dtStr');
    if (sale.cashierName != null) {
      addText('Cashier: ${sale.cashierName}');
    }
    addText('Customer: ${sale.customerNameSnapshot ?? 'Walk-in Customer'}');
    addText('Sync: ${sale.syncState.displayName.toUpperCase()}');
    if (sale.status == SaleStatus.voided) {
      buf.add(_cmdBoldOn);
      addText('*** VOIDED INVOICE ***');
      buf.add(_cmdBoldOff);
    }
    addText(divider);

    buf.add(_cmdBoldOn);
    addText(lrLine('Item', 'Total'));
    buf.add(_cmdBoldOff);
    addText(divider);

    for (final item in sale.items) {
      final title = item.variantNameSnapshot == 'Default'
          ? item.productNameSnapshot
          : '${item.productNameSnapshot} (${item.variantNameSnapshot})';
      addText(title);
      final qtyStr = UnitConversionCalculator.formatScaledQty(item.qtyScaled);
      final rateStr = (item.unitPricePaisa / 100.0).toStringAsFixed(2);
      final lineTotalStr =
          '$currAscii${(item.lineTotalPaisa / 100.0).toStringAsFixed(2)}';
      addText(
        lrLine('  $qtyStr ${item.unitSymbolSnapshot} x $rateStr', lineTotalStr),
      );
      if (item.discountPaisa > 0) {
        addText(
          lrLine(
            '  Line Disc:',
            '-$currAscii${(item.discountPaisa / 100.0).toStringAsFixed(2)}',
          ),
        );
      }
    }

    addText(divider);
    addText(
      lrLine(
        'Subtotal',
        '$currAscii${(sale.subtotalPaisa / 100.0).toStringAsFixed(2)}',
      ),
    );
    if (sale.discountPaisa > 0) {
      addText(
        lrLine(
          'Discount',
          '-$currAscii${(sale.discountPaisa / 100.0).toStringAsFixed(2)}',
        ),
      );
    }
    if (sale.taxPaisa > 0) {
      addText(
        lrLine(
          sale.taxInclusive ? 'VAT (Incl.)' : 'VAT / Tax',
          '$currAscii${(sale.taxPaisa / 100.0).toStringAsFixed(2)}',
        ),
      );
    }
    if (sale.roundingPaisa != 0) {
      addText(
        lrLine(
          'Rounding',
          '$currAscii${(sale.roundingPaisa / 100.0).toStringAsFixed(2)}',
        ),
      );
    }
    buf.add(_cmdBoldOn);
    addText(
      lrLine(
        'TOTAL',
        '$currAscii${(sale.totalPaisa / 100.0).toStringAsFixed(2)}',
      ),
    );
    buf.add(_cmdBoldOff);
    addText(divider);

    for (final p in sale.payments) {
      final ref = p.transactionRef != null && p.transactionRef!.isNotEmpty
          ? ' (${p.transactionRef})'
          : '';
      addText(
        lrLine(
          '${p.method.displayName}$ref',
          '$currAscii${(p.tenderedPaisa / 100.0).toStringAsFixed(2)}',
        ),
      );
    }
    addText(
      lrLine(
        'Total Paid',
        '$currAscii${(sale.paidPaisa / 100.0).toStringAsFixed(2)}',
      ),
    );
    if (sale.changeGivenPaisa > 0) {
      addText(
        lrLine(
          'Change',
          '$currAscii${(sale.changeGivenPaisa / 100.0).toStringAsFixed(2)}',
        ),
      );
    }
    if (sale.duePaisa > 0) {
      buf.add(_cmdBoldOn);
      addText(
        lrLine(
          'Due (Baki)',
          '$currAscii${(sale.duePaisa / 100.0).toStringAsFixed(2)}',
        ),
      );
      buf.add(_cmdBoldOff);
    }

    addText(divider);
    buf.add(_cmdAlignCenter);
    addText('Thank you for shopping with us!');
    addText('Powered by HishabFlow POS');
    buf.addByte(0x0A);
    buf.addByte(0x0A);
    if (kickCashDrawer) {
      buf.add(_cmdDrawerKick);
    }
    buf.add(_cmdFeedCut);

    return buf.takeBytes();
  }

  /// Sends raw ESC/POS bytes to a LAN/Wi-Fi TCP/IP thermal printer (commonly
  /// port 9100 on Windows/Android/iOS LAN printers).
  static Future<void> sendToNetworkPrinter({
    required String host,
    int port = 9100,
    required Uint8List bytes,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final socket = await Socket.connect(host.trim(), port, timeout: timeout);
    try {
      socket.add(bytes);
      await socket.flush();
    } finally {
      await socket.close();
    }
  }
}
