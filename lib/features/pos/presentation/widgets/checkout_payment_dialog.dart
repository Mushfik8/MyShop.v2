import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/catalog_inventory_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/rbac_permissions.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../auth/presentation/supervisor_override_dialog.dart';
import 'customer_due_sheet.dart';
import 'touch_numpad_dialog.dart';

class CheckoutSubmissionOutcome {
  const CheckoutSubmissionOutcome({
    this.saleResult,
    this.parkedRequested = false,
  });

  final SaleCheckoutResult? saleResult;
  final bool parkedRequested;
}

Future<CheckoutSubmissionOutcome?> showCheckoutPaymentDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required List<CartLineDraft> lines,
  required PosPricingBreakdown pricing,
  required CustomerEntity? selectedCustomer,
  required List<CustomerEntity> customers,
  required String idempotencyKey,
  required Future<SaleCheckoutResult> Function({
    required List<SalePaymentInput> payments,
    required bool allowPartialDue,
    required CustomerEntity? customer,
    required String? notes,
    required String? supervisorOverrideUserId,
    required String? supervisorOverrideReason,
  })
  onSubmit,
}) {
  return showHishabAdaptiveSheetOrDialog<CheckoutSubmissionOutcome>(
    context: context,
    title: 'Complete Payment',
    subtitle:
        'Total Payable: ${RegionalCurrency.fromCode(session.business.currencyCode).symbol}${(pricing.grandTotalPaisa / 100.0).toStringAsFixed(2)}',
    desktopMaxWidth: 620,
    bodyBuilder: (modalCtx) => _CheckoutPaymentBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      lines: lines,
      pricing: pricing,
      initialCustomer: selectedCustomer,
      initialCustomers: customers,
      onSubmit: onSubmit,
    ),
  );
}

class _PaymentRowDraft {
  _PaymentRowDraft({
    required this.method,
    required this.amountCtrl,
    required this.refCtrl,
  });

  PosPaymentMethod method;
  final TextEditingController amountCtrl;
  final TextEditingController refCtrl;

  void dispose() {
    amountCtrl.dispose();
    refCtrl.dispose();
  }
}

class _CheckoutPaymentBody extends StatefulWidget {
  const _CheckoutPaymentBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    required this.lines,
    required this.pricing,
    required this.initialCustomer,
    required this.initialCustomers,
    required this.onSubmit,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final List<CartLineDraft> lines;
  final PosPricingBreakdown pricing;
  final CustomerEntity? initialCustomer;
  final List<CustomerEntity> initialCustomers;
  final Future<SaleCheckoutResult> Function({
    required List<SalePaymentInput> payments,
    required bool allowPartialDue,
    required CustomerEntity? customer,
    required String? notes,
    required String? supervisorOverrideUserId,
    required String? supervisorOverrideReason,
  })
  onSubmit;

  @override
  State<_CheckoutPaymentBody> createState() => _CheckoutPaymentBodyState();
}

