import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../tokens/hishab_colors.dart';
import '../tokens/hishab_spacing.dart';
import '../typography/hishab_typography.dart';

typedef HishabFieldValidator = String? Function(String? value);

/// Pure-Dart reusable form field validators tailored to Bangladesh retail rules.
abstract final class HishabValidators {
  static final RegExp _bdPhoneRegex = RegExp(r'^(?:\+?88)?01[3-9]\d{8}$');
  static final RegExp _skuRegex = RegExp(r'^[A-Za-z0-9][A-Za-z0-9\-_]{2,23}$');

  static HishabFieldValidator requiredText(String message) {
    return (value) {
      if (value == null || value.trim().isEmpty) {
        return message;
      }
      return null;
    };
  }

  static HishabFieldValidator minLength(int min, String message) {
    return (value) {
      final text = value?.trim() ?? '';
      if (text.length < min) {
        return message;
      }
      return null;
    };
  }

  static HishabFieldValidator bdMobilePhone({
    String requiredMessage = 'Phone number is required',
    String invalidMessage = 'Enter a valid BD number (01XXXXXXXXX)',
  }) {
    return (value) {
      final normalized = (value ?? '').replaceAll(RegExp(r'[\s\-]'), '');
      if (normalized.isEmpty) {
        return requiredMessage;
      }
      if (!_bdPhoneRegex.hasMatch(normalized)) {
        return invalidMessage;
      }
      return null;
    };
  }

  static HishabFieldValidator positiveAmount({
    String requiredMessage = 'Amount is required',
    String invalidMessage = 'Enter an amount greater than 0',
  }) {
    return (value) {
      final text = value?.trim() ?? '';
      if (text.isEmpty) {
        return requiredMessage;
      }
      final parsed = double.tryParse(text);
      if (parsed == null || parsed <= 0) {
        return invalidMessage;
      }
      return null;
    };
  }

  static HishabFieldValidator skuCode({
    String requiredMessage = 'SKU code is required',
    String invalidMessage = 'Use 3–24 letters, digits, - or _',
  }) {
    return (value) {
      final text = value?.trim() ?? '';
      if (text.isEmpty) {
        return requiredMessage;
      }
      if (!_skuRegex.hasMatch(text)) {
        return invalidMessage;
      }
      return null;
    };
  }

  static HishabFieldValidator compose(List<HishabFieldValidator> validators) {
    return (value) {
      for (final validator in validators) {
        final error = validator(value);
        if (error != null) {
          return error;
        }
      }
      return null;
    };
  }
}

class HishabTextField extends StatelessWidget {
  const HishabTextField({
    super.key,
    required this.label,
    this.controller,
    this.hintText,
    this.helperText,
    this.prefixIcon,
    this.prefixText,
    this.suffixIcon,
    this.validator,
    this.keyboardType,
    this.inputFormatters,
    this.textInputAction,
    this.maxLines = 1,
    this.enabled = true,
    this.readOnly = false,
    this.onChanged,
    this.onFieldSubmitted,
    this.tabularNumbers = false,
  });

  final String label;
  final TextEditingController? controller;
  final String? hintText;
  final String? helperText;
  final IconData? prefixIcon;
  final String? prefixText;
  final Widget? suffixIcon;
  final HishabFieldValidator? validator;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final TextInputAction? textInputAction;
  final int maxLines;
  final bool enabled;
  final bool readOnly;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onFieldSubmitted;
  final bool tabularNumbers;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: HishabTypography.captionMeta.copyWith(
            color: colors.textDark,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: HishabSpacing.xxs + 2),
        TextFormField(
          controller: controller,
          validator: validator,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          textInputAction: textInputAction,
          maxLines: maxLines,
          enabled: enabled,
          readOnly: readOnly,
          onChanged: onChanged,
          onFieldSubmitted: onFieldSubmitted,
          style: tabularNumbers
              ? HishabTypography.numericCell.copyWith(fontSize: 14)
              : HishabTypography.bodyPrimary,
          decoration: InputDecoration(
            hintText: hintText,
            helperText: helperText,
            prefixText: prefixText,
            prefixIcon: prefixIcon != null
                ? Icon(prefixIcon, size: 18, color: colors.textMuted)
                : null,
            suffixIcon: suffixIcon,
          ),
        ),
      ],
    );
  }
}

class HishabSearchField extends StatelessWidget {
  const HishabSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.onClear,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        return TextField(
          controller: controller,
          onChanged: onChanged,
          style: HishabTypography.bodyCompact,
          decoration: InputDecoration(
            hintText: hintText,
            prefixIcon: Icon(
              LucideIcons.search,
              size: 16,
              color: colors.textMuted,
            ),
            suffixIcon: value.text.isNotEmpty
                ? IconButton(
                    icon: Icon(
                      LucideIcons.x,
                      size: 16,
                      color: colors.textMuted,
                    ),
                    onPressed: () {
                      controller.clear();
                      onChanged('');
                      onClear?.call();
                    },
                  )
                : null,
          ),
        );
      },
    );
  }
}

class HishabCurrencyField extends StatelessWidget {
  const HishabCurrencyField({
    super.key,
    required this.label,
    required this.controller,
    this.hintText = '0.00',
    this.suffixIcon,
    this.validator,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final String hintText;
  final Widget? suffixIcon;
  final HishabFieldValidator? validator;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return HishabTextField(
      label: label,
      controller: controller,
      hintText: hintText,
      prefixText: '৳ ',
      suffixIcon: suffixIcon,
      tabularNumbers: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: <TextInputFormatter>[
        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
      ],
      validator: validator,
      onChanged: onChanged,
    );
  }
}

class HishabDropdownField<T> extends StatelessWidget {
  const HishabDropdownField({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.validator,
  });

  final String label;
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;
  final String? Function(T? value)? validator;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: HishabTypography.captionMeta.copyWith(
            color: colors.textDark,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: HishabSpacing.xxs + 2),
        DropdownButtonFormField<T>(
          initialValue: value,
          items: items,
          onChanged: onChanged,
          validator: validator,
          isExpanded: true,
          icon: Icon(
            LucideIcons.chevronDown,
            size: 18,
            color: colors.textMuted,
          ),
          style: HishabTypography.bodyPrimary,
          decoration: const InputDecoration(),
        ),
      ],
    );
  }
}
