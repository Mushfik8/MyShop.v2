import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/rbac_permissions.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../../core/state/app_database_provider.dart';
import '../../../auth/presentation/supervisor_override_dialog.dart';

Future<SaleReturnRecord?> showSaleReturnOrVoidDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required SaleRecord sale,
  bool startInVoidMode = false,
}) {
  return showHishabAdaptiveSheetOrDialog<SaleReturnRecord>(
    context: context,
    title: startInVoidMode
        ? 'Void Sale · ${sale.invoiceNumber}'
        : 'Return / Void · ${sale.invoiceNumber}',
    subtitle: 'Compensating audit & inventory records preserve the original sale immutable.',
    desktopMaxWidth: 620,
    bodyBuilder: (modalCtx) => _SaleReturnVoidBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      sale: sale,
      startInVoidMode: startInVoidMode,
    ),
  );
}

class _SaleReturnVoidBody extends StatefulWidget {
  const _SaleReturnVoidBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    required this.sale,
    required this.startInVoidMode,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final SaleRecord sale;
  final bool startInVoidMode;

  @override
  State<_SaleReturnVoidBody> createState() => _SaleReturnVoidBodyState();
}

class _SaleReturnVoidBodyState extends State<_SaleReturnVoidBody> {
  late bool _isVoidMode = widget.startInVoidMode;
  final _reasonCtrl = TextEditingController();
  late String _refundMethod =
      widget.sale.duePaisa > 0 && widget.sale.paidPaisa == 0
      ? 'customer_due_credit'
      : 'cash';
  final Map<String, TextEditingController> _qtyCtrls = {};
  final Map<String, ReturnRestockCondition> _conditions = {};
  bool _submitting = false;
  String? _error;
  late final String _idempKey = const Uuid().v7();

