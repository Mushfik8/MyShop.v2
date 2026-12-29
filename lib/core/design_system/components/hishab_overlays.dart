import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../responsive/hishab_breakpoints.dart';
import '../tokens/hishab_colors.dart';
import '../tokens/hishab_spacing.dart';
import '../typography/hishab_typography.dart';
import 'hishab_buttons.dart';

Future<bool> showHishabConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  required String cancelLabel,
  bool destructive = false,
}) async {
  final colors = context.hishabColors;
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(
          HishabSpacing.lg,
          HishabSpacing.lg,
          HishabSpacing.lg,
          HishabSpacing.xs,
        ),
        contentPadding: const EdgeInsets.fromLTRB(
          HishabSpacing.lg,
          0,
          HishabSpacing.lg,
          HishabSpacing.md,
        ),
        actionsPadding: const EdgeInsets.fromLTRB(
          HishabSpacing.lg,
          0,
          HishabSpacing.lg,
          HishabSpacing.md,
        ),
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: destructive ? colors.errorTint : colors.primaryTint,
                borderRadius: BorderRadius.circular(HishabRadius.sm),
              ),
              alignment: Alignment.center,
              child: Icon(
                destructive
                    ? LucideIcons.triangleAlert
                    : LucideIcons.circleAlert,
                size: 18,
                color: destructive ? colors.error : colors.primary,
              ),
            ),
            const SizedBox(width: HishabSpacing.sm),
            Expanded(child: Text(title, style: HishabTypography.sectionHeader)),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            message,
            style: HishabTypography.bodyPrimary.copyWith(
              color: colors.textMuted,
            ),
          ),
        ),
        actions: [
          HishabSecondaryButton(
            label: cancelLabel,
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
          if (destructive)
            HishabDangerButton(
              label: confirmLabel,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            )
          else
            HishabPrimaryButton(
              label: confirmLabel,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
        ],
      );
    },
  );
  return result ?? false;
}

/// Presents a rounded ModalBottomSheet on phones (<600dp) and a centered
/// Dialog on tablets and desktops (>=600dp).
Future<T?> showHishabAdaptiveSheetOrDialog<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  required WidgetBuilder bodyBuilder,
  double desktopMaxWidth = 520,
}) {
  final colors = context.hishabColors;
  final isPhone = HishabBreakpoints.isPhone(context);

  if (isPhone) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      useRootNavigator: true,
      builder: (sheetContext) {
        final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              HishabSpacing.md,
              0,
              HishabSpacing.md,
              HishabSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(title, style: HishabTypography.sectionHeader),
                    ),
                    HishabIconButton(
                      icon: LucideIcons.x,
                      tooltip: 'Close',
                      outlined: false,
                      onPressed: () => Navigator.of(sheetContext).pop(),
                    ),
                  ],
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: HishabSpacing.xxs),
                  Text(subtitle, style: HishabTypography.captionMeta),
                ],
                const SizedBox(height: HishabSpacing.md),
                const Divider(),
                const SizedBox(height: HishabSpacing.md),
                bodyBuilder(sheetContext),
              ],
            ),
          ),
        );
      },
    );
  }

  return showDialog<T>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) {
      return Dialog(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: desktopMaxWidth),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(HishabSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: HishabTypography.sectionHeader),
                          if (subtitle != null) ...[
                            const SizedBox(height: HishabSpacing.xxs),
                            Text(
                              subtitle,
                              style: HishabTypography.captionMeta.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    HishabIconButton(
                      icon: LucideIcons.x,
                      tooltip: 'Close',
                      outlined: false,
                      onPressed: () => Navigator.of(dialogContext).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: HishabSpacing.md),
                const Divider(),
                const SizedBox(height: HishabSpacing.md),
                bodyBuilder(dialogContext),
              ],
            ),
          ),
        ),
      );
    },
  );
}

void showHishabSnackBar(
  BuildContext context, {
  required String message,
  bool isError = false,
}) {
  final colors = context.hishabColors;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        backgroundColor: isError ? colors.error : colors.textDark,
        content: Row(
          children: [
            Icon(
              isError ? LucideIcons.circleAlert : LucideIcons.circleCheck,
              size: 16,
              color: HishabPalette.white,
            ),
            const SizedBox(width: HishabSpacing.xs),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
}
