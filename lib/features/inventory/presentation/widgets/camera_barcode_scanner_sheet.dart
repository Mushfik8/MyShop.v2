import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/hardware/barcode_scanner_service.dart';

/// Prompts a barcode scan or manual/HID entry and returns the scanned code.
Future<ScannedBarcodeEvent?> showBarcodeScanOrManualModal({
  required BuildContext context,
  String title = 'Scan or Enter Barcode',
  HidScannerConfig hidConfig = const HidScannerConfig(),
}) {
  return showHishabAdaptiveSheetOrDialog<ScannedBarcodeEvent>(
    context: context,
    title: title,
    subtitle: BarcodeScannerCapabilities.supportsCameraScanner
        ? 'Point camera at EAN, UPC, Code128, or QR code, or enter code manually.'
        : 'Use a USB/Bluetooth HID scanner (Enter/Tab suffix) or type the barcode below.',
    bodyBuilder: (_) => _BarcodeScanOrManualBody(hidConfig: hidConfig),
  );
}

class _BarcodeScanOrManualBody extends StatefulWidget {
  const _BarcodeScanOrManualBody({required this.hidConfig});

  final HidScannerConfig hidConfig;

  @override
  State<_BarcodeScanOrManualBody> createState() =>
      _BarcodeScanOrManualBodyState();
}

class _BarcodeScanOrManualBodyState extends State<_BarcodeScanOrManualBody> {
  final _manualCtrl = TextEditingController();
  final _focusNode = FocusNode();
  MobileScannerController? _cameraCtrl;
  bool _useCamera = BarcodeScannerCapabilities.supportsCameraScanner;
  bool _torchOn = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    if (_useCamera) {
      _cameraCtrl = MobileScannerController(
        detectionSpeed: DetectionSpeed.noDuplicates,
        formats: const <BarcodeFormat>[
          BarcodeFormat.ean13,
          BarcodeFormat.ean8,
          BarcodeFormat.upcA,
          BarcodeFormat.upcE,
          BarcodeFormat.code128,
          BarcodeFormat.code39,
          BarcodeFormat.qrCode,
        ],
      );
    }
  }

  @override
  void dispose() {
    _cameraCtrl?.dispose();
    _manualCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _completeWithCode(String raw, BarcodeScanSource source) {
    if (_completed) {
      return;
    }
    final cleaned = raw.trim();
    if (cleaned.isEmpty) {
      return;
    }
    _completed = true;
    Navigator.of(context).pop(
      ScannedBarcodeEvent(
        barcode: cleaned,
        symbology: BarcodeClassifier.classify(cleaned),
        source: source,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_useCamera && _cameraCtrl != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(HishabRadius.md),
            child: SizedBox(
              height: 220,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileScanner(
                    controller: _cameraCtrl,
                    onDetect: (BarcodeCapture capture) {
                      for (final bc in capture.barcodes) {
                        final raw = bc.rawValue;
                        if (raw != null && raw.trim().isNotEmpty) {
                          _completeWithCode(raw, BarcodeScanSource.camera);
                          break;
                        }
                      }
                    },
                    errorBuilder: (ctx, error) => Container(
                      color: colors.surfaceSubtle,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.all(HishabSpacing.md),
                      child: Text(
                        'Camera unavailable: ${error.errorDetails?.message ?? error.errorCode.name}. Use manual entry below.',
                        textAlign: TextAlign.center,
                        style: HishabTypography.bodyCompact,
                      ),
                    ),
                  ),
                  Positioned(
                    top: HishabSpacing.xs,
                    right: HishabSpacing.xs,
                    child: HishabIconButton(
                      icon: _torchOn
                          ? LucideIcons.flashlightOff
                          : LucideIcons.flashlight,
                      tooltip: 'Toggle flash',
                      onPressed: () async {
                        await _cameraCtrl?.toggleTorch();
                        if (mounted) {
                          setState(() => _torchOn = !_torchOn);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: HishabSpacing.sm),
        ],
        HishabTextField(
          label:
              'Manual or HID Scanner Input (${widget.hidConfig.suffix.displayName})',
          hintText: 'Scan with USB/BT scanner or type EAN / UPC / QR value...',
          controller: _manualCtrl,
          prefixIcon: LucideIcons.scanBarcode,
          tabularNumbers: true,
          textInputAction: TextInputAction.search,
          onFieldSubmitted: (value) =>
              _completeWithCode(value, BarcodeScanSource.manual),
        ),
        const SizedBox(height: HishabSpacing.md),
        Wrap(
          spacing: HishabSpacing.xs,
          runSpacing: HishabSpacing.xs,
          alignment: WrapAlignment.end,
          children: [
            if (BarcodeScannerCapabilities.supportsCameraScanner)
              HishabGhostButton(
                label: _useCamera ? 'Hide Camera' : 'Open Camera',
                icon: LucideIcons.camera,
                onPressed: () => setState(() => _useCamera = !_useCamera),
              ),
            HishabSecondaryButton(
              label: 'Cancel',
              onPressed: () => Navigator.of(context).pop(),
            ),
            HishabPrimaryButton(
              label: 'Use Barcode',
              icon: LucideIcons.check,
              onPressed: () =>
                  _completeWithCode(_manualCtrl.text, BarcodeScanSource.manual),
            ),
          ],
        ),
      ],
    );
  }
}
