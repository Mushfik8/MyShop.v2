import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';

/// Touch-optimized numeric keypad modal for entering fractional quantities
/// or BDT cash/tendered amounts without cramped soft keyboards.
Future<String?> showTouchNumpadModal({
  required BuildContext context,
  required String title,
  String initialValue = '',
  bool allowDecimal = true,
  String unitSuffix = '',
}) {
  return showHishabAdaptiveSheetOrDialog<String>(
    context: context,
    title: title,
    desktopMaxWidth: 360,
    bodyBuilder: (modalCtx) => _TouchNumpadBody(
      modalCtx: modalCtx,
      initialValue: initialValue,
      allowDecimal: allowDecimal,
      unitSuffix: unitSuffix,
    ),
  );
}

class _TouchNumpadBody extends StatefulWidget {
  const _TouchNumpadBody({
    required this.modalCtx,
    required this.initialValue,
    required this.allowDecimal,
    required this.unitSuffix,
  });

  final BuildContext modalCtx;
  final String initialValue;
  final bool allowDecimal;
  final String unitSuffix;

  @override
  State<_TouchNumpadBody> createState() => _TouchNumpadBodyState();
}

class _TouchNumpadBodyState extends State<_TouchNumpadBody> {
  late String _value = widget.initialValue == '0' ? '' : widget.initialValue;

  void _pressDigit(String token) {
    setState(() {
      if (token == '.' && (!widget.allowDecimal || _value.contains('.'))) {
        return;
      }
      if (token == '00' && _value.isEmpty) {
        _value = '0';
        return;
      }
      if (_value == '0' && token != '.') {
        _value = token;
      } else {
        _value = '$_value$token';
      }
    });
  }

  void _backspace() {
    if (_value.isEmpty) return;
    setState(() => _value = _value.substring(0, _value.length - 1));
  }

  void _clear() => setState(() => _value = '');

  Widget _keyButton(String label, {VoidCallback? onTap}) {
    final colors = context.hishabColors;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Material(
          color: colors.surfaceSubtle,
          borderRadius: BorderRadius.circular(HishabRadius.sm),
          child: InkWell(
            borderRadius: BorderRadius.circular(HishabRadius.sm),
            onTap: onTap ?? () => _pressDigit(label),
            child: Container(
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: colors.borderSubtle),
                borderRadius: BorderRadius.circular(HishabRadius.sm),
              ),
              child: Text(
                label,
                style: HishabTypography.sectionHeader.copyWith(
                  fontFeatures: HishabTypography.tabularFeatures,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final display = _value.isEmpty ? '0' : _value;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: HishabSpacing.md,
            vertical: HishabSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: colors.canvas,
            borderRadius: BorderRadius.circular(HishabRadius.sm),
            border: Border.all(color: colors.borderStrong),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                widget.unitSuffix,
                style: HishabTypography.captionMeta.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Flexible(
                child: Text(
                  display,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.displayTotal,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.sm),
        Row(children: [_keyButton('1'), _keyButton('2'), _keyButton('3')]),
        Row(children: [_keyButton('4'), _keyButton('5'), _keyButton('6')]),
        Row(children: [_keyButton('7'), _keyButton('8'), _keyButton('9')]),
        Row(
          children: [
            if (widget.allowDecimal) _keyButton('.') else _keyButton('00'),
            _keyButton('0'),
            _keyButton('⌫', onTap: _backspace),
          ],
        ),
        const SizedBox(height: HishabSpacing.sm),
        Row(
          children: [
            Expanded(
              child: HishabSecondaryButton(label: 'Clear', onPressed: _clear),
            ),
            const SizedBox(width: HishabSpacing.xs),
            Expanded(
              flex: 2,
              child: HishabPrimaryButton(
                label: 'Apply',
                icon: LucideIcons.check,
                onPressed: () {
                  final out = _value.trim();
                  Navigator.of(widget.modalCtx).pop(out.isEmpty ? '0' : out);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}
