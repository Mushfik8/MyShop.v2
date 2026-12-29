import 'package:material_ui/material_ui.dart';

import '../../responsive/hishab_breakpoints.dart';
import '../tokens/hishab_colors.dart';
import '../tokens/hishab_spacing.dart';
import '../typography/hishab_typography.dart';

enum _HishabButtonVariant { primary, secondary, danger, ghost }

class _HishabButtonBase extends StatelessWidget {
  const _HishabButtonBase({
    required this.label,
    required this.variant,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.isExpanded = false,
    this.compact = false,
  });

  final String label;
  final _HishabButtonVariant variant;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool isExpanded;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final effectiveOnPressed = isLoading ? null : onPressed;
    final minHeight = compact
        ? 36.0
        : HishabBreakpoints.controlMinHeight(context);

    final (bg, fg, borderColor) = switch (variant) {
      _HishabButtonVariant.primary => (
        colors.primary,
        HishabPalette.white,
        colors.primary,
      ),
      _HishabButtonVariant.secondary => (
        colors.surface,
        colors.textDark,
        colors.borderStrong,
      ),
      _HishabButtonVariant.danger => (
        colors.error,
        HishabPalette.white,
        colors.error,
      ),
      _HishabButtonVariant.ghost => (
        Colors.transparent,
        colors.primary,
        Colors.transparent,
      ),
    };

    final child = Row(
      mainAxisSize: isExpanded ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (isLoading) ...[
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(fg),
            ),
          ),
          const SizedBox(width: HishabSpacing.xs),
        ] else if (icon != null) ...[
          Icon(icon, size: 17, color: fg),
          const SizedBox(width: HishabSpacing.xs),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HishabTypography.bodyStrong.copyWith(
              fontSize: compact ? 13 : 14,
              color: effectiveOnPressed == null
                  ? fg.withValues(alpha: 0.55)
                  : fg,
            ),
          ),
        ),
      ],
    );

    final style = ButtonStyle(
      elevation: const WidgetStatePropertyAll<double>(0),
      shadowColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      minimumSize: WidgetStatePropertyAll<Size>(
        Size(isExpanded ? double.infinity : 0, minHeight),
      ),
      padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(
          horizontal: compact ? HishabSpacing.sm : HishabSpacing.md,
          vertical: HishabSpacing.xs,
        ),
      ),
      backgroundColor: WidgetStateProperty.resolveWith<Color>((states) {
        if (states.contains(WidgetState.disabled)) {
          return variant == _HishabButtonVariant.ghost
              ? Colors.transparent
              : colors.canvas;
        }
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.pressed)) {
          return switch (variant) {
            _HishabButtonVariant.primary => HishabPalette.primaryBlueHover,
            _HishabButtonVariant.secondary => colors.surfaceSubtle,
            _HishabButtonVariant.danger => const Color(0xFFBD3737),
            _HishabButtonVariant.ghost => colors.primaryTint,
          };
        }
        return bg;
      }),
      foregroundColor: WidgetStatePropertyAll<Color>(fg),
      side: WidgetStateProperty.resolveWith<BorderSide>((states) {
        if (variant == _HishabButtonVariant.ghost) {
          return BorderSide.none;
        }
        if (states.contains(WidgetState.disabled)) {
          return BorderSide(color: colors.borderSubtle);
        }
        return BorderSide(color: borderColor);
      }),
      shape: WidgetStatePropertyAll<OutlinedBorder>(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HishabRadius.sm),
        ),
      ),
    );

    return ElevatedButton(
      onPressed: effectiveOnPressed,
      style: style,
      child: child,
    );
  }
}

class HishabPrimaryButton extends StatelessWidget {
  const HishabPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.isExpanded = false,
    this.compact = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool isExpanded;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return _HishabButtonBase(
      label: label,
      variant: _HishabButtonVariant.primary,
      onPressed: onPressed,
      icon: icon,
      isLoading: isLoading,
      isExpanded: isExpanded,
      compact: compact,
    );
  }
}

class HishabSecondaryButton extends StatelessWidget {
  const HishabSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.isExpanded = false,
    this.compact = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool isExpanded;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return _HishabButtonBase(
      label: label,
      variant: _HishabButtonVariant.secondary,
      onPressed: onPressed,
      icon: icon,
      isLoading: isLoading,
      isExpanded: isExpanded,
      compact: compact,
    );
  }
}

class HishabDangerButton extends StatelessWidget {
  const HishabDangerButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.isExpanded = false,
    this.compact = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool isExpanded;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return _HishabButtonBase(
      label: label,
      variant: _HishabButtonVariant.danger,
      onPressed: onPressed,
      icon: icon,
      isLoading: isLoading,
      isExpanded: isExpanded,
      compact: compact,
    );
  }
}

class HishabGhostButton extends StatelessWidget {
  const HishabGhostButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.isExpanded = false,
    this.compact = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool isExpanded;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return _HishabButtonBase(
      label: label,
      variant: _HishabButtonVariant.ghost,
      onPressed: onPressed,
      icon: icon,
      isLoading: isLoading,
      isExpanded: isExpanded,
      compact: compact,
    );
  }
}

/// Accessible icon-only button with consistent 40-48dp footprint and border.
class HishabIconButton extends StatelessWidget {
  const HishabIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.outlined = true,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final size = HishabBreakpoints.isDesktop(context) ? 38.0 : 44.0;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(HishabRadius.sm),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: outlined ? colors.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(HishabRadius.sm),
            border: outlined ? Border.all(color: colors.borderSubtle) : null,
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 18, color: colors.textDark),
        ),
      ),
    );
  }
}
