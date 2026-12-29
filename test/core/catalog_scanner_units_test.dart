import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hishabflow/core/domain/catalog_inventory_models.dart';
import 'package:hishabflow/core/domain/value_objects.dart';
import 'package:hishabflow/core/hardware/barcode_scanner_service.dart';

void main() {
  group('BarcodeClassifier', () {
    test('identifies EAN-13, EAN-8, UPC-A, UPC-E, Code128, QR, and custom', () {
      expect(
        BarcodeClassifier.classify('8901234567890'),
        BarcodeSymbology.ean13,
      );
      expect(
        BarcodeClassifier.isValidEanUpcCheckDigit('8901234567890'),
        isTrue,
      );
      expect(
        BarcodeClassifier.isValidEanUpcCheckDigit('8901234567893'),
        isFalse,
      );

      expect(BarcodeClassifier.classify('96385074'), BarcodeSymbology.ean8);
      expect(BarcodeClassifier.isValidEanUpcCheckDigit('96385074'), isTrue);

      expect(BarcodeClassifier.classify('036000291452'), BarcodeSymbology.upcA);
      expect(BarcodeClassifier.isValidEanUpcCheckDigit('036000291452'), isTrue);

      expect(BarcodeClassifier.classify('0123456'), BarcodeSymbology.upcE);
      expect(
        BarcodeClassifier.classify('NAPA-500-STR'),
        BarcodeSymbology.code128,
      );
      expect(
        BarcodeClassifier.classify('https://rx.bd/lot/12345'),
        BarcodeSymbology.qr,
      );
      expect(
        BarcodeClassifier.classify('{"sku":"MED-01","batch":"B9"}'),
        BarcodeSymbology.qr,
      );
      expect(
        BarcodeClassifier.classify('CUSTOM ALIAS 1'),
        BarcodeSymbology.custom,
      );
    });
  });

  group('HidBarcodeWedgeController', () {
    test('parses rapid HID burst with Enter suffix', () {
      var clock = 1000;
      final controller = HidBarcodeWedgeController(
        config: const HidScannerConfig(suffix: HidScanSuffix.enter),
        clockMs: () => clock,
      );

      for (final ch in '8901234567893'.split('')) {
        clock += 5;
        expect(controller.feedCharacter(ch, timestampMs: clock), isNull);
      }

      // Tab is ignored when suffix mode is enter-only
      expect(controller.feedCharacter('\t', timestampMs: clock + 5), isNull);

      final result = controller.feedCharacter('\r', timestampMs: clock + 10);
      expect(result, isNotNull);
      expect(result!.barcode, '8901234567893');
      expect(result.symbology, BarcodeSymbology.ean13);
      expect(result.source, BarcodeScanSource.hidWedge);
    });

    test('parses Tab suffix, custom suffix, and key events', () {
      var clock = 5000;
      final tabController = HidBarcodeWedgeController(
        config: const HidScannerConfig(suffix: HidScanSuffix.tab),
        clockMs: () => clock,
      );
      for (final ch in '036000291452'.split('')) {
        clock += 4;
        tabController.feedCharacter(ch, timestampMs: clock);
      }
      final tabEvent = tabController.feedKeyEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.tab,
          logicalKey: LogicalKeyboardKey.tab,
          timeStamp: Duration(milliseconds: 5100),
        ),
        timestampMs: clock + 5,
      );
      expect(tabEvent?.barcode, '036000291452');
      expect(tabEvent?.symbology, BarcodeSymbology.upcA);

      final customController = HidBarcodeWedgeController(
        config: const HidScannerConfig(
          suffix: HidScanSuffix.custom,
          customSuffixChar: '~',
          stripPrefix: ']',
        ),
        clockMs: () => clock,
      );
      for (final ch in ']QR-MED-9988'.split('')) {
        clock += 3;
        customController.feedCharacter(ch, timestampMs: clock);
      }
      final customEvent = customController.feedCharacter(
        '~',
        timestampMs: clock + 5,
      );
      expect(customEvent?.barcode, 'QR-MED-9988');
    });

    test('resets slow manual typing buffer after inter-keystroke gap', () {
      const clock = 100;
      final controller = HidBarcodeWedgeController(
        config: const HidScannerConfig(
          suffix: HidScanSuffix.enterOrTab,
          maxInterKeyGapMs: 60,
        ),
        clockMs: () => clock,
      );

      controller.feedCharacter('A', timestampMs: 100);
      controller.feedCharacter('B', timestampMs: 110);
      // Long pause simulates human typing earlier, followed by new fast burst
      controller.feedCharacter('1', timestampMs: 400);
      controller.feedCharacter('2', timestampMs: 405);
      controller.feedCharacter('3', timestampMs: 410);
      controller.feedCharacter('4', timestampMs: 415);

      final event = controller.feedCharacter('\n', timestampMs: 420);
      expect(event?.barcode, '1234');
    });

    test('supports explicit manual barcode entry fallback', () {
      final controller = HidBarcodeWedgeController();
      final event = controller.submitManual('https://verify.pharma/lot/A12');
      expect(event, isNotNull);
      expect(event!.source, BarcodeScanSource.manual);
      expect(event.symbology, BarcodeSymbology.qr);
    });
  });

  group('UnitConversionCalculator', () {
    test('converts scaled integer quantities cleanly without float drift', () {
      // 2.5 cartons where 1 carton = 24 pcs => 60 pcs
      final base = UnitConversionCalculator.convertToBaseScaled(
        inputQtyScaled: ScaledQty.fromDouble(2.5).scaled,
        factorToBaseScaled: ScaledQty.fromDouble(24).scaled,
      );
      expect(base, ScaledQty.fromDouble(60).scaled);
      expect(UnitConversionCalculator.formatScaledQty(base), '60');

      // 250 grams where 1 gram = 0.001 kg => 0.25 kg
      final kg = UnitConversionCalculator.convertToBaseScaled(
        inputQtyScaled: ScaledQty.fromDouble(250).scaled,
        factorToBaseScaled: 10, // 0.001 * 10000
      );
      expect(kg, 2500);
      expect(UnitConversionCalculator.formatScaledQty(kg), '0.25');
    });
  });
}