  @override
  void initState() {
    super.initState();
    for (final item in widget.sale.items) {
      _qtyCtrls[item.id] = TextEditingController(
        text: item.returnableQtyScaled > 0
            ? UnitConversionCalculator.formatScaledQty(item.returnableQtyScaled)
            : '0',
      );
      _conditions[item.id] = item.isManualItem
          ? ReturnRestockCondition.noInventory
          : ReturnRestockCondition.restock;
    }
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    for (final c in _qtyCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final reason = _reasonCtrl.text.trim();
    if (reason.isEmpty) {
      setState(() => _error = 'Reason is required for audit compliance.');
      return;
    }

    String? supervisorId;
    if (!widget.session.hasPermission(HishabPermission.posSaleReturnVoid)) {
      final approvedBy = await showSupervisorOverrideDialog(
        context: context,
        ref: widget.ref,
        currentSession: widget.session,
        requiredPermission: HishabPermission.posSaleReturnVoid,
        actionTitle: _isVoidMode ? 'Void Sale' : 'Process Sale Return',
      );
      if (approvedBy == null) {
        return;
      }
      supervisorId = approvedBy.id;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final repo = await widget.ref.read(posRepositoryProvider.future);
      late final SaleReturnRecord record;
      if (_isVoidMode) {
        record = await repo.voidSale(
          session: widget.session,
          input: SaleVoidInput(
            idempotencyKey: _idempKey,
            saleId: widget.sale.id,
            reason: reason,
            refundMethod: _refundMethod,
            supervisorOverrideUserId: supervisorId,
          ),
        );
      } else {
        final returnLines = <SaleReturnLineInput>[];
        for (final item in widget.sale.items) {
          if (item.returnableQtyScaled <= 0) continue;
          final raw = _qtyCtrls[item.id]?.text.trim() ?? '0';
          final scaled = raw.isEmpty
              ? 0
              : UnitConversionCalculator.parseQtyToScaled(raw);
          if (scaled > 0) {
            returnLines.add(
              SaleReturnLineInput(
                saleItemId: item.id,
                qtyScaled: scaled,
                restockCondition:
                    _conditions[item.id] ?? ReturnRestockCondition.restock,
              ),
            );
          }
        }
        if (returnLines.isEmpty) {
          setState(() {
            _submitting = false;
            _error = 'Enter return quantity > 0 for at least one item.';
          });
          return;
        }
        record = await repo.processSaleReturn(
          session: widget.session,
          input: SaleReturnInput(
            idempotencyKey: _idempKey,
            saleId: widget.sale.id,
            items: returnLines,
            refundMethod: _refundMethod,
            reason: reason,
            supervisorOverrideUserId: supervisorId,
          ),
        );
      }

      if (widget.modalCtx.mounted) {
        Navigator.of(widget.modalCtx).pop(record);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final curr = RegionalCurrency.fromCode(
      widget.session.business.currencyCode,
    );
    final hasPriorReturns = widget.sale.items.any(
      (i) => i.returnedQtyScaled > 0,
    );
    final needsOverride = !widget.session.hasPermission(
      HishabPermission.posSaleReturnVoid,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (needsOverride) ...[
          const HishabStatusBadge(
            label: 'Cashier session: Supervisor PIN override will be requested',
            tone: HishabStatusTone.warning,
            icon: LucideIcons.shieldAlert,
          ),
          const SizedBox(height: HishabSpacing.sm),
        ],
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            const ButtonSegment<bool>(
              value: false,
              label: Text('Partial / Full Return'),
              icon: Icon(LucideIcons.rotateCcw, size: 16),
            ),
            ButtonSegment<bool>(
              value: true,
              enabled: !hasPriorReturns,
              label: const Text('Void Entire Sale'),
              icon: const Icon(LucideIcons.ban, size: 16),
            ),
          ],
          selected: <bool>{_isVoidMode},
          onSelectionChanged: (sel) => setState(() => _isVoidMode = sel.first),
        ),
        if (_error != null) ...[
          const SizedBox(height: HishabSpacing.sm),
          Text(
            _error!,
            style: HishabTypography.bodyCompact.copyWith(color: colors.error),
          ),
        ],
        const SizedBox(height: HishabSpacing.md),
        if (!_isVoidMode) ...[
          Text('Select Return Quantities', style: HishabTypography.bodyStrong),
          const SizedBox(height: HishabSpacing.xs),
          for (final item in widget.sale.items)
            if (item.returnableQtyScaled > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: HishabSpacing.xs),
                child: Container(
                  padding: const EdgeInsets.all(HishabSpacing.xs),
                  decoration: BoxDecoration(
                    border: Border.all(color: colors.borderSubtle),
                    borderRadius: BorderRadius.circular(HishabRadius.sm),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.productNameSnapshot,
                              style: HishabTypography.bodyStrong,
                            ),
                            Text(
                              'Returnable: ${UnitConversionCalculator.formatScaledQty(item.returnableQtyScaled)} ${item.unitSymbolSnapshot} · Total ${curr.symbol}${(item.lineTotalPaisa / 100.0).toStringAsFixed(2)}',
                              style: HishabTypography.captionMeta,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: HishabSpacing.xs),
                      SizedBox(
                        width: 82,
                        child: HishabTextField(
                          label: 'Qty',
                          controller: _qtyCtrls[item.id],
                          tabularNumbers: true,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                        ),
                      ),
                      if (!item.isManualItem) ...[
                        const SizedBox(width: HishabSpacing.xs),
                        SizedBox(
                          width: 150,
                          child: HishabDropdownField<ReturnRestockCondition>(
                            label: 'Condition',
                            value:
                                _conditions[item.id] ??
                                ReturnRestockCondition.restock,
                            items: const [
                              DropdownMenuItem(
                                value: ReturnRestockCondition.restock,
                                child: Text('Restock'),
                              ),
                              DropdownMenuItem(
                                value: ReturnRestockCondition.damaged,
                                child: Text('Damaged'),
                              ),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _conditions[item.id] = v);
                              }
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          const SizedBox(height: HishabSpacing.sm),
        ] else
          Container(
            padding: const EdgeInsets.all(HishabSpacing.sm),
            decoration: BoxDecoration(
              color: colors.errorTint,
              borderRadius: BorderRadius.circular(HishabRadius.sm),
              border: Border.all(color: colors.error),
            ),
            child: Text(
              'Voiding restores all tracked inventory, reverses any customer Due (Baki) balance, and logs an immutable audit entry.',
              style: HishabTypography.bodyCompact.copyWith(color: colors.error),
            ),
          ),
        const SizedBox(height: HishabSpacing.sm),
        HishabDropdownField<String>(
          label: 'Refund / Settlement Method',
          value: _refundMethod,
          items: [
            const DropdownMenuItem(value: 'cash', child: Text('Cash Refund')),
            const DropdownMenuItem(value: 'bkash', child: Text('bKash Refund')),
            const DropdownMenuItem(value: 'nagad', child: Text('Nagad Refund')),
            const DropdownMenuItem(
              value: 'rocket',
              child: Text('Rocket Refund'),
            ),
            const DropdownMenuItem(value: 'card', child: Text('Card Refund')),
            if (widget.sale.customerId != null)
              const DropdownMenuItem(
                value: 'customer_due_credit',
                child: Text('Credit to Customer Due (Baki)'),
              ),
          ],
          onChanged: (v) {
            if (v != null) setState(() => _refundMethod = v);
          },
        ),
        const SizedBox(height: HishabSpacing.sm),
        HishabTextField(
          label: 'Mandatory Audit Reason',
          hintText: 'e.g. Damaged pack returned, customer exchange, wrong scan',
          controller: _reasonCtrl,
        ),
        const SizedBox(height: HishabSpacing.lg),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            HishabSecondaryButton(
              label: 'Cancel',
              onPressed: _submitting
                  ? null
                  : () => Navigator.of(widget.modalCtx).pop(),
            ),
            const SizedBox(width: HishabSpacing.xs),
            if (_isVoidMode)
              HishabDangerButton(
                label: 'Confirm Void',
                icon: LucideIcons.ban,
                isLoading: _submitting,
                onPressed: _submit,
              )
            else
              HishabPrimaryButton(
                label: 'Confirm Return',
                icon: LucideIcons.rotateCcw,
                isLoading: _submitting,
                onPressed: _submit,
              ),
          ],
        ),
      ],
    );
  }
}
