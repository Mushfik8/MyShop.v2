import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../responsive/hishab_breakpoints.dart';
import '../tokens/hishab_colors.dart';
import '../tokens/hishab_spacing.dart';
import '../typography/hishab_typography.dart';
import 'hishab_states.dart';

class HishabColumn<T> {
  const HishabColumn({
    required this.label,
    required this.cellBuilder,
    this.flex = 1,
    this.numeric = false,
    this.sortValue,
    this.showInMobileCard = true,
  });

  final String label;
  final Widget Function(BuildContext context, T item) cellBuilder;
  final int flex;
  final bool numeric;
  final Comparable<Object>? Function(T item)? sortValue;
  final bool showInMobileCard;
}

/// Responsive data table that renders a full sortable multi-column grid at
/// tablet/desktop widths (>=600dp) and transforms into compact cards on phones
/// (<600dp) so horizontal overflow never occurs.
class HishabDataTable<T> extends StatefulWidget {
  const HishabDataTable({
    super.key,
    required this.items,
    required this.columns,
    required this.emptyTitle,
    required this.emptyMessage,
    this.footerText,
    this.mobileCardTitle,
    this.onRowTap,
  });

  final List<T> items;
  final List<HishabColumn<T>> columns;
  final String emptyTitle;
  final String emptyMessage;
  final String? footerText;
  final String Function(T item)? mobileCardTitle;
  final ValueChanged<T>? onRowTap;

  @override
  State<HishabDataTable<T>> createState() => _HishabDataTableState<T>();
}

class _HishabDataTableState<T> extends State<HishabDataTable<T>> {
  int? _sortColumnIndex;
  bool _sortAscending = true;

  List<T> get _sortedItems {
    final index = _sortColumnIndex;
    if (index == null || index < 0 || index >= widget.columns.length) {
      return widget.items;
    }
    final sortExtractor = widget.columns[index].sortValue;
    if (sortExtractor == null) {
      return widget.items;
    }
    final copy = List<T>.from(widget.items);
    copy.sort((a, b) {
      final aVal = sortExtractor(a);
      final bVal = sortExtractor(b);
      if (aVal == null && bVal == null) {
        return 0;
      }
      if (aVal == null) {
        return _sortAscending ? -1 : 1;
      }
      if (bVal == null) {
        return _sortAscending ? 1 : -1;
      }
      final cmp = aVal.compareTo(bVal);
      return _sortAscending ? cmp : -cmp;
    });
    return copy;
  }

  void _toggleSort(int index) {
    if (widget.columns[index].sortValue == null) {
      return;
    }
    setState(() {
      if (_sortColumnIndex == index) {
        _sortAscending = !_sortAscending;
      } else {
        _sortColumnIndex = index;
        _sortAscending = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      return HishabEmptyState(
        title: widget.emptyTitle,
        message: widget.emptyMessage,
      );
    }

    final sorted = _sortedItems;
    return LayoutBuilder(
      builder: (context, constraints) {
        final useCardLayout = constraints.maxWidth < HishabBreakpoints.phoneMax;
        if (useCardLayout) {
          return _buildMobileCards(context, sorted);
        }
        return _buildDesktopTable(context, sorted);
      },
    );
  }

  Widget _buildMobileCards(BuildContext context, List<T> rows) {
    final colors = context.hishabColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < rows.length; i++) ...[
          Material(
            color: colors.surface,
            borderRadius: BorderRadius.circular(HishabRadius.md),
            child: InkWell(
              onTap: widget.onRowTap != null
                  ? () => widget.onRowTap!(rows[i])
                  : null,
              borderRadius: BorderRadius.circular(HishabRadius.md),
              child: Container(
                padding: const EdgeInsets.all(HishabSpacing.sm),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(HishabRadius.md),
                  border: Border.all(color: colors.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.mobileCardTitle != null) ...[
                      Text(
                        widget.mobileCardTitle!(rows[i]),
                        style: HishabTypography.bodyStrong,
                      ),
                      const SizedBox(height: HishabSpacing.xs),
                      const Divider(),
                      const SizedBox(height: HishabSpacing.xs),
                    ],
                    for (final col in widget.columns)
                      if (col.showInMobileCard)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 4,
                                child: Text(
                                  col.label,
                                  style: HishabTypography.captionMeta,
                                ),
                              ),
                              const SizedBox(width: HishabSpacing.xs),
                              Expanded(
                                flex: 6,
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: col.cellBuilder(context, rows[i]),
                                ),
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ),
          if (i < rows.length - 1) const SizedBox(height: HishabSpacing.xs),
        ],
        if (widget.footerText != null) ...[
          const SizedBox(height: HishabSpacing.xs),
          Text(widget.footerText!, style: HishabTypography.captionMeta),
        ],
      ],
    );
  }

  Widget _buildDesktopTable(BuildContext context, List<T> rows) {
    final colors = context.hishabColors;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(HishabRadius.md),
        border: Border.all(color: colors.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: colors.surfaceSubtle,
            padding: const EdgeInsets.symmetric(
              horizontal: HishabSpacing.md,
              vertical: HishabSpacing.sm,
            ),
            child: Row(
              children: [
                for (int c = 0; c < widget.columns.length; c++)
                  Expanded(
                    flex: widget.columns[c].flex,
                    child: Padding(
                      padding: EdgeInsets.only(
                        right: c < widget.columns.length - 1
                            ? (widget.columns[c].numeric
                                  ? HishabSpacing.lg
                                  : HishabSpacing.sm)
                            : 0,
                      ),
                      child: InkWell(
                        onTap: widget.columns[c].sortValue != null
                            ? () => _toggleSort(c)
                            : null,
                        child: Row(
                          mainAxisAlignment: widget.columns[c].numeric
                              ? MainAxisAlignment.end
                              : MainAxisAlignment.start,
                          children: [
                            Flexible(
                              child: Text(
                                widget.columns[c].label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: HishabTypography.captionMeta.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (widget.columns[c].sortValue != null) ...[
                              const SizedBox(width: 4),
                              Icon(
                                _sortColumnIndex == c
                                    ? (_sortAscending
                                          ? LucideIcons.arrowUp
                                          : LucideIcons.arrowDown)
                                    : LucideIcons.arrowUpDown,
                                size: 13,
                                color: _sortColumnIndex == c
                                    ? colors.primary
                                    : colors.textMuted,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(),
          for (int i = 0; i < rows.length; i++) ...[
            InkWell(
              onTap: widget.onRowTap != null
                  ? () => widget.onRowTap!(rows[i])
                  : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: HishabSpacing.md,
                  vertical: HishabSpacing.sm,
                ),
                child: Row(
                  children: [
                    for (int c = 0; c < widget.columns.length; c++)
                      Expanded(
                        flex: widget.columns[c].flex,
                        child: Padding(
                          padding: EdgeInsets.only(
                            right: c < widget.columns.length - 1
                                ? (widget.columns[c].numeric
                                      ? HishabSpacing.lg
                                      : HishabSpacing.sm)
                                : 0,
                          ),
                          child: Align(
                            alignment: widget.columns[c].numeric
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: widget.columns[c].cellBuilder(
                              context,
                              rows[i],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (i < rows.length - 1) const Divider(),
          ],
          if (widget.footerText != null) ...[
            const Divider(),
            Container(
              color: colors.surfaceSubtle,
              padding: const EdgeInsets.symmetric(
                horizontal: HishabSpacing.md,
                vertical: HishabSpacing.xs + 2,
              ),
              child: Text(
                widget.footerText!,
                style: HishabTypography.captionMeta,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
