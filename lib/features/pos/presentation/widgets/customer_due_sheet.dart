import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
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

Future<CustomerEntity?> showCustomerEditorDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  CustomerEntity? existing,
}) {
  return showHishabAdaptiveSheetOrDialog<CustomerEntity>(
    context: context,
    title: existing == null ? 'Add Customer' : 'Edit ${existing.name}',
    subtitle: 'Saved locally with Due (Baki) credit limit & immutable ledger.',
    desktopMaxWidth: 480,
    bodyBuilder: (modalCtx) => _CustomerEditorBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      existing: existing,
    ),
  );
}

class _CustomerEditorBody extends StatefulWidget {
  const _CustomerEditorBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    this.existing,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final CustomerEntity? existing;

  @override
  State<_CustomerEditorBody> createState() => _CustomerEditorBodyState();
}

class _CustomerEditorBodyState extends State<_CustomerEditorBody> {
  final _formKey = GlobalKey<FormState>();
  late final _nameCtrl = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final _phoneCtrl = TextEditingController(
    text: widget.existing?.phone ?? '',
  );
  late final _addressCtrl = TextEditingController(
    text: widget.existing?.address ?? '',
  );
  late final _limitCtrl = TextEditingController(
    text: widget.existing != null && widget.existing!.creditLimitPaisa > 0
        ? (widget.existing!.creditLimitPaisa / 100.0).toStringAsFixed(0)
        : '0',
  );
  final _openingDueCtrl = TextEditingController(text: '0');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _limitCtrl.dispose();
    _openingDueCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = await widget.ref.read(posRepositoryProvider.future);
      final saved = await repo.upsertCustomer(
        session: widget.session,
        existingId: widget.existing?.id,
        name: _nameCtrl.text,
        phone: _phoneCtrl.text,
        address: _addressCtrl.text,
        creditLimitPaisa: UnitConversionCalculator.parseMoneyToPaisa(
          _limitCtrl.text,
        ),
        openingDuePaisa: widget.existing == null
            ? UnitConversionCalculator.parseMoneyToPaisa(_openingDueCtrl.text)
            : 0,
      );
      if (widget.modalCtx.mounted) {
        Navigator.of(widget.modalCtx).pop(saved);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final curr = RegionalCurrency.fromCode(
      widget.session.business.currencyCode,
    );
    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[
            HishabErrorState(title: 'Save Failed', message: _error!),
            const SizedBox(height: HishabSpacing.sm),
          ],
          HishabTextField(
            label: 'Customer Name',
            controller: _nameCtrl,
            prefixIcon: LucideIcons.user,
            validator: HishabValidators.requiredText(
              'Customer name is required',
            ),
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Phone (Optional)',
            hintText: '01XXXXXXXXX',
            controller: _phoneCtrl,
            prefixIcon: LucideIcons.phone,
            keyboardType: TextInputType.phone,
            tabularNumbers: true,
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Address (Optional)',
            controller: _addressCtrl,
            prefixIcon: LucideIcons.mapPin,
          ),
          const SizedBox(height: HishabSpacing.sm),
          Row(
            children: [
              Expanded(
                child: HishabCurrencyField(
                  label: 'Credit Limit (${curr.symbol}, 0 = no cap)',
                  controller: _limitCtrl,
                ),
              ),
              if (widget.existing == null) ...[
                const SizedBox(width: HishabSpacing.sm),
                Expanded(
                  child: HishabCurrencyField(
                    label: 'Opening Due (${curr.symbol})',
                    controller: _openingDueCtrl,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: HishabSpacing.lg),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              HishabSecondaryButton(
                label: 'Cancel',
                onPressed: _saving
                    ? null
                    : () => Navigator.of(widget.modalCtx).pop(),
              ),
              const SizedBox(width: HishabSpacing.xs),
              HishabPrimaryButton(
                label: 'Save Customer',
                icon: LucideIcons.check,
                isLoading: _saving,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shows Customer Due (*Baki*) ledger history and lets authorized staff
/// record a due collection payment with optional PDF receipt download.
Future<bool?> showCustomerLedgerDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required CustomerEntity customer,
}) {
  return showHishabAdaptiveSheetOrDialog<bool>(
    context: context,
    title: '${customer.name} · Due (Baki) Ledger',
    subtitle: customer.phone ?? 'Customer Receivable Account',
    desktopMaxWidth: 620,
    bodyBuilder: (modalCtx) => _CustomerLedgerBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      initialCustomer: customer,
    ),
  );
}

class _CustomerLedgerBody extends StatefulWidget {
  const _CustomerLedgerBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    required this.initialCustomer,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final CustomerEntity initialCustomer;

  @override
  State<_CustomerLedgerBody> createState() => _CustomerLedgerBodyState();
}

class _CustomerLedgerBodyState extends State<_CustomerLedgerBody> {
  late CustomerEntity _customer = widget.initialCustomer;
  List<CustomerLedgerEntryEntity> _entries = const [];
  bool _loading = true;
  bool _collecting = false;
  bool _changed = false;
  String? _error;

  final _amountCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  PosPaymentMethod _method = PosPaymentMethod.cash;
  String _idempKey = const Uuid().v7();
  final _adjAmtCtrl = TextEditingController();
  final _adjReasonCtrl = TextEditingController();
  bool _adjIncreaseDue = false;
  bool _adjusting = false;
  bool _showAdjustBox = false;
  String _adjIdempKey = const Uuid().v7();

  @override
  void initState() {
    super.initState();
    if (_customer.currentBalancePaisa > 0) {
      _amountCtrl.text = (_customer.currentBalancePaisa / 100.0)
          .toStringAsFixed(2);
    }
    Future<void>.microtask(_load);
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _notesCtrl.dispose();
    _adjAmtCtrl.dispose();
    _adjReasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final repo = await widget.ref.read(posRepositoryProvider.future);
      final custs = await repo.listCustomers(session: widget.session);
      final fresh = custs.firstWhere(
        (c) => c.id == _customer.id,
        orElse: () => _customer,
      );
      final ledger = await repo.listCustomerLedger(
        session: widget.session,
        customerId: _customer.id,
      );
      if (mounted) {
        setState(() {
          _customer = fresh;
          _entries = ledger;
          _loading = false;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _collectPayment() async {
    final amountPaisa = UnitConversionCalculator.parseMoneyToPaisa(
      _amountCtrl.text,
    );
    if (amountPaisa <= 0) {
      setState(() => _error = 'Enter a collection amount greater than 0.');
      return;
    }
    setState(() {
      _collecting = true;
      _error = null;
    });
    try {
      final repo = await widget.ref.read(posRepositoryProvider.future);
      final entry = await repo.collectCustomerDue(
        session: widget.session,
        customerId: _customer.id,
        amountPaisa: amountPaisa,
        method: _method,
        notes: _notesCtrl.text,
        idempotencyKey: _idempKey,
      );
      _changed = true;
      _idempKey = const Uuid().v7();
      _notesCtrl.clear();
      await _load();
      if (_customer.currentBalancePaisa > 0) {
        _amountCtrl.text = (_customer.currentBalancePaisa / 100.0)
            .toStringAsFixed(2);
      } else {
        _amountCtrl.clear();
      }
      if (mounted) {
        setState(() => _collecting = false);
        showHishabSnackBar(
          context,
          message:
              'Collected ${RegionalCurrency.fromCode(widget.session.business.currencyCode).symbol}${(amountPaisa / 100.0).toStringAsFixed(2)}. New balance: ${(entry.balanceAfterPaisa / 100.0).toStringAsFixed(2)}',
        );
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _collecting = false;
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
    final canCollect = widget.session.hasPermission(
      HishabPermission.customerDueCollect,
    );
    final canAdjust = widget.session.hasPermission(
      HishabPermission.customerLedgerAdjust,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(HishabSpacing.sm),
          decoration: BoxDecoration(
            color: _customer.currentBalancePaisa > 0
                ? colors.warningTint
                : colors.successTint,
            borderRadius: BorderRadius.circular(HishabRadius.sm),
            border: Border.all(
              color: _customer.currentBalancePaisa > 0
                  ? colors.warning
                  : colors.success,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Current Due (Baki)',
                    style: HishabTypography.captionMeta,
                  ),
                  Text(
                    '${curr.symbol}${(_customer.currentBalancePaisa / 100.0).toStringAsFixed(2)}',
                    style: HishabTypography.displayTotal.copyWith(
                      color: _customer.currentBalancePaisa > 0
                          ? colors.warningText
                          : colors.success,
                    ),
                  ),
                ],
              ),
              if (_customer.creditLimitPaisa > 0)
                HishabStatusBadge(
                  label:
                      'Limit ${curr.symbol}${(_customer.creditLimitPaisa / 100.0).toStringAsFixed(0)}',
                ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: HishabSpacing.sm),
          Text(
            _error!,
            style: HishabTypography.bodyCompact.copyWith(color: colors.error),
          ),
        ],
        if (canCollect) ...[
          const SizedBox(height: HishabSpacing.md),
          Text('Collect Due Payment', style: HishabTypography.bodyStrong),
          const SizedBox(height: HishabSpacing.xs),
          Wrap(
            spacing: HishabSpacing.sm,
            runSpacing: HishabSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              SizedBox(
                width: 150,
                child: HishabCurrencyField(
                  label: 'Amount (${curr.symbol})',
                  controller: _amountCtrl,
                ),
              ),
              SizedBox(
                width: 160,
                child: HishabDropdownField<PosPaymentMethod>(
                  label: 'Method',
                  value: _method,
                  items: PosPaymentMethod.values
                      .where((m) => m.isImmediateTender)
                      .map(
                        (m) => DropdownMenuItem(
                          value: m,
                          child: Text(m.displayName),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _method = v);
                  },
                ),
              ),
              SizedBox(
                width: 180,
                child: HishabTextField(
                  label: 'Note / Ref',
                  controller: _notesCtrl,
                ),
              ),
              HishabPrimaryButton(
                label: 'Collect',
                icon: LucideIcons.circleCheck,
                isLoading: _collecting,
                onPressed: _collectPayment,
              ),
            ],
          ),
        ],
        if (canAdjust) ...[
          const SizedBox(height: HishabSpacing.sm),
          Row(
            children: [
              TextButton.icon(
                onPressed: () =>
                    setState(() => _showAdjustBox = !_showAdjustBox),
                icon: Icon(
                  _showAdjustBox
                      ? LucideIcons.chevronUp
                      : LucideIcons.slidersHorizontal,
                  size: 16,
                ),
                label: Text(
                  _showAdjustBox
                      ? 'Hide Manual Ledger Adjustment'
                      : 'Manual Ledger Adjustment (Write-off / Correction)',
                ),
              ),
            ],
          ),
          if (_showAdjustBox) ...[
            const SizedBox(height: HishabSpacing.xs),
            Wrap(
              spacing: HishabSpacing.sm,
              runSpacing: HishabSpacing.sm,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                SizedBox(
                  width: 230,
                  child: HishabDropdownField<bool>(
                    label: 'Adjustment Direction',
                    value: _adjIncreaseDue,
                    items: const [
                      DropdownMenuItem(
                        value: false,
                        child: Text('Reduce Due (Credit / Write-off)'),
                      ),
                      DropdownMenuItem(
                        value: true,
                        child: Text('Increase Due (Debit / Charge)'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _adjIncreaseDue = v);
                    },
                  ),
                ),
                SizedBox(
                  width: 140,
                  child: HishabCurrencyField(
                    label: 'Amount (${curr.symbol})',
                    controller: _adjAmtCtrl,
                  ),
                ),
                SizedBox(
                  width: 180,
                  child: HishabTextField(
                    label: 'Reason (Required)',
                    controller: _adjReasonCtrl,
                  ),
                ),
                HishabSecondaryButton(
                  label: 'Post Adjustment',
                  isLoading: _adjusting,
                  onPressed: () async {
                    final amt = UnitConversionCalculator.parseMoneyToPaisa(
                      _adjAmtCtrl.text,
                    );
                    if (amt <= 0 || _adjReasonCtrl.text.trim().isEmpty) {
                      setState(
                        () => _error =
                            'Enter positive amount and adjustment reason.',
                      );
                      return;
                    }
                    setState(() {
                      _adjusting = true;
                      _error = null;
                    });
                    try {
                      final repo = await widget.ref.read(
                        posRepositoryProvider.future,
                      );
                      await repo.adjustCustomerLedger(
                        session: widget.session,
                        customerId: _customer.id,
                        deltaPaisa: _adjIncreaseDue ? amt : -amt,
                        reason: _adjReasonCtrl.text,
                        idempotencyKey: _adjIdempKey,
                      );
                      _changed = true;
                      _adjIdempKey = const Uuid().v7();
                      _adjAmtCtrl.clear();
                      _adjReasonCtrl.clear();
                      await _load();
                      if (mounted) {
                        setState(() {
                          _adjusting = false;
                          _showAdjustBox = false;
                        });
                      }
                    } on Object catch (e) {
                      if (mounted) {
                        setState(() {
                          _adjusting = false;
                          _error = e.toString();
                        });
                      }
                    }
                  },
                ),
              ],
            ),
          ],
        ],
        const SizedBox(height: HishabSpacing.md),
        Text('Ledger Entries', style: HishabTypography.bodyStrong),
        const SizedBox(height: HishabSpacing.xs),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(HishabSpacing.md),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_entries.isEmpty)
          Text(
            'No due or collection entries recorded yet.',
            style: HishabTypography.captionMeta,
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _entries.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, idx) {
                final e = _entries[idx];
                final dt = DateFormat('dd MMM, hh:mm a').format(
                  DateTime.fromMillisecondsSinceEpoch(
                    e.createdAtMs,
                    isUtc: true,
                  ).toLocal(),
                );
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${e.entryType.displayName}${e.notes != null ? ' · ${e.notes}' : ''}',
                    style: HishabTypography.bodyCompact.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    '$dt · Bal: ${curr.symbol}${(e.balanceAfterPaisa / 100.0).toStringAsFixed(2)}',
                  ),
                  trailing: Text(
                    '${e.amountPaisa >= 0 ? '+' : '-'}${curr.symbol}${(e.amountPaisa.abs() / 100.0).toStringAsFixed(2)}',
                    style: HishabTypography.numericCell.copyWith(
                      color: e.amountPaisa > 0 ? colors.error : colors.success,
                    ),
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: HishabSpacing.md),
        Align(
          alignment: Alignment.centerRight,
          child: HishabSecondaryButton(
            label: 'Done',
            onPressed: () => Navigator.of(widget.modalCtx).pop(_changed),
          ),
        ),
      ],
    );
  }
}
