import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/finance_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/rbac_permissions.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../../core/state/app_database_provider.dart';

Future<SupplierEntity?> showSupplierEditorDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  SupplierEntity? existing,
}) {
  return showHishabAdaptiveSheetOrDialog<SupplierEntity>(
    context: context,
    title: existing == null ? 'Add Supplier' : 'Edit ${existing.name}',
    subtitle: 'Supplier profile & opening payable ledger.',
    desktopMaxWidth: 500,
    bodyBuilder: (modalCtx) => _SupplierEditorBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      existing: existing,
    ),
  );
}

class _SupplierEditorBody extends StatefulWidget {
  const _SupplierEditorBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    this.existing,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final SupplierEntity? existing;

  @override
  State<_SupplierEditorBody> createState() => _SupplierEditorBodyState();
}

class _SupplierEditorBodyState extends State<_SupplierEditorBody> {
  final _formKey = GlobalKey<FormState>();
  late final _nameCtrl = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final _contactCtrl = TextEditingController(
    text: widget.existing?.contactPerson ?? '',
  );
  late final _phoneCtrl = TextEditingController(
    text: widget.existing?.phone ?? '',
  );
  late final _addrCtrl = TextEditingController(
    text: widget.existing?.address ?? '',
  );
  late final _taxCtrl = TextEditingController(
    text: widget.existing?.taxId ?? '',
  );
  final _openingCtrl = TextEditingController(text: '0');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _contactCtrl.dispose();
    _phoneCtrl.dispose();
    _addrCtrl.dispose();
    _taxCtrl.dispose();
    _openingCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = await widget.ref.read(
        financePurchasingRepositoryProvider.future,
      );
      final saved = await repo.upsertSupplier(
        session: widget.session,
        existingId: widget.existing?.id,
        name: _nameCtrl.text,
        contactPerson: _contactCtrl.text,
        phone: _phoneCtrl.text,
        address: _addrCtrl.text,
        taxId: _taxCtrl.text,
        openingPayablePaisa: widget.existing == null
            ? DecimalMoneyMath.parseDecimalToPaisa(_openingCtrl.text)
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
            label: 'Supplier / Distributor Name',
            controller: _nameCtrl,
            prefixIcon: LucideIcons.building2,
            validator: HishabValidators.requiredText(
              'Supplier name is required',
            ),
          ),
          const SizedBox(height: HishabSpacing.sm),
          Row(
            children: [
              Expanded(
                child: HishabTextField(
                  label: 'Contact Person',
                  controller: _contactCtrl,
                ),
              ),
              const SizedBox(width: HishabSpacing.sm),
              Expanded(
                child: HishabTextField(
                  label: 'Phone',
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  tabularNumbers: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(label: 'Address (Optional)', controller: _addrCtrl),
          const SizedBox(height: HishabSpacing.sm),
          Row(
            children: [
              Expanded(
                child: HishabTextField(
                  label: 'BIN / Tax ID (Optional)',
                  controller: _taxCtrl,
                ),
              ),
              if (widget.existing == null) ...[
                const SizedBox(width: HishabSpacing.sm),
                Expanded(
                  child: HishabCurrencyField(
                    label: 'Opening Payable (${curr.symbol})',
                    controller: _openingCtrl,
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
                label: 'Save Supplier',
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

Future<bool?> showSupplierLedgerDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required SupplierEntity supplier,
  String? targetPurchaseId,
}) {
  return showHishabAdaptiveSheetOrDialog<bool>(
    context: context,
    title: '${supplier.name} · Payable Ledger',
    subtitle: supplier.phone ?? 'Supplier Payable Account',
    desktopMaxWidth: 640,
    bodyBuilder: (modalCtx) => _SupplierLedgerBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      initialSupplier: supplier,
      targetPurchaseId: targetPurchaseId,
    ),
  );
}

class _SupplierLedgerBody extends StatefulWidget {
  const _SupplierLedgerBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    required this.initialSupplier,
    this.targetPurchaseId,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final SupplierEntity initialSupplier;
  final String? targetPurchaseId;

  @override
  State<_SupplierLedgerBody> createState() => _SupplierLedgerBodyState();
}

class _SupplierLedgerBodyState extends State<_SupplierLedgerBody> {
  late SupplierEntity _supplier = widget.initialSupplier;
  List<SupplierLedgerEntryEntity> _entries = const [];
  bool _loading = true;
  bool _submitting = false;
  bool _changed = false;
  String? _error;

  late final _amountCtrl = TextEditingController(
    text: widget.initialSupplier.currentPayablePaisa > 0
        ? (widget.initialSupplier.currentPayablePaisa / 100.0).toStringAsFixed(
            2,
          )
        : '',
  );
  final _notesCtrl = TextEditingController();
  PosPaymentMethod _method = PosPaymentMethod.cash;
  bool _paidFromCashDrawer = false;
  String _idempKey = const Uuid().v7();

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_load);
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final repo = await widget.ref.read(
        financePurchasingRepositoryProvider.future,
      );
      final sups = await repo.listSuppliers(session: widget.session);
      final fresh = sups.firstWhere(
        (s) => s.id == _supplier.id,
        orElse: () => _supplier,
      );
      final ledger = await repo.listSupplierLedger(
        session: widget.session,
        supplierId: _supplier.id,
      );
      if (mounted) {
        setState(() {
          _supplier = fresh;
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

  Future<void> _paySupplier() async {
    final amountPaisa = DecimalMoneyMath.parseDecimalToPaisa(_amountCtrl.text);
    if (amountPaisa <= 0) {
      setState(() => _error = 'Enter payment amount > 0.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final repo = await widget.ref.read(
        financePurchasingRepositoryProvider.future,
      );
      await repo.recordSupplierPayment(
        session: widget.session,
        idempotencyKey: _idempKey,
        supplierId: _supplier.id,
        purchaseId: widget.targetPurchaseId,
        amountPaisa: amountPaisa,
        method: _method,
        paidFromCashDrawer: _paidFromCashDrawer,
        notes: _notesCtrl.text,
      );
      _changed = true;
      _idempKey = const Uuid().v7();
      _notesCtrl.clear();
      await _load();
      _amountCtrl.text = _supplier.currentPayablePaisa > 0
          ? (_supplier.currentPayablePaisa / 100.0).toStringAsFixed(2)
          : '';
      if (mounted) {
        setState(() => _submitting = false);
        showHishabSnackBar(context, message: 'Supplier payment recorded.');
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
    final canPay = widget.session.hasPermission(
      HishabPermission.supplierManage,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(HishabSpacing.sm),
          decoration: BoxDecoration(
            color: _supplier.currentPayablePaisa > 0
                ? colors.warningTint
                : colors.successTint,
            borderRadius: BorderRadius.circular(HishabRadius.sm),
            border: Border.all(
              color: _supplier.currentPayablePaisa > 0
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
                    'Current Payable Balance',
                    style: HishabTypography.captionMeta,
                  ),
                  Text(
                    DecimalMoneyMath.formatPaisa(
                      _supplier.currentPayablePaisa,
                      symbol: curr.symbol,
                    ),
                    style: HishabTypography.displayTotal.copyWith(
                      color: _supplier.currentPayablePaisa > 0
                          ? colors.warningText
                          : colors.success,
                    ),
                  ),
                ],
              ),
              if (widget.targetPurchaseId != null)
                const HishabStatusBadge(
                  label: 'Paying Specific Invoice',
                  tone: HishabStatusTone.primary,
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
        if (canPay) ...[
          const SizedBox(height: HishabSpacing.md),
          Text('Record Supplier Payment', style: HishabTypography.bodyStrong),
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
                width: 165,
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
                    if (v != null) {
                      setState(() {
                        _method = v;
                        if (v != PosPaymentMethod.cash) {
                          _paidFromCashDrawer = false;
                        }
                      });
                    }
                  },
                ),
              ),
              SizedBox(
                width: 180,
                child: HishabTextField(
                  label: 'Ref / Note',
                  controller: _notesCtrl,
                ),
              ),
              HishabPrimaryButton(
                label: 'Pay Supplier',
                icon: LucideIcons.circleCheck,
                isLoading: _submitting,
                onPressed: _paySupplier,
              ),
            ],
          ),
          if (_method == PosPaymentMethod.cash)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Deduct from active Cash Drawer Shift'),
              value: _paidFromCashDrawer,
              onChanged: (v) =>
                  setState(() => _paidFromCashDrawer = v ?? false),
            ),
        ],
        const SizedBox(height: HishabSpacing.md),
        Text('Supplier Ledger History', style: HishabTypography.bodyStrong),
        const SizedBox(height: HishabSpacing.xs),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(HishabSpacing.md),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_entries.isEmpty)
          Text(
            'No supplier ledger transactions yet.',
            style: HishabTypography.captionMeta,
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 230),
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
                    style: HishabTypography.bodyStrong,
                  ),
                  subtitle: Text(
                    '$dt · Bal: ${DecimalMoneyMath.formatPaisa(e.balanceAfterPaisa, symbol: curr.symbol)}',
                  ),
                  trailing: Text(
                    DecimalMoneyMath.formatPaisa(
                      e.amountPaisa,
                      symbol: curr.symbol,
                      showSign: true,
                    ),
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
