import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/finance_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/reporting_models.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';

String _fmtPaisa(int paisa, RegionalCurrency curr, {bool showSign = false}) {
  return DecimalMoneyMath.formatPaisa(
    paisa,
    symbol: curr.symbol,
    showSign: showSign,
  );
}

class _ReportKpiTile extends StatelessWidget {
  const _ReportKpiTile({
    required this.label,
    required this.value,
    required this.sub,
    this.color,
  });

  final String label;
  final String value;
  final String sub;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return SizedBox(
      width: 215,
      child: HishabCard(
        padding: const EdgeInsets.all(HishabSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: HishabTypography.captionMeta.copyWith(
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: HishabTypography.sectionHeader.copyWith(
                color: color ?? colors.textDark,
              ),
            ),
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: HishabTypography.captionMeta.copyWith(
                color: colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ConsolidatedBusinessReportView extends StatelessWidget {
  const ConsolidatedBusinessReportView({
    super.key,
    required this.report,
    required this.currency,
  });

  final ConsolidatedBusinessReport report;
  final RegionalCurrency currency;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _ReportKpiTile(
              label: 'Consolidated Revenue',
              value: _fmtPaisa(report.pnl.netRevenuePaisa, currency),
              sub:
                  '${report.storeCount} store(s) · ${report.totalSalesCount} sales',
              color: colors.primary,
            ),
            _ReportKpiTile(
              label: 'Consolidated COGS',
              value: _fmtPaisa(report.pnl.netCogsPaisa, currency),
              sub: 'Historical locked cost',
            ),
            _ReportKpiTile(
              label: 'Consolidated Gross Profit',
              value: _fmtPaisa(report.pnl.grossProfitPaisa, currency),
              sub:
                  'Margin ${(report.pnl.grossMarginBps / 100.0).toStringAsFixed(2)}%',
              color: report.pnl.grossProfitPaisa >= 0
                  ? colors.success
                  : colors.error,
            ),
            _ReportKpiTile(
              label: 'Consolidated Net Profit',
              value: _fmtPaisa(
                report.pnl.netProfitAfterWriteOffsPaisa,
                currency,
              ),
              sub:
                  'Expenses ${_fmtPaisa(report.pnl.operatingExpensesPaisa, currency)}',
              color: report.pnl.netProfitAfterWriteOffsPaisa >= 0
                  ? colors.success
                  : colors.error,
            ),
            _ReportKpiTile(
              label: 'Net Purchases & Stock Val.',
              value: _fmtPaisa(report.totalPurchasesPaisa, currency),
              sub:
                  'Inventory Cost ${_fmtPaisa(report.totalInventoryCostValuationPaisa, currency)}',
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Branch-by-Branch Financial Comparison',
                style: HishabTypography.sectionHeader,
              ),
              const SizedBox(height: HishabSpacing.sm),
              HishabDataTable<StorePerformanceRow>(
                items: report.stores,
                mobileCardTitle: (s) => '${s.storeName} (${s.storeCode})',
                emptyTitle: 'No branches',
                emptyMessage:
                    'Add stores in Settings to compare multi-store financials.',
                columns: [
                  HishabColumn<StorePerformanceRow>(
                    label: 'Store',
                    flex: 3,
                    cellBuilder: (_, s) => Text(
                      '${s.storeName} (${s.storeCode})',
                      style: HishabTypography.bodyCompact.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  HishabColumn<StorePerformanceRow>(
                    label: 'Invoices',
                    flex: 1,
                    numeric: true,
                    cellBuilder: (_, s) => Text(
                      '${s.salesCount}',
                      style: HishabTypography.numericCell,
                    ),
                  ),
                  HishabColumn<StorePerformanceRow>(
                    label: 'Net Revenue',
                    flex: 2,
                    numeric: true,
                    cellBuilder: (_, s) => Text(
                      _fmtPaisa(s.netRevenueExTaxPaisa, currency),
                      style: HishabTypography.numericCell,
                    ),
                  ),
                  HishabColumn<StorePerformanceRow>(
                    label: 'COGS',
                    flex: 2,
                    numeric: true,
                    cellBuilder: (_, s) => Text(
                      _fmtPaisa(s.cogsPaisa ?? 0, currency),
                      style: HishabTypography.numericCell,
                    ),
                  ),
                  HishabColumn<StorePerformanceRow>(
                    label: 'Gross Profit',
                    flex: 2,
                    numeric: true,
                    cellBuilder: (_, s) => Text(
                      _fmtPaisa(s.grossProfitPaisa ?? 0, currency),
                      style: HishabTypography.numericCell,
                    ),
                  ),
                  HishabColumn<StorePerformanceRow>(
                    label: 'Expenses',
                    flex: 2,
                    numeric: true,
                    cellBuilder: (_, s) => Text(
                      _fmtPaisa(s.operatingExpensesPaisa ?? 0, currency),
                      style: HishabTypography.numericCell,
                    ),
                  ),
                  HishabColumn<StorePerformanceRow>(
                    label: 'Net Profit',
                    flex: 2,
                    numeric: true,
                    cellBuilder: (_, s) => Text(
                      _fmtPaisa(s.netProfitPaisa ?? 0, currency),
                      style: HishabTypography.numericCell.copyWith(
                        color: (s.netProfitPaisa ?? 0) >= 0
                            ? colors.success
                            : colors.error,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class SalesReportView extends StatelessWidget {
  const SalesReportView({
    super.key,
    required this.report,
    required this.currency,
  });

  final SalesReportSummary report;
  final RegionalCurrency currency;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _ReportKpiTile(
              label: 'Net Sales (Ex-Tax)',
              value: _fmtPaisa(report.netSalesExTaxPaisa, currency),
              sub:
                  'Gross ${_fmtPaisa(report.grossSalesExTaxPaisa, currency)} - Returns ${_fmtPaisa(report.returnsExTaxPaisa, currency)}',
              color: colors.primary,
            ),
            _ReportKpiTile(
              label: 'Total Billed (Incl-Tax)',
              value: _fmtPaisa(report.totalBilledInclTaxPaisa, currency),
              sub:
                  '${report.totalInvoices} invoices · Avg ${_fmtPaisa(report.averageInvoicePaisa, currency)}',
            ),
            _ReportKpiTile(
              label: 'Collected vs Due',
              value: _fmtPaisa(report.totalCollectedPaisa, currency),
              sub:
                  'Due Created ${_fmtPaisa(report.totalDueCreatedPaisa, currency)}',
              color: colors.success,
            ),
            _ReportKpiTile(
              label: 'Discounts & Tax',
              value: _fmtPaisa(report.totalDiscountPaisa, currency),
              sub: 'Tax ${_fmtPaisa(report.totalTaxCollectedPaisa, currency)}',
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        if (report.cashierBreakdown.isNotEmpty) ...[
          HishabCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Sales by Staff Member',
                  style: HishabTypography.sectionHeader,
                ),
                const SizedBox(height: HishabSpacing.xs),
                for (final c in report.cashierBreakdown)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            c.staffName,
                            style: HishabTypography.bodyCompact.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          '${c.invoicesCount} sales · ${_fmtPaisa(c.netSalesBilledPaisa, currency)}',
                          style: HishabTypography.numericCell,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: HishabSpacing.md),
        ],
        HishabCard(
          child: HishabDataTable<SalesReportRow>(
            items: report.rows,
            mobileCardTitle: (r) => '${r.invoiceNumber} · ${r.customerName}',
            emptyTitle: 'No sales in period',
            emptyMessage: 'Completed POS sales appear here.',
            columns: [
              HishabColumn<SalesReportRow>(
                label: 'Invoice',
                flex: 3,
                cellBuilder: (_, r) =>
                    Text(r.invoiceNumber, style: HishabTypography.numericCell),
              ),
              HishabColumn<SalesReportRow>(
                label: 'Store / Cashier',
                flex: 3,
                cellBuilder: (_, r) => Text(
                  '${r.storeName} · ${r.cashierName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.captionMeta,
                ),
              ),
              HishabColumn<SalesReportRow>(
                label: 'Customer',
                flex: 2,
                cellBuilder: (_, r) => Text(
                  r.customerName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.bodyCompact,
                ),
              ),
              HishabColumn<SalesReportRow>(
                label: 'Total',
                flex: 2,
                numeric: true,
                cellBuilder: (_, r) => Text(
                  _fmtPaisa(r.totalBilledPaisa, currency),
                  style: HishabTypography.numericCell,
                ),
              ),
              HishabColumn<SalesReportRow>(
                label: 'Status',
                flex: 2,
                cellBuilder: (_, r) => HishabStatusBadge(
                  label: r.status.displayName,
                  tone: r.status == SaleStatus.completed
                      ? HishabStatusTone.success
                      : HishabStatusTone.warning,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class PurchaseReportView extends StatelessWidget {
  const PurchaseReportView({
    super.key,
    required this.report,
    required this.currency,
  });

  final PurchaseReportSummary report;
  final RegionalCurrency currency;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _ReportKpiTile(
              label: 'Net Purchases',
              value: _fmtPaisa(report.netPurchasesPaisa, currency),
              sub:
                  '${report.totalPurchasesCount} bills · ${report.totalPurchaseReturnsCount} returns',
              color: colors.primary,
            ),
            _ReportKpiTile(
              label: 'Gross Purchased',
              value: _fmtPaisa(report.grossPurchasesTotalPaisa, currency),
              sub: 'Returns ${_fmtPaisa(report.totalReturnsPaisa, currency)}',
            ),
            _ReportKpiTile(
              label: 'Paid on Purchases',
              value: _fmtPaisa(report.totalPaidPaisa, currency),
              sub:
                  'Unpaid Payable ${_fmtPaisa(report.totalDueOnPurchasesPaisa, currency)}',
              color: colors.warningText,
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        if (report.supplierBreakdown.isNotEmpty) ...[
          HishabCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Supplier Summary', style: HishabTypography.sectionHeader),
                const SizedBox(height: HishabSpacing.xs),
                for (final s in report.supplierBreakdown)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.supplierName,
                            style: HishabTypography.bodyCompact.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          '${s.purchaseCount} bills · ${_fmtPaisa(s.totalPurchasedPaisa, currency)} (Due ${_fmtPaisa(s.totalDuePaisa, currency)})',
                          style: HishabTypography.numericCell,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: HishabSpacing.md),
        ],
        HishabCard(
          child: HishabDataTable<PurchaseRecord>(
            items: report.purchases,
            mobileCardTitle: (p) => '${p.purchaseNumber} · ${p.supplierName}',
            emptyTitle: 'No purchases recorded',
            emptyMessage: 'Create purchase invoices in Parties -> Purchases.',
            columns: [
              HishabColumn<PurchaseRecord>(
                label: 'Bill #',
                flex: 2,
                cellBuilder: (_, p) =>
                    Text(p.purchaseNumber, style: HishabTypography.numericCell),
              ),
              HishabColumn<PurchaseRecord>(
                label: 'Supplier',
                flex: 3,
                cellBuilder: (_, p) =>
                    Text(p.supplierName, style: HishabTypography.bodyCompact),
              ),
              HishabColumn<PurchaseRecord>(
                label: 'Total',
                flex: 2,
                numeric: true,
                cellBuilder: (_, p) => Text(
                  _fmtPaisa(p.totalPaisa, currency),
                  style: HishabTypography.numericCell,
                ),
              ),
              HishabColumn<PurchaseRecord>(
                label: 'Due',
                flex: 2,
                numeric: true,
                cellBuilder: (_, p) => Text(
                  _fmtPaisa(p.duePaisa, currency),
                  style: HishabTypography.numericCell,
                ),
              ),
              HishabColumn<PurchaseRecord>(
                label: 'Status',
                flex: 2,
                cellBuilder: (_, p) => HishabStatusBadge(
                  label: p.status.displayName,
                  tone: p.duePaisa == 0
                      ? HishabStatusTone.success
                      : HishabStatusTone.warning,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class ProductPerformanceReportView extends StatelessWidget {
  const ProductPerformanceReportView({
    super.key,
    required this.report,
    required this.currency,
  });

  final ProductPerformanceReport report;
  final RegionalCurrency currency;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final hasCost = report.totalCogsPaisa != null;
    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _ReportKpiTile(
              label: 'Products Evaluated',
              value: '${report.totalProductsEvaluated}',
              sub:
                  'Net Qty Sold ${UnitConversionCalculator.formatScaledQty(report.totalNetUnitsSoldScaled)}',
            ),
            _ReportKpiTile(
              label: 'Product Net Revenue',
              value: _fmtPaisa(report.totalNetRevenueExTaxPaisa, currency),
              sub:
                  '${report.bestMovingProducts.length} best · ${report.slowMovingProducts.length} slow',
              color: colors.primary,
            ),
            if (hasCost)
              _ReportKpiTile(
                label: 'Product Gross Profit',
                value: _fmtPaisa(report.totalGrossProfitPaisa ?? 0, currency),
                sub: 'COGS ${_fmtPaisa(report.totalCogsPaisa!, currency)}',
                color: colors.success,
              ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        LayoutBuilder(
          builder: (context, constraints) {
            final twoCol = constraints.maxWidth >= 780;
            final bestCard = HishabCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Best-Moving Products',
                    style: HishabTypography.sectionHeader,
                  ),
                  const SizedBox(height: HishabSpacing.xs),
                  if (report.bestMovingProducts.isEmpty)
                    Text(
                      'No top sellers in selected range.',
                      style: HishabTypography.captionMeta,
                    )
                  else
                    for (final p in report.bestMovingProducts)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${p.productName} (${p.sku})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: HishabTypography.bodyCompact.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              '${UnitConversionCalculator.formatScaledQty(p.netUnitsSoldScaled)} ${p.unitSymbol} · ${_fmtPaisa(p.netRevenueExTaxPaisa, currency)}',
                              style: HishabTypography.numericCell,
                            ),
                          ],
                        ),
                      ),
                ],
              ),
            );
            final slowCard = HishabCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Slow-Moving & Stagnant Stock',
                    style: HishabTypography.sectionHeader,
                  ),
                  const SizedBox(height: HishabSpacing.xs),
                  if (report.slowMovingProducts.isEmpty)
                    Text(
                      'No slow-moving stock detected.',
                      style: HishabTypography.captionMeta,
                    )
                  else
                    for (final p in report.slowMovingProducts)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${p.productName} (${p.sku})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: HishabTypography.bodyCompact.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              'Sold ${UnitConversionCalculator.formatScaledQty(p.netUnitsSoldScaled)} · On Hand ${UnitConversionCalculator.formatScaledQty(p.currentOnHandScaled)}',
                              style: HishabTypography.captionMeta.copyWith(
                                color: colors.warningText,
                              ),
                            ),
                          ],
                        ),
                      ),
                ],
              ),
            );
            if (twoCol) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: bestCard),
                  const SizedBox(width: HishabSpacing.md),
                  Expanded(child: slowCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                bestCard,
                const SizedBox(height: HishabSpacing.md),
                slowCard,
              ],
            );
          },
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: HishabDataTable<ProductPerformanceRow>(
            items: report.allProductPerformance,
            mobileCardTitle: (p) => '${p.productName} (${p.sku})',
            emptyTitle: 'No products',
            emptyMessage: 'Add catalog items to measure performance.',
            columns: [
              HishabColumn<ProductPerformanceRow>(
                label: 'Product',
                flex: 3,
                cellBuilder: (_, p) => Text(
                  '${p.productName} · ${p.sku}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.bodyCompact.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              HishabColumn<ProductPerformanceRow>(
                label: 'Net Qty',
                flex: 2,
                numeric: true,
                cellBuilder: (_, p) => Text(
                  '${UnitConversionCalculator.formatScaledQty(p.netUnitsSoldScaled)} ${p.unitSymbol}',
                  style: HishabTypography.numericCell,
                ),
              ),
              HishabColumn<ProductPerformanceRow>(
                label: 'Net Rev',
                flex: 2,
                numeric: true,
                cellBuilder: (_, p) => Text(
                  _fmtPaisa(p.netRevenueExTaxPaisa, currency),
                  style: HishabTypography.numericCell,
                ),
              ),
              if (hasCost)
                HishabColumn<ProductPerformanceRow>(
                  label: 'Gross Profit',
                  flex: 2,
                  numeric: true,
                  cellBuilder: (_, p) => Text(
                    '${_fmtPaisa(p.grossProfitPaisa ?? 0, currency)} (${((p.marginBps ?? 0) / 100.0).toStringAsFixed(1)}%)',
                    style: HishabTypography.numericCell,
                  ),
                ),
              HishabColumn<ProductPerformanceRow>(
                label: 'Velocity',
                flex: 2,
                cellBuilder: (_, p) => HishabStatusBadge(
                  label: p.velocityCategory.displayName,
                  tone: p.velocityCategory == ProductVelocityCategory.best
                      ? HishabStatusTone.success
                      : (p.velocityCategory == ProductVelocityCategory.slow
                            ? HishabStatusTone.warning
                            : HishabStatusTone.neutral),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class ExpenseReportView extends StatelessWidget {
  const ExpenseReportView({
    super.key,
    required this.report,
    required this.currency,
  });

  final ExpenseReportSummary report;
  final RegionalCurrency currency;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _ReportKpiTile(
              label: 'Total Active Expenses',
              value: _fmtPaisa(report.totalActiveExpensesPaisa, currency),
              sub: '${report.activeExpenseCount} active vouchers',
              color: colors.error,
            ),
            _ReportKpiTile(
              label: 'Cash Drawer vs Other',
              value: _fmtPaisa(report.cashDrawerOutflowPaisa, currency),
              sub:
                  'Bank/MFS ${_fmtPaisa(report.nonDrawerOutflowPaisa, currency)}',
            ),
            _ReportKpiTile(
              label: 'Reversed Vouchers',
              value: _fmtPaisa(report.totalReversedExpensesPaisa, currency),
              sub: '${report.reversedExpenseCount} reversed (excluded)',
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        if (report.byCategory.isNotEmpty) ...[
          HishabCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Expense Breakdown by Category',
                  style: HishabTypography.sectionHeader,
                ),
                const SizedBox(height: HishabSpacing.xs),
                for (final c in report.byCategory)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${c.categoryName} (${c.count})',
                            style: HishabTypography.bodyCompact.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          _fmtPaisa(c.totalPaisa, currency),
                          style: HishabTypography.numericCell,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: HishabSpacing.md),
        ],
        HishabCard(
          child: HishabDataTable<ExpenseEntity>(
            items: report.expenses,
            mobileCardTitle: (e) => '${e.title} · ${e.categoryName}',
            emptyTitle: 'No expenses recorded',
            emptyMessage: 'Record operational expenses in Parties -> Expenses.',
            columns: [
              HishabColumn<ExpenseEntity>(
                label: 'Title',
                flex: 3,
                cellBuilder: (_, e) => Text(
                  e.title,
                  style: HishabTypography.bodyCompact.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              HishabColumn<ExpenseEntity>(
                label: 'Category',
                flex: 2,
                cellBuilder: (_, e) =>
                    Text(e.categoryName, style: HishabTypography.captionMeta),
              ),
              HishabColumn<ExpenseEntity>(
                label: 'Method',
                flex: 2,
                cellBuilder: (_, e) => Text(
                  e.paymentMethod.displayName,
                  style: HishabTypography.captionMeta,
                ),
              ),
              HishabColumn<ExpenseEntity>(
                label: 'Amount',
                flex: 2,
                numeric: true,
                cellBuilder: (_, e) => Text(
                  _fmtPaisa(e.amountPaisa, currency),
                  style: HishabTypography.numericCell,
                ),
              ),
              HishabColumn<ExpenseEntity>(
                label: 'Status',
                flex: 2,
                cellBuilder: (_, e) => HishabStatusBadge(
                  label: e.isReversed ? 'Reversed' : 'Active',
                  tone: e.isReversed
                      ? HishabStatusTone.neutral
                      : HishabStatusTone.warning,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class PaymentReconciliationReportView extends StatelessWidget {
  const PaymentReconciliationReportView({
    super.key,
    required this.report,
    required this.currency,
  });

  final PaymentReconciliationReport report;
  final RegionalCurrency currency;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return ListView(
      children: [
        if (report.scopedToOwnCashier) ...[
          HishabCard(
            borderColor: colors.primary.withValues(alpha: 0.35),
            child: const Row(
              children: [
                Icon(LucideIcons.shieldCheck, size: 18),
                SizedBox(width: HishabSpacing.sm),
                Expanded(
                  child: Text(
                    'Scoped strictly to your own counter receipts & cash shifts.',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: HishabSpacing.md),
        ],
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _ReportKpiTile(
              label: 'Total Inflows',
              value: _fmtPaisa(report.totalInflowPaisa, currency),
              sub: 'Outflows ${_fmtPaisa(report.totalOutflowPaisa, currency)}',
              color: colors.success,
            ),
            _ReportKpiTile(
              label: 'Net Payment Flow',
              value: _fmtPaisa(
                report.netCashFlowPaisa,
                currency,
                showSign: true,
              ),
              sub:
                  'Drawer Net ${_fmtPaisa(report.drawerNetCashPaisa, currency, showSign: true)}',
              color: colors.primary,
            ),
            _ReportKpiTile(
              label: 'Shift Expected vs Counted',
              value: _fmtPaisa(report.totalShiftExpectedCashPaisa, currency),
              sub:
                  'Variance ${_fmtPaisa(report.totalShiftVariancePaisa, currency, showSign: true)}',
              color: report.totalShiftVariancePaisa == 0
                  ? colors.success
                  : colors.warningText,
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: HishabDataTable<PaymentMethodSummary>(
            items: report.byMethod,
            mobileCardTitle: (m) => m.method.displayName,
            emptyTitle: 'No payment movements',
            emptyMessage: 'No inflows or outflows found in period.',
            columns: [
              HishabColumn<PaymentMethodSummary>(
                label: 'Payment Method',
                flex: 3,
                cellBuilder: (_, m) => Text(
                  m.method.displayName,
                  style: HishabTypography.bodyCompact.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              HishabColumn<PaymentMethodSummary>(
                label: 'Txns',
                flex: 1,
                numeric: true,
                cellBuilder: (_, m) => Text(
                  '${m.transactionCount}',
                  style: HishabTypography.numericCell,
                ),
              ),
              HishabColumn<PaymentMethodSummary>(
                label: 'Inflow',
                flex: 2,
                numeric: true,
                cellBuilder: (_, m) => Text(
                  _fmtPaisa(m.inflowPaisa, currency),
                  style: HishabTypography.numericCell.copyWith(
                    color: colors.success,
                  ),
                ),
              ),
              HishabColumn<PaymentMethodSummary>(
                label: 'Outflow',
                flex: 2,
                numeric: true,
                cellBuilder: (_, m) => Text(
                  _fmtPaisa(m.outflowPaisa, currency),
                  style: HishabTypography.numericCell.copyWith(
                    color: colors.error,
                  ),
                ),
              ),
              HishabColumn<PaymentMethodSummary>(
                label: 'Net',
                flex: 2,
                numeric: true,
                cellBuilder: (_, m) => Text(
                  _fmtPaisa(m.netPaisa, currency, showSign: true),
                  style: HishabTypography.numericCell,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class LowStockExpiryReportView extends StatelessWidget {
  const LowStockExpiryReportView({
    super.key,
    required this.report,
    required this.currency,
    required this.onChangeWindowDays,
  });

  final LowStockExpiryReport report;
  final RegionalCurrency currency;
  final ValueChanged<int> onChangeWindowDays;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _ReportKpiTile(
              label: 'Low Stock SKUs',
              value: '${report.lowStockItems.length}',
              sub: report.lowStockCostValuationPaisa != null
                  ? 'Cost Value ${_fmtPaisa(report.lowStockCostValuationPaisa!, currency)}'
                  : 'Threshold alerts',
              color: colors.warningText,
            ),
            _ReportKpiTile(
              label: 'Expired Batches',
              value: '${report.expiredItems.length}',
              sub: report.expiredStockCostLossPaisa != null
                  ? 'Cost Exposure ${_fmtPaisa(report.expiredStockCostLossPaisa!, currency)}'
                  : 'Immediate quarantine',
              color: colors.error,
            ),
            _ReportKpiTile(
              label: 'Expiring <= ${report.withinDays}d',
              value: '${report.expiringSoonItems.length}',
              sub: 'Near-expiry batches',
            ),
            for (final d in const [7, 30, 90])
              ChoiceChip(
                label: Text('Within ${d}d'),
                selected: report.withinDays == d,
                onSelected: (_) => onChangeWindowDays(d),
              ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Low-Stock Items', style: HishabTypography.sectionHeader),
              const SizedBox(height: HishabSpacing.xs),
              HishabDataTable<LowStockAlertItem>(
                items: report.lowStockItems,
                mobileCardTitle: (a) => '${a.productName} (${a.storeName})',
                emptyTitle: 'No low-stock items',
                emptyMessage: 'All inventory meets reorder thresholds.',
                columns: [
                  HishabColumn<LowStockAlertItem>(
                    label: 'Product',
                    flex: 3,
                    cellBuilder: (_, a) => Text(
                      '${a.productName} (${a.primarySku})',
                      style: HishabTypography.bodyCompact.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  HishabColumn<LowStockAlertItem>(
                    label: 'Store',
                    flex: 2,
                    cellBuilder: (_, a) =>
                        Text(a.storeName, style: HishabTypography.captionMeta),
                  ),
                  HishabColumn<LowStockAlertItem>(
                    label: 'On Hand',
                    flex: 2,
                    numeric: true,
                    cellBuilder: (_, a) => Text(
                      '${UnitConversionCalculator.formatScaledQty(a.onHandQtyScaled)} ${a.unitSymbol}',
                      style: HishabTypography.numericCell,
                    ),
                  ),
                  HishabColumn<LowStockAlertItem>(
                    label: 'Threshold',
                    flex: 2,
                    numeric: true,
                    cellBuilder: (_, a) => Text(
                      '${UnitConversionCalculator.formatScaledQty(a.minStockThresholdScaled)} ${a.unitSymbol}',
                      style: HishabTypography.numericCell,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Expired & Near-Expiry Batches',
                style: HishabTypography.sectionHeader,
              ),
              const SizedBox(height: HishabSpacing.xs),
              HishabDataTable<ExpiryAlertItem>(
                items: [...report.expiredItems, ...report.expiringSoonItems],
                mobileCardTitle: (e) => '${e.productName} · ${e.batchNumber}',
                emptyTitle: 'No expiring batches',
                emptyMessage:
                    'No expired or near-expiry batches within window.',
                columns: [
                  HishabColumn<ExpiryAlertItem>(
                    label: 'Product / Batch',
                    flex: 3,
                    cellBuilder: (_, e) => Text(
                      '${e.productName} · Batch ${e.batchNumber}',
                      style: HishabTypography.bodyCompact.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  HishabColumn<ExpiryAlertItem>(
                    label: 'Store',
                    flex: 2,
                    cellBuilder: (_, e) =>
                        Text(e.storeName, style: HishabTypography.captionMeta),
                  ),
                  HishabColumn<ExpiryAlertItem>(
                    label: 'Qty',
                    flex: 2,
                    numeric: true,
                    cellBuilder: (_, e) => Text(
                      '${UnitConversionCalculator.formatScaledQty(e.onHandQtyScaled)} ${e.unitSymbol}',
                      style: HishabTypography.numericCell,
                    ),
                  ),
                  HishabColumn<ExpiryAlertItem>(
                    label: 'Status',
                    flex: 2,
                    cellBuilder: (_, e) => HishabStatusBadge(
                      label: e.isExpired
                          ? 'EXPIRED (${e.daysRemaining}d)'
                          : 'In ${e.daysRemaining}d',
                      tone: e.isExpired
                          ? HishabStatusTone.error
                          : HishabStatusTone.warning,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class StockDiscrepancyReportView extends StatelessWidget {
  const StockDiscrepancyReportView({
    super.key,
    required this.report,
    required this.currency,
  });

  final StockDiscrepancyReport report;
  final RegionalCurrency currency;

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final hasCost = report.netVarianceCostPaisa != null;
    return ListView(
      children: [
        Wrap(
          spacing: HishabSpacing.sm,
          runSpacing: HishabSpacing.sm,
          children: [
            _ReportKpiTile(
              label: 'Shortages / Losses',
              value: UnitConversionCalculator.formatScaledQty(
                report.totalShortageUnitsScaled,
              ),
              sub: hasCost
                  ? 'Cost ${_fmtPaisa(report.totalShortageCostPaisa!, currency)}'
                  : '${report.auditsCount} audits · ${report.writeOffEventsCount} write-offs',
              color: colors.error,
            ),
            _ReportKpiTile(
              label: 'Audit Surpluses',
              value: UnitConversionCalculator.formatScaledQty(
                report.totalSurplusUnitsScaled,
              ),
              sub: hasCost
                  ? 'Value ${_fmtPaisa(report.totalSurplusCostPaisa!, currency)}'
                  : 'Positive count variances',
              color: colors.success,
            ),
            _ReportKpiTile(
              label: 'Net Stock Variance',
              value: UnitConversionCalculator.formatScaledQty(
                report.netVarianceUnitsScaled,
              ),
              sub: hasCost
                  ? _fmtPaisa(
                      report.netVarianceCostPaisa!,
                      currency,
                      showSign: true,
                    )
                  : '${report.items.length} events',
              color: report.netVarianceUnitsScaled < 0
                  ? colors.error
                  : colors.primary,
            ),
          ],
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: HishabDataTable<StockDiscrepancyItem>(
            items: report.items,
            mobileCardTitle: (d) => '${d.productName} · ${d.referenceNumber}',
            emptyTitle: 'No stock discrepancies',
            emptyMessage: 'Audit variances, damage, expiry & shrinkage write-offs appear here.',
            columns: [
              HishabColumn<StockDiscrepancyItem>(
                label: 'Ref #',
                flex: 2,
                cellBuilder: (_, d) => Text(
                  d.referenceNumber,
                  style: HishabTypography.numericCell,
                ),
              ),
              HishabColumn<StockDiscrepancyItem>(
                label: 'Product',
                flex: 3,
                cellBuilder: (_, d) => Text(
                  '${d.productName} (${d.storeName})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.bodyCompact.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              HishabColumn<StockDiscrepancyItem>(
                label: 'Reason / Actor',
                flex: 3,
                cellBuilder: (_, d) => Text(
                  '${d.reasonLabel} · ${d.actorName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.captionMeta,
                ),
              ),
              HishabColumn<StockDiscrepancyItem>(
                label: 'Variance Qty',
                flex: 2,
                numeric: true,
                cellBuilder: (_, d) => Text(
                  '${d.varianceQtyScaled > 0 ? '+' : ''}${UnitConversionCalculator.formatScaledQty(d.varianceQtyScaled)}',
                  style: HishabTypography.numericCell.copyWith(
                    color: d.varianceQtyScaled >= 0
                        ? colors.success
                        : colors.error,
                  ),
                ),
              ),
              if (hasCost)
                HishabColumn<StockDiscrepancyItem>(
                  label: 'Cost Impact',
                  flex: 2,
                  numeric: true,
                  cellBuilder: (_, d) => Text(
                    _fmtPaisa(
                      d.varianceCostPaisa ?? 0,
                      currency,
                      showSign: true,
                    ),
                    style: HishabTypography.numericCell,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class StaffActivityLogsReportView extends StatefulWidget {
  const StaffActivityLogsReportView({
    super.key,
    required this.logs,
    required this.staffUsers,
    required this.selectedStaffId,
    required this.onSelectStaffId,
    required this.onSearchChanged,
  });

  final List<StaffActivityLogEntry> logs;
  final List<StaffUserEntity> staffUsers;
  final String? selectedStaffId;
  final ValueChanged<String?> onSelectStaffId;
  final ValueChanged<String> onSearchChanged;

  @override
  State<StaffActivityLogsReportView> createState() =>
      _StaffActivityLogsReportViewState();
}

class _StaffActivityLogsReportViewState
    extends State<StaffActivityLogsReportView> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        HishabCard(
          padding: const EdgeInsets.all(HishabSpacing.sm),
          child: Wrap(
            spacing: HishabSpacing.sm,
            runSpacing: HishabSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 220,
                child: HishabDropdownField<String?>(
                  label: 'Staff Member',
                  value: widget.selectedStaffId,
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All Staff'),
                    ),
                    for (final u in widget.staffUsers)
                      DropdownMenuItem<String?>(
                        value: u.id,
                        child: Text(u.fullName),
                      ),
                  ],
                  onChanged: widget.onSelectStaffId,
                ),
              ),
              SizedBox(
                width: 240,
                child: HishabSearchField(
                  controller: _searchCtrl,
                  hintText: 'Filter action, entity, or reason...',
                  onChanged: widget.onSearchChanged,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: HishabSpacing.md),
        HishabCard(
          child: HishabDataTable<StaffActivityLogEntry>(
            items: widget.logs,
            mobileCardTitle: (a) => '${a.actorName} · ${a.actionCode}',
            emptyTitle: 'No activity logs',
            emptyMessage: 'Staff audit trail events appear here automatically.',
            columns: [
              HishabColumn<StaffActivityLogEntry>(
                label: 'Staff Member',
                flex: 3,
                cellBuilder: (_, a) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      a.actorName,
                      style: HishabTypography.bodyCompact.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(a.actorRoleName, style: HishabTypography.captionMeta),
                  ],
                ),
              ),
              HishabColumn<StaffActivityLogEntry>(
                label: 'Action',
                flex: 3,
                cellBuilder: (_, a) => Text(
                  a.actionCode,
                  style: HishabTypography.bodyCompact.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              HishabColumn<StaffActivityLogEntry>(
                label: 'Store / Device',
                flex: 3,
                cellBuilder: (_, a) => Text(
                  '${a.storeName ?? 'Business Wide'} · ${a.deviceName ?? a.deviceId}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HishabTypography.captionMeta,
                ),
              ),
              HishabColumn<StaffActivityLogEntry>(
                label: 'Time (UTC)',
                flex: 2,
                cellBuilder: (_, a) => Text(
                  DateFormat('MM-dd HH:mm:ss').format(
                    DateTime.fromMillisecondsSinceEpoch(
                      a.createdAtMs,
                      isUtc: true,
                    ),
                  ),
                  style: HishabTypography.numericCell,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
