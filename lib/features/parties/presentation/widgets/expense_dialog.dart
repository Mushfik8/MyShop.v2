import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/design_system/design_system.dart';
import '../../../../core/domain/finance_models.dart';
import '../../../../core/domain/pos_models.dart';
import '../../../../core/domain/tenancy_models.dart';
import '../../../../core/domain/value_objects.dart';
import '../../../../core/state/app_database_provider.dart';

Future<ExpenseEntity?> showRecordExpenseDialog({
  required BuildContext context,
  required WidgetRef ref,
  required AuthenticatedStaffSession session,
  required List<ExpenseCategoryEntity> categories,
}) {
  return showHishabAdaptiveSheetOrDialog<ExpenseEntity>(
    context: context,
    title: 'Record Operating Expense',
    subtitle: 'Stored locally with optional Cash Drawer Shift deduction.',
    desktopMaxWidth: 480,
    bodyBuilder: (modalCtx) => _RecordExpenseBody(
      modalCtx: modalCtx,
      ref: ref,
      session: session,
      categories: categories,
    ),
  );
}

class _RecordExpenseBody extends StatefulWidget {
  const _RecordExpenseBody({
    required this.modalCtx,
    required this.ref,
    required this.session,
    required this.categories,
  });

  final BuildContext modalCtx;
  final WidgetRef ref;
  final AuthenticatedStaffSession session;
  final List<ExpenseCategoryEntity> categories;

  @override
  State<_RecordExpenseBody> createState() => _RecordExpenseBodyState();
}

class _RecordExpenseBodyState extends State<_RecordExpenseBody> {
  final _formKey = GlobalKey<FormState>();
  late String _categoryId = widget.categories.first.id;
  late String _storeId = widget.session.activeStore.id;
  final _titleCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  PosPaymentMethod _method = PosPaymentMethod.cash;
  bool _paidFromCashDrawer = false;
  bool _saving = false;
  String? _error;
  late final String _idempKey = const Uuid().v7();

  @override
  void dispose() {
    _titleCtrl.dispose();
    _amountCtrl.dispose();
    _noteCtrl.dispose();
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
      final exp = await repo.recordExpense(
        session: widget.session,
        idempotencyKey: _idempKey,
        storeId: _storeId,
        categoryId: _categoryId,
        title: _titleCtrl.text,
        amountPaisa: DecimalMoneyMath.parseDecimalToPaisa(_amountCtrl.text),
        paymentMethod: _method,
        paidFromCashDrawer: _paidFromCashDrawer,
        receiptNote: _noteCtrl.text,
      );
      if (widget.modalCtx.mounted) {
        Navigator.of(widget.modalCtx).pop(exp);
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
            HishabErrorState(title: 'Expense Error', message: _error!),
            const SizedBox(height: HishabSpacing.sm),
          ],
          Row(
            children: [
              Expanded(
                child: HishabDropdownField<String>(
                  label: 'Category',
                  value: _categoryId,
                  items: widget.categories
                      .map(
                        (c) =>
                            DropdownMenuItem(value: c.id, child: Text(c.name)),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _categoryId = v);
                  },
                ),
              ),
              const SizedBox(width: HishabSpacing.sm),
              Expanded(
                child: HishabDropdownField<String>(
                  label: 'Store',
                  value: _storeId,
                  items: widget.session.accessibleStores
                      .map(
                        (s) =>
                            DropdownMenuItem(value: s.id, child: Text(s.name)),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _storeId = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: HishabSpacing.sm),
          HishabTextField(
            label: 'Expense Description',
            hintText: 'e.g. Monthly Shop Rent, DESCO Electricity Bill',
            controller: _titleCtrl,
            validator: HishabValidators.requiredText('Title is required'),
          ),
          const SizedBox(height: HishabSpacing.sm),
          Row(
            children: [
              Expanded(
                child: HishabCurrencyField(
                  label: 'Amount (${curr.symbol})',
                  controller: _amountCtrl,
                  validator: HishabValidators.positiveAmount(),
                ),
              ),
              const SizedBox(width: HishabSpacing.sm),
              Expanded(
                child: HishabDropdownField<PosPaymentMethod>(
                  label: 'Payment Method',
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
            ],
          ),
          if (_method == PosPaymentMethod.cash)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Paid out of Cash Drawer (updates Shift variance)',
              ),
              value: _paidFromCashDrawer,
              onChanged: (v) =>
                  setState(() => _paidFromCashDrawer = v ?? false),
            ),
          const SizedBox(height: HishabSpacing.xs),
          HishabTextField(
            label: 'Receipt / Voucher Note',
            controller: _noteCtrl,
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
                label: 'Save Expense',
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
