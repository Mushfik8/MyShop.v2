import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../tokens/hishab_colors.dart';
import '../tokens/hishab_spacing.dart';
import '../typography/hishab_typography.dart';
import 'hishab_buttons.dart';

enum HishabStatusTone { neutral, primary, success, warning, error }

class HishabCard extends StatelessWidget {
  const HishabCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(HishabSpacing.md),
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(HishabRadius.md),
        border: Border.all(color: borderColor ?? colors.borderSubtle),
      ),
      padding: padding,
      child: child,
    );
  }
}

class HishabStatusBadge extends StatelessWidget {
  const HishabStatusBadge({
    super.key,
    required this.label,
    this.tone = HishabStatusTone.neutral,
    this.icon,
  });

  final String label;
  final HishabStatusTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final (bg, fg, border) = switch (tone) {
      HishabStatusTone.neutral => (
        colors.canvas,
        colors.textMuted,
        colors.borderSubtle,
      ),
      HishabStatusTone.primary => (
        colors.primaryTint,
        colors.primary,
        colors.primary.withValues(alpha: 0.25),
      ),
      HishabStatusTone.success => (
        colors.successTint,
        colors.success,
        colors.success.withValues(alpha: 0.25),
      ),
      HishabStatusTone.warning => (
        colors.warningTint,
        colors.warningText,
        colors.warning.withValues(alpha: 0.35),
      ),
      HishabStatusTone.error => (
        colors.errorTint,
        colors.error,
        colors.error.withValues(alpha: 0.28),
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: HishabSpacing.xs,
        vertical: HishabSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(HishabRadius.pill),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: HishabTypography.captionMeta.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Clearly flags demo/mock fixtures so test data is never mistaken for production.
class HishabDemoBanner extends StatelessWidget {
  const HishabDemoBanner({
    super.key,
    required this.title,
    required this.subtitle,
  });

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: HishabSpacing.md,
        vertical: HishabSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.warningTint,
        borderRadius: BorderRadius.circular(HishabRadius.md),
        border: Border.all(color: colors.warning.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(LucideIcons.database, size: 18, color: colors.warningText),
          const SizedBox(width: HishabSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: HishabTypography.captionMeta.copyWith(
                    color: colors.warningText,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: HishabTypography.bodyCompact.copyWith(
                    color: colors.textDark,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class HishabLoadingState extends StatelessWidget {
  const HishabLoadingState({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return HishabCard(
      padding: const EdgeInsets.symmetric(
        horizontal: HishabSpacing.lg,
        vertical: HishabSpacing.md,
      ),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  valueColor: AlwaysStoppedAnimation<Color>(colors.primary),
                ),
              ),
              const SizedBox(height: HishabSpacing.md),
              Text(
                message,
                textAlign: TextAlign.center,
                style: HishabTypography.bodyPrimary.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class HishabErrorState extends StatelessWidget {
  const HishabErrorState({
    super.key,
    required this.title,
    required this.message,
    this.retryLabel,
    this.onRetry,
  });

  final String title;
  final String message;
  final String? retryLabel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return HishabCard(
      borderColor: colors.error.withValues(alpha: 0.35),
      padding: const EdgeInsets.all(HishabSpacing.lg),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: colors.errorTint,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  LucideIcons.triangleAlert,
                  size: 20,
                  color: colors.error,
                ),
              ),
              const SizedBox(height: HishabSpacing.sm),
              Text(
                title,
                textAlign: TextAlign.center,
                style: HishabTypography.sectionHeader,
              ),
              const SizedBox(height: HishabSpacing.xs),
              Text(
                message,
                textAlign: TextAlign.center,
                style: HishabTypography.bodyCompact.copyWith(
                  color: colors.textMuted,
                ),
              ),
              if (onRetry != null && retryLabel != null) ...[
                const SizedBox(height: HishabSpacing.md),
                HishabPrimaryButton(
                  label: retryLabel!,
                  icon: LucideIcons.refreshCw,
                  onPressed: onRetry,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class HishabEmptyState extends StatelessWidget {
  const HishabEmptyState({
    super.key,
    required this.title,
    required this.message,
    this.icon = LucideIcons.inbox,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return HishabCard(
      padding: const EdgeInsets.all(HishabSpacing.lg),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: colors.canvas,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.borderSubtle),
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 22, color: colors.textMuted),
                ),
                const SizedBox(height: HishabSpacing.sm),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: HishabTypography.sectionHeader,
                ),
                const SizedBox(height: HishabSpacing.xs),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: HishabTypography.bodyCompact.copyWith(
                    color: colors.textMuted,
                  ),
                ),
                if (onAction != null && actionLabel != null) ...[
                  const SizedBox(height: HishabSpacing.md),
                  HishabSecondaryButton(
                    label: actionLabel!,
                    onPressed: onAction,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
