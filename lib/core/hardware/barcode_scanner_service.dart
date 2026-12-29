import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/catalog_inventory_models.dart';

enum BarcodeScanSource { hidWedge, camera, manual }

enum HidScanSuffix {
  enter('enter', 'Enter (CR / LF)'),
  tab('tab', 'Tab'),
  enterOrTab('enter_or_tab', 'Enter or Tab'),
  custom('custom', 'Custom Suffix Character');

  const HidScanSuffix(this.code, this.displayName);

  final String code;
  final String displayName;

  static HidScanSuffix fromCode(String code) {
    return HidScanSuffix.values.firstWhere(
      (s) => s.code == code,
      orElse: () => HidScanSuffix.enterOrTab,
    );
  }
}

class HidScannerConfig {
  const HidScannerConfig({
    this.suffix = HidScanSuffix.enterOrTab,
    this.customSuffixChar,
    this.stripPrefix,
    this.maxInterKeyGapMs = 80,
    this.minCodeLength = 3,
  });

  final HidScanSuffix suffix;
  final String? customSuffixChar;
  final String? stripPrefix;
  final int maxInterKeyGapMs;
  final int minCodeLength;
}

class ScannedBarcodeEvent {
  const ScannedBarcodeEvent({
    required this.barcode,
    required this.symbology,
    required this.source,
    required this.timestampMs,
  });

  final String barcode;
  final BarcodeSymbology symbology;
  final BarcodeScanSource source;
  final int timestampMs;
}

/// Processes USB & Bluetooth HID keyboard-wedge barcode scanner input across
/// Windows (and external HID scanners on Android/iOS) with configurable
/// Enter/Tab/custom suffixes and manual barcode entry support.
class HidBarcodeWedgeController {
  HidBarcodeWedgeController({
    this._config = const HidScannerConfig(),
    int Function()? clockMs,
  }) : _clockMs = clockMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  HidScannerConfig _config;
  final int Function() _clockMs;
  final StringBuffer _buffer = StringBuffer();
  int? _lastKeystrokeMs;

  final StreamController<ScannedBarcodeEvent> _controller =
      StreamController<ScannedBarcodeEvent>.broadcast();

  HidScannerConfig get config => _config;
  Stream<ScannedBarcodeEvent> get scans => _controller.stream;
  String get currentBuffer => _buffer.toString();

  void updateConfig(HidScannerConfig config) {
    _config = config;
    reset();
  }

  void reset() {
    _buffer.clear();
    _lastKeystrokeMs = null;
  }

  /// Processes a Flutter [KeyEvent]. Returns the finalized [ScannedBarcodeEvent]
  /// if a valid terminator suffix completed a scan burst, or null otherwise.
  ScannedBarcodeEvent? feedKeyEvent(KeyEvent event, {int? timestampMs}) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return null;
    }
    final nowMs = timestampMs ?? _clockMs();
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (_config.suffix == HidScanSuffix.enter ||
          _config.suffix == HidScanSuffix.enterOrTab) {
        return _flushBuffer(nowMs);
      }
      return null;
    }

    if (key == LogicalKeyboardKey.tab) {
      if (_config.suffix == HidScanSuffix.tab ||
          _config.suffix == HidScanSuffix.enterOrTab) {
        return _flushBuffer(nowMs);
      }
      return null;
    }

    final char = event.character;
    if (char == null || char.isEmpty) {
      return null;
    }
    return feedCharacter(char, timestampMs: nowMs);
  }

  /// Processes a single character from a keyboard wedge or text stream.
  ScannedBarcodeEvent? feedCharacter(String ch, {int? timestampMs}) {
    if (ch.isEmpty) {
      return null;
    }
    final nowMs = timestampMs ?? _clockMs();
    if (ch == '\r' || ch == '\n') {
      if (_config.suffix == HidScanSuffix.enter ||
          _config.suffix == HidScanSuffix.enterOrTab) {
        return _flushBuffer(nowMs);
      }
      return null;
    }
    if (ch == '\t') {
      if (_config.suffix == HidScanSuffix.tab ||
          _config.suffix == HidScanSuffix.enterOrTab) {
        return _flushBuffer(nowMs);
      }
      return null;
    }
    if (_config.suffix == HidScanSuffix.custom &&
        _config.customSuffixChar != null &&
        _config.customSuffixChar!.isNotEmpty &&
        ch == _config.customSuffixChar) {
      return _flushBuffer(nowMs);
    }

    final gap = _lastKeystrokeMs == null ? 0 : (nowMs - _lastKeystrokeMs!);
    if (_lastKeystrokeMs != null && gap > _config.maxInterKeyGapMs) {
      _buffer.clear();
    }
    _lastKeystrokeMs = nowMs;

    final codeUnit = ch.codeUnitAt(0);
    if (codeUnit >= 32 && codeUnit != 127) {
      _buffer.write(ch);
    }
    return null;
  }

  /// Emits a manually entered or pasted barcode (supporting manual fallback
  /// across Windows, Android, and iOS).
  ScannedBarcodeEvent? submitManual(String rawCode) {
    final trimmed = _stripConfiguredPrefix(rawCode.trim());
    if (trimmed.isEmpty) {
      return null;
    }
    final event = ScannedBarcodeEvent(
      barcode: trimmed,
      symbology: BarcodeClassifier.classify(trimmed),
      source: BarcodeScanSource.manual,
      timestampMs: _clockMs(),
    );
    _controller.add(event);
    return event;
  }

  ScannedBarcodeEvent? _flushBuffer(int nowMs) {
    final raw = _buffer.toString().trim();
    reset();
    final cleaned = _stripConfiguredPrefix(raw);
    if (cleaned.length < _config.minCodeLength) {
      return null;
    }
    final event = ScannedBarcodeEvent(
      barcode: cleaned,
      symbology: BarcodeClassifier.classify(cleaned),
      source: BarcodeScanSource.hidWedge,
      timestampMs: nowMs,
    );
    _controller.add(event);
    return event;
  }

  String _stripConfiguredPrefix(String value) {
    final prefix = _config.stripPrefix;
    if (prefix != null && prefix.isNotEmpty && value.startsWith(prefix)) {
      return value.substring(prefix.length);
    }
    return value;
  }

  Future<void> dispose() async {
    await _controller.close();
  }
}

/// Platform capability check for camera vs keyboard-wedge barcode input.
abstract final class BarcodeScannerCapabilities {
  static bool get supportsCameraScanner => Platform.isAndroid || Platform.isIOS;
  static bool get supportsHidWedgePrimary => Platform.isWindows;
}