class _CheckoutPaymentBodyState extends State<_CheckoutPaymentBody> {
  late final List<CustomerEntity> _customers = List<CustomerEntity>.from(
    widget.initialCustomers,
  );
  late CustomerEntity? _selectedCustomer = widget.initialCustomer;
  late final List<_PaymentRowDraft> _rows = <_PaymentRowDraft>[
    _PaymentRowDraft(
      method: PosPaymentMethod.cash,
      amountCtrl: TextEditingController(
        text: (widget.pricing.grandTotalPaisa / 100.0).toStringAsFixed(2),
      ),
      refCtrl: TextEditingController(),
    ),
  ];
  final _notesCtrl = TextEditingController();
  bool _allowPartialDue = false;
  bool _submitting = false;
  String? _error;
  bool _canParkOnError = false;
  String? _neededOverridePerm;

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    _notesCtrl.dispose();
    super.dispose();
  }

  int get _cashTenderedPaisa {
    var sum = 0;
    for (final r in _rows) {
      if (r.method == PosPaymentMethod.cash) {
        sum += UnitConversionCalculator.parseMoneyToPaisa(r.amountCtrl.text);
      }
    }
    return sum;
  }

  int get _nonCashPaisa {
    var sum = 0;
    for (final r in _rows) {
      if (r.method.isImmediateTender && r.method != PosPaymentMethod.cash) {
        sum += UnitConversionCalculator.parseMoneyToPaisa(r.amountCtrl.text);
      }
    }
    return sum;
  }

  void _setSingleTender(PosPaymentMethod method) {
    setState(() {
      for (var i = 1; i < _rows.length; i++) {
        _rows[i].dispose();
      }
      _rows.removeRange(1, _rows.length);
      _rows.first.method = method;
      if (method == PosPaymentMethod.customerDue) {
        _allowPartialDue = true;
        _rows.first.amountCtrl.text = '0.00';
      } else {
        _allowPartialDue = false;
        _rows.first.amountCtrl.text = (widget.pricing.grandTotalPaisa / 100.0)
            .toStringAsFixed(2);
      }
      _error = null;
    });
  }

  void _addSplitRow() {
    final total = widget.pricing.grandTotalPaisa;
    final currentSum = _cashTenderedPaisa + _nonCashPaisa;
    final rem = (total - currentSum).clamp(0, total);
    final usedMethods = _rows.map((r) => r.method).toSet();
    final nextMethod =
        [
          PosPaymentMethod.bkash,
          PosPaymentMethod.nagad,
          PosPaymentMethod.rocket,
          PosPaymentMethod.card,
          PosPaymentMethod.cash,
        ].firstWhere(
          (m) => !usedMethods.contains(m),
          orElse: () => PosPaymentMethod.bkash,
        );

    setState(() {
      _rows.add(
        _PaymentRowDraft(
          method: nextMethod,
          amountCtrl: TextEditingController(
            text: (rem / 100.0).toStringAsFixed(2),
          ),
          refCtrl: TextEditingController(),
        ),
      );
    });
  }

  Future<void> _submit({String? supervisorId, String? supervisorReason}) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
      _canParkOnError = false;
      _neededOverridePerm = null;
    });

    try {
      final payments = _rows
          .where((r) => r.method != PosPaymentMethod.customerDue)
          .map(
            (r) => SalePaymentInput(
              method: r.method,
              amountPaisa: UnitConversionCalculator.parseMoneyToPaisa(
                r.amountCtrl.text,
              ),
              transactionRef: r.refCtrl.text,
            ),
          )
          .where((p) => p.amountPaisa > 0)
          .toList();

      final result = await widget.onSubmit(
        payments: payments,
        allowPartialDue: _allowPartialDue,
        customer: _selectedCustomer,
        notes: _notesCtrl.text,
        supervisorOverrideUserId: supervisorId,
        supervisorOverrideReason: supervisorReason,
      );
      if (widget.modalCtx.mounted) {
        Navigator.of(widget.modalCtx)
            .pop(CheckoutSubmissionOutcome(saleResult: result));
      }
    } on DiscountCapExceededException catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
          _neededOverridePerm = HishabPermission.posDiscountApply;
        });
      }
    } on CreditLimitExceededException catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
          _neededOverridePerm = HishabPermission.customerLedgerAdjust;
        });
      }
    } on PermissionDeniedException catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message ?? e.toString();
          _neededOverridePerm = e.permissionKey;
        });
      }
    } on PosStockPolicyException catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
          _canParkOnError = e.canParkCart;
        });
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

  Future<void> _requestOverrideAndRetry() async {
    final perm = _neededOverridePerm ?? HishabPermission.posDiscountApply;
    final sup = await showSupervisorOverrideDialog(
      context: context,
      ref: widget.ref,
      currentSession: widget.session,
      requiredPermission: perm,
      actionTitle: 'Authorize POS Checkout Exception',
    );
    if (sup != null && mounted) {
      await _submit(
        supervisorId: sup.id,
        supervisorReason: 'POS supervisor override approved',
      );
    }
  }

  Future<void> _quickAddCustomer() async {
    final created = await showCustomerEditorDialog(
      context: context,
      ref: widget.ref,
      session: widget.session,
    );
    if (created != null && mounted) {
      setState(() {
        _customers.add(created);
        _selectedCustomer = created;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.hishabColors;
    final curr = RegionalCurrency.fromCode(
      widget.session.business.currencyCode,
    );
    final total = widget.pricing.grandTotalPaisa;
    final remAfterNonCash = total - _nonCashPaisa;
    final cashApplied = _cashTenderedPaisa >= remAfterNonCash
        ? (remAfterNonCash > 0 ? remAfterNonCash : 0)
        : _cashTenderedPaisa;
    final paidImmediate = _nonCashPaisa + cashApplied;
    final change = _cashTenderedPaisa > remAfterNonCash && remAfterNonCash >= 0
        ? _cashTenderedPaisa - remAfterNonCash
        : 0;
    final remainingShortfall = total - paidImmediate;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Customer selector & quick add
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String?>(
                initialValue: _selectedCustomer?.id,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Customer',
                  isDense: true,
                ),
                items: <DropdownMenuItem<String?>>[
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Walk-in Customer'),
                  ),
                  for (final c in _customers)
                    DropdownMenuItem<String?>(
                      value: c.id,
                      child: Text(
                        '${c.name}${c.phone != null ? ' (${c.phone})' : ''}'
                        '${c.currentBalancePaisa > 0 ? ' · Due ${curr.symbol}${(c.currentBalancePaisa / 100.0).toStringAsFixed(0)}' : ''}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) {
                  setState(() {
                    _selectedCustomer = id == null
                        ? null
                        : _customers.where((c) => c.id == id).firstOrNull;
                  });
                },
              ),
            ),
            if (widget.session.hasPermission(
              HishabPermission.customerViewCreate,
            )) ...[
              const SizedBox(width: HishabSpacing.xs),
              HishabSecondaryButton(
                label: 'New',
                icon: LucideIcons.userPlus,
                compact: true,
                onPressed: _quickAddCustomer,
              ),
            ],
          ],
        ),
        const SizedBox(height: HishabSpacing.sm),

        // Single-tap quick method chips
        Wrap(
          spacing: HishabSpacing.xs,
          runSpacing: HishabSpacing.xs,
          children: [
            for (final method in const [
              PosPaymentMethod.cash,
              PosPaymentMethod.bkash,
              PosPaymentMethod.nagad,
              PosPaymentMethod.rocket,
              PosPaymentMethod.card,
              PosPaymentMethod.customerDue,
            ])
              ActionChip(
                label: Text(method.displayName),
                onPressed: () => _setSingleTender(method),
              ),
          ],
        ),
        const SizedBox(height: HishabSpacing.xs),

        // Quick BD Cash notes when first row is Cash
        if (_rows.length == 1 && _rows.first.method == PosPaymentMethod.cash)
          Wrap(
            spacing: HishabSpacing.xs,
            runSpacing: HishabSpacing.xs,
            children: [
              ActionChip(
                label: Text(
                  'Exact ${curr.symbol}${(total / 100.0).toStringAsFixed(2)}',
                ),
                onPressed: () => setState(() {
                  _rows.first.amountCtrl.text = (total / 100.0).toStringAsFixed(
                    2,
                  );
                }),
              ),
              for (final note in const [100, 500, 1000, 2000])
                ActionChip(
                  label: Text('${curr.symbol}$note'),
                  onPressed: () => setState(() {
                    _rows.first.amountCtrl.text = note.toString();
                  }),
                ),
            ],
          ),

        const SizedBox(height: HishabSpacing.sm),
        for (var i = 0; i < _rows.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: HishabSpacing.xs),
            child: Container(
              padding: const EdgeInsets.all(HishabSpacing.xs),
              decoration: BoxDecoration(
                border: Border.all(color: colors.borderSubtle),
                borderRadius: BorderRadius.circular(HishabRadius.sm),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    flex: 2,
                    child: HishabDropdownField<PosPaymentMethod>(
                      label: 'Method #${i + 1}',
                      value: _rows[i].method,
                      items: PosPaymentMethod.values
                          .where((m) => m != PosPaymentMethod.customerDue)
                          .map(
                            (m) => DropdownMenuItem(
                              value: m,
                              child: Text(m.displayName),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _rows[i].method = v);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: HishabSpacing.xs),
                  Expanded(
                    flex: 2,
                    child: HishabCurrencyField(
                      label: 'Amount (${curr.symbol})',
                      controller: _rows[i].amountCtrl,
                      onChanged: (_) => setState(() {}),
                      suffixIcon: IconButton(
                        icon: const Icon(LucideIcons.grid2x2, size: 16),
                        tooltip: 'Touch Numpad',
                        onPressed: () async {
                          final val = await showTouchNumpadModal(
                            context: context,
                            title: '${_rows[i].method.displayName} Amount',
                            initialValue: _rows[i].amountCtrl.text,
                            unitSuffix: curr.symbol,
                          );
                          if (val != null && mounted) {
                            setState(() => _rows[i].amountCtrl.text = val);
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: HishabSpacing.xs),
                  Expanded(
                    flex: 2,
                    child: HishabTextField(
                      label: 'Ref / TrxID',
                      hintText: _rows[i].method.isMfs ? 'TRX ID' : 'Optional',
                      controller: _rows[i].refCtrl,
                    ),
                  ),
                  if (_rows.length > 1) ...[
                    const SizedBox(width: HishabSpacing.xxs),
                    HishabIconButton(
                      icon: LucideIcons.trash2,
                      tooltip: 'Remove tender',
                      onPressed: () {
                        setState(() {
                          _rows[i].dispose();
                          _rows.removeAt(i);
                        });
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),

        Align(
          alignment: Alignment.centerLeft,
          child: HishabGhostButton(
            label: 'Add Split Tender (Cash + bKash / Nagad / Rocket / Card)',
            icon: LucideIcons.split,
            compact: true,
            onPressed: _addSplitRow,
          ),
        ),

        SwitchListTile.adaptive(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Record remaining unpaid balance as Customer Due (Baki)',
          ),
          value: _allowPartialDue,
          onChanged: (v) => setState(() => _allowPartialDue = v),
        ),

        HishabTextField(
          label: 'Invoice Note (Optional)',
          controller: _notesCtrl,
        ),
        const SizedBox(height: HishabSpacing.sm),

        // Reconciliation box
        Container(
          padding: const EdgeInsets.all(HishabSpacing.sm),
          decoration: BoxDecoration(
            color: colors.canvas,
            borderRadius: BorderRadius.circular(HishabRadius.sm),
            border: Border.all(color: colors.borderSubtle),
          ),
          child: Column(
            children: [
              _summaryLine(
                'Invoice Total',
                '${curr.symbol}${(total / 100.0).toStringAsFixed(2)}',
                colors.textDark,
              ),
              _summaryLine(
                'Immediate Payment Applied',
                '${curr.symbol}${(paidImmediate / 100.0).toStringAsFixed(2)}',
                colors.primary,
              ),
              if (change > 0)
                _summaryLine(
                  'Change Returned',
                  '${curr.symbol}${(change / 100.0).toStringAsFixed(2)}',
                  colors.success,
                ),
              if (remainingShortfall > 0)
                _summaryLine(
                  _allowPartialDue
                      ? 'Customer Due (Baki)'
                      : 'Payment Shortfall',
                  '${curr.symbol}${(remainingShortfall / 100.0).toStringAsFixed(2)}',
                  _allowPartialDue ? colors.warningText : colors.error,
                ),
            ],
          ),
        ),

        if (_error != null) ...[
          const SizedBox(height: HishabSpacing.sm),
          Container(
            padding: const EdgeInsets.all(HishabSpacing.sm),
            decoration: BoxDecoration(
              color: colors.errorTint,
              borderRadius: BorderRadius.circular(HishabRadius.sm),
              border: Border.all(color: colors.error),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _error!,
                  style: HishabTypography.bodyCompact.copyWith(
                    color: colors.error,
                  ),
                ),
                if (_neededOverridePerm != null) ...[
                  const SizedBox(height: HishabSpacing.xs),
                  HishabSecondaryButton(
                    label: 'Authorize with Supervisor PIN',
                    icon: LucideIcons.shieldCheck,
                    compact: true,
                    onPressed: _requestOverrideAndRetry,
                  ),
                ],
                if (_canParkOnError) ...[
                  const SizedBox(height: HishabSpacing.xs),
                  HishabSecondaryButton(
                    label: 'Hold / Park Cart Instead',
                    icon: LucideIcons.pause,
                    compact: true,
                    onPressed: () => Navigator.of(widget.modalCtx).pop(
                      const CheckoutSubmissionOutcome(parkedRequested: true),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],

        const SizedBox(height: HishabSpacing.md),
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
            HishabPrimaryButton(
              label: 'Confirm Sale',
              icon: LucideIcons.circleCheck,
              isLoading: _submitting,
              onPressed: () => _submit(),
            ),
          ],
        ),
      ],
    );
  }

  Widget _summaryLine(String label, String amount, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: HishabTypography.bodyCompact),
          Text(
            amount,
            style: HishabTypography.numericCell.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}
