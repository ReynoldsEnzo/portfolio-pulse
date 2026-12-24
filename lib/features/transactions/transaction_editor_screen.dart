import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/broker_pdf_importer.dart';
import '../../state/portfolio_providers.dart';

enum TransactionEditorMode {
  buy,
  sell,
  deliveryInbound,
  deliveryOutbound,
  dividend,
  deposit,
  removal,
  interest,
  interestCharge,
  fees,
  feesRefund,
  taxes,
  taxRefund,
  accountTransfer,
}

class TransactionEditorScreen extends ConsumerStatefulWidget {
  final UnifiedTransaction? existing;
  final String? preselectedSecurityUuid;
  final ParsedBrokerTransaction? prefilledFromPdf;
  final Security? pendingNewSecurity;

  const TransactionEditorScreen({
    super.key,
    this.existing,
    this.preselectedSecurityUuid,
    this.prefilledFromPdf,
    this.pendingNewSecurity,
  });

  @override
  ConsumerState<TransactionEditorScreen> createState() => _TransactionEditorScreenState();
}

class _TransactionEditorScreenState extends ConsumerState<TransactionEditorScreen> {
  final _formKey = GlobalKey<FormState>();

  late TransactionEditorMode _mode;
  DateTime _date = DateTime.now();
  String? _securityUuid;
  String? _portfolioUuid;
  String? _accountUuid;
  String? _targetAccountUuid;
  bool _isSaving = false;

  final _sharesCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _feesCtrl = TextEditingController(text: '0');
  final _taxesCtrl = TextEditingController(text: '0');
  final _noteCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    final client = ref.read(portfolioProvider).client;
    _mode = TransactionEditorMode.buy;

    if (client != null) {
      if (widget.pendingNewSecurity != null) {
        _securityUuid = widget.pendingNewSecurity!.uuid;
      } else if (client.securities.isNotEmpty) {
        _securityUuid = widget.preselectedSecurityUuid ?? client.securities.first.uuid;
      }
      if (client.portfolios.isNotEmpty) {
        _portfolioUuid = client.portfolios.first.uuid;
      }
      if (client.accounts.isNotEmpty) {
        _accountUuid = client.accounts.first.uuid;
        if (client.accounts.length > 1) {
          _targetAccountUuid = client.accounts[1].uuid;
        }
      }
    }

    final ex = widget.existing;
    if (ex != null) {
      _date = ex.date;
      _securityUuid = ex.security?.uuid ?? _securityUuid;
      _portfolioUuid = ex.portfolio?.uuid ?? _portfolioUuid;
      _accountUuid = ex.account?.uuid ?? _accountUuid;
      final existingTargetUuid =
          ex.accountTx?.crossEntry?.type == CrossEntryType.accountTransfer
              ? ex.accountTx?.crossEntry?.accountToUuid
              : null;
      if (existingTargetUuid != null &&
          client != null &&
          client.accounts.any((a) => a.uuid == existingTargetUuid)) {
        _targetAccountUuid = existingTargetUuid;
      } else if (_targetAccountUuid == _accountUuid && client != null) {
        _targetAccountUuid =
            client.accounts.where((a) => a.uuid != _accountUuid).firstOrNull?.uuid;
      }
      _amountCtrl.text = ex.amountNative.toStringAsFixed(2);
      _feesCtrl.text = ex.fees.toStringAsFixed(2);
      _taxesCtrl.text = ex.taxes.toStringAsFixed(2);
      _noteCtrl.text = ex.note ?? '';
      if (ex.shares > 0) {
        _sharesCtrl.text = ex.shares.toString();
        final gross = ex.portfolioTx?.grossValue ?? ex.amountNative;
        if (ex.shares > 0) {
          _priceCtrl.text = (gross / ex.shares).toStringAsFixed(2);
        }
      }
      _mode = _modeFromExisting(ex);
    } else if (widget.prefilledFromPdf != null) {
      final p = widget.prefilledFromPdf!;
      _mode = switch (p.mode) {
        ParsedBrokerMode.buy => TransactionEditorMode.buy,
        ParsedBrokerMode.sell => TransactionEditorMode.sell,
        ParsedBrokerMode.dividend => TransactionEditorMode.dividend,
      };
      _date = p.date;
      if (p.shares > 0) _sharesCtrl.text = p.shares.toString();
      if (p.unitPrice > 0) _priceCtrl.text = p.unitPrice.toStringAsFixed(2);
      if (p.totalAmount > 0) _amountCtrl.text = p.totalAmount.toStringAsFixed(2);
      _feesCtrl.text = p.fees.toStringAsFixed(2);
      _taxesCtrl.text = p.taxes.toStringAsFixed(2);
      _noteCtrl.text = currentAppL10n.txPdfImportNote(p.brokerName);
    } else if (_securityUuid != null && client != null) {
      final sec = client.findSecurityByUuid(_securityUuid);
      if (sec != null && sec.latestPrice > 0) {
        _priceCtrl.text = sec.latestPrice.toStringAsFixed(2);
      }
    }
  }

  bool get _isUnsupportedPairedTransfer {
    final pType = widget.existing?.portfolioTx?.type;
    if (pType == PortfolioTransactionType.transferIn ||
        pType == PortfolioTransactionType.transferOut) {
      return true;
    }
    if (widget.existing?.accountTx?.type == AccountTransactionType.transferIn) {
      return true;
    }
    return false;
  }

  TransactionEditorMode _modeFromExisting(UnifiedTransaction ex) {
    if (ex.portfolioTx != null) {
      return switch (ex.portfolioTx!.type) {
        PortfolioTransactionType.buy => TransactionEditorMode.buy,
        PortfolioTransactionType.sell => TransactionEditorMode.sell,
        PortfolioTransactionType.deliveryInbound => TransactionEditorMode.deliveryInbound,
        PortfolioTransactionType.deliveryOutbound => TransactionEditorMode.deliveryOutbound,
        _ => TransactionEditorMode.buy,
      };
    }
    return switch (ex.accountTx?.type) {
      AccountTransactionType.dividends => TransactionEditorMode.dividend,
      AccountTransactionType.deposit => TransactionEditorMode.deposit,
      AccountTransactionType.removal => TransactionEditorMode.removal,
      AccountTransactionType.interest => TransactionEditorMode.interest,
      AccountTransactionType.interestCharge => TransactionEditorMode.interestCharge,
      AccountTransactionType.fees => TransactionEditorMode.fees,
      AccountTransactionType.feesRefund => TransactionEditorMode.feesRefund,
      AccountTransactionType.taxes => TransactionEditorMode.taxes,
      AccountTransactionType.taxRefund => TransactionEditorMode.taxRefund,
      AccountTransactionType.transferOut => TransactionEditorMode.accountTransfer,
      _ => TransactionEditorMode.deposit,
    };
  }

  @override
  void dispose() {
    _sharesCtrl.dispose();
    _priceCtrl.dispose();
    _amountCtrl.dispose();
    _feesCtrl.dispose();
    _taxesCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  bool get _isSecurityTrade =>
      _mode == TransactionEditorMode.buy ||
      _mode == TransactionEditorMode.sell ||
      _mode == TransactionEditorMode.deliveryInbound ||
      _mode == TransactionEditorMode.deliveryOutbound;

  bool get _needsSecurity => _isSecurityTrade || _mode == TransactionEditorMode.dividend;

  bool get _needsAccount =>
      _mode != TransactionEditorMode.deliveryInbound &&
      _mode != TransactionEditorMode.deliveryOutbound;

  void _recalcTotalFromSharesAndPrice() {
    if (!_isSecurityTrade) return;
    final shares = _parseNum(_sharesCtrl.text);
    final price = _parseNum(_priceCtrl.text);
    final fees = _parseNum(_feesCtrl.text);
    final taxes = _parseNum(_taxesCtrl.text);
    if (shares > 0 && price > 0) {
      final gross = shares * price;
      final isBuy = _mode == TransactionEditorMode.buy ||
          _mode == TransactionEditorMode.deliveryInbound;
      final total = isBuy ? gross + fees + taxes : (gross - fees - taxes).clamp(0.0, double.infinity);
      _amountCtrl.text = total.toStringAsFixed(2);
    }
  }

  double _parseNum(String s) => double.tryParse(s.replaceAll(',', '.').trim()) ?? 0.0;

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(portfolioProvider).client;
    if (client == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final isEdit = widget.existing != null;
    final l10n = context.l10n;
    final pendingSec = widget.pendingNewSecurity;
    final availableSecurities = <Security>[
      if (pendingSec != null && !client.securities.any((s) => s.uuid == pendingSec.uuid))
        pendingSec,
      ...client.securities,
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isEdit ? l10n.editTransaction : l10n.addTransaction,
        ),
        actions: [
          if (isEdit)
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded, color: AppColors.loss),
              onPressed: _isSaving ? null : _confirmDelete,
            ),
        ],
      ),
      body: _isUnsupportedPairedTransfer
          ? Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline_rounded, color: AppColors.warning, size: 32),
                  const SizedBox(height: 12),
                  Text(
                    l10n.txReadOnlyTransferTitle,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(l10n.txReadOnlyTransferBody),
                ],
              ),
            )
          : Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
          children: [
            // Transaction Type Selector
            DropdownButtonFormField<TransactionEditorMode>(
              initialValue: _mode,
              decoration: InputDecoration(labelText: l10n.txTypeLabel),
              items: [
                DropdownMenuItem(value: TransactionEditorMode.buy, child: Text(l10n.buyLabel)),
                DropdownMenuItem(value: TransactionEditorMode.sell, child: Text(l10n.sellLabel)),
                DropdownMenuItem(
                  value: TransactionEditorMode.deliveryInbound,
                  child: Text(l10n.txModeDeliveryInbound),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.deliveryOutbound,
                  child: Text(l10n.txModeDeliveryOutbound),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.dividend,
                  child: Text(l10n.txTypeDividend),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.deposit,
                  child: Text(l10n.txModeDeposit),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.removal,
                  child: Text(l10n.txModeRemoval),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.interest,
                  child: Text(l10n.perfInterest),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.interestCharge,
                  child: Text(l10n.txModeInterestCharge),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.fees,
                  child: Text(l10n.commonFees),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.feesRefund,
                  child: Text(l10n.txModeFeesRefund),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.taxes,
                  child: Text(l10n.txModeTaxes),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.taxRefund,
                  child: Text(l10n.txModeTaxRefund),
                ),
                DropdownMenuItem(
                  value: TransactionEditorMode.accountTransfer,
                  child: Text(l10n.txModeAccountTransfer),
                ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _mode = v);
              },
            ),
            const SizedBox(height: 14),

            // Date Picker
            InkWell(
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(1990),
                  lastDate: DateTime.now().add(const Duration(days: 365)),
                );
                if (picked != null && mounted) setState(() => _date = picked);
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: l10n.txDateLabel,
                  suffixIcon: const Icon(Icons.calendar_today_rounded, size: 18),
                ),
                child: Text(AppFormatters.dateShort(_date)),
              ),
            ),
            const SizedBox(height: 14),

            // Security Selector
            if (_needsSecurity) ...[
              DropdownButtonFormField<String>(
                initialValue: availableSecurities.any((s) => s.uuid == _securityUuid)
                    ? _securityUuid
                    : null,
                decoration: InputDecoration(labelText: l10n.commonSecurity),
                isExpanded: true,
                items: availableSecurities
                    .map(
                      (s) => DropdownMenuItem(
                        value: s.uuid,
                        child: Text(
                          '${s.name} (${s.currencyCode})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  setState(() {
                    _securityUuid = v;
                    final sec = availableSecurities.where((s) => s.uuid == v).firstOrNull;
                    if (sec != null && sec.latestPrice > 0) {
                      _priceCtrl.text = sec.latestPrice.toStringAsFixed(2);
                      _recalcTotalFromSharesAndPrice();
                    }
                  });
                },
                validator: (v) => v == null ? l10n.txSelectSecurityError : null,
              ),
              const SizedBox(height: 14),
            ],

            // Portfolio Selector
            if (_isSecurityTrade) ...[
              DropdownButtonFormField<String>(
                initialValue: client.portfolios.any((p) => p.uuid == _portfolioUuid)
                    ? _portfolioUuid
                    : null,
                decoration: InputDecoration(labelText: l10n.txPortfolioLabel),
                items: client.portfolios
                    .map((p) => DropdownMenuItem(value: p.uuid, child: Text(p.name)))
                    .toList(),
                onChanged: (v) => setState(() => _portfolioUuid = v),
                validator: (v) => v == null ? l10n.txSelectPortfolioError : null,
              ),
              const SizedBox(height: 14),
            ],

            // Account Selector
            if (_needsAccount) ...[
              DropdownButtonFormField<String>(
                initialValue:
                    client.accounts.any((a) => a.uuid == _accountUuid) ? _accountUuid : null,
                decoration: InputDecoration(
                  labelText: _mode == TransactionEditorMode.accountTransfer
                      ? l10n.txSourceAccountLabel
                      : l10n.txCashAccountLabel,
                ),
                items: client.accounts
                    .map((a) =>
                        DropdownMenuItem(value: a.uuid, child: Text('${a.name} (${a.currencyCode})')))
                    .toList(),
                onChanged: (v) => setState(() {
                  final prevSource = _accountUuid;
                  _accountUuid = v;
                  if (_targetAccountUuid == v) {
                    _targetAccountUuid = (prevSource != null &&
                            prevSource != v &&
                            client.accounts.any((a) => a.uuid == prevSource))
                        ? prevSource
                        : client.accounts.where((a) => a.uuid != v).firstOrNull?.uuid;
                  }
                }),
                validator: (v) => v == null ? l10n.txSelectAccountError : null,
              ),
              const SizedBox(height: 14),
            ],

            // Transfer Destination Account
            if (_mode == TransactionEditorMode.accountTransfer) ...[
              DropdownButtonFormField<String>(
                key: ValueKey('target_${_accountUuid ?? ''}_${_targetAccountUuid ?? ''}'),
                initialValue: client.accounts
                        .any((a) => a.uuid == _targetAccountUuid && a.uuid != _accountUuid)
                    ? _targetAccountUuid
                    : null,
                decoration: InputDecoration(labelText: l10n.txTargetAccountLabel),
                items: client.accounts
                    .where((a) => a.uuid != _accountUuid)
                    .map((a) =>
                        DropdownMenuItem(value: a.uuid, child: Text('${a.name} (${a.currencyCode})')))
                    .toList(),
                onChanged: (v) => setState(() => _targetAccountUuid = v),
                validator: (v) => v == null ? l10n.txSelectTargetAccountError : null,
              ),
              const SizedBox(height: 14),
            ],

            // Shares & Unit Price (for trades & optional for dividends)
            if (_isSecurityTrade) ...[
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _sharesCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: l10n.txSharesLabel),
                      onChanged: (_) => _recalcTotalFromSharesAndPrice(),
                      validator: (v) => _parseNum(v ?? '') <= 0 ? l10n.txRequiredError : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: l10n.txUnitPriceLabel),
                      onChanged: (_) => _recalcTotalFromSharesAndPrice(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ],

            // Total Amount
            TextFormField(
              controller: _amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: l10n.txTotalAmountLabel,
                helperText: l10n.txTotalAmountHelper,
              ),
              validator: (v) => _parseNum(v ?? '') <= 0 ? l10n.txInvalidAmountError : null,
            ),
            const SizedBox(height: 14),

            // Fees & Taxes
            if (_isSecurityTrade || _mode == TransactionEditorMode.dividend) ...[
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _feesCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: l10n.commonFees),
                      onChanged: (_) => _recalcTotalFromSharesAndPrice(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _taxesCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: l10n.txModeTaxes),
                      onChanged: (_) => _recalcTotalFromSharesAndPrice(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ],

            // Note
            TextFormField(
              controller: _noteCtrl,
              maxLines: 2,
              decoration: InputDecoration(labelText: l10n.txNoteOptionalLabel),
            ),
            const SizedBox(height: 24),

            FilledButton.icon(
              onPressed: _isSaving ? null : _save,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded),
              label: Text(
                isEdit ? l10n.txSaveChanges : l10n.txAddToPortfolio,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;
    final notifier = ref.read(portfolioProvider.notifier);
    final client = ref.read(portfolioProvider).client;
    if (client == null) return;

    final amount = _parseNum(_amountCtrl.text);
    final shares = _parseNum(_sharesCtrl.text);
    final fees = _parseNum(_feesCtrl.text);
    final taxes = _parseNum(_taxesCtrl.text);
    final note = _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim();
    final pendingSec = widget.pendingNewSecurity;
    final usePendingSec = _needsSecurity &&
        pendingSec != null &&
        _securityUuid == pendingSec.uuid &&
        client.findSecurityByUuid(pendingSec.uuid) == null;

    if (_isSecurityTrade) {
      final port = client.findPortfolioByUuid(_portfolioUuid);
      final sec = usePendingSec ? pendingSec : client.findSecurityByUuid(_securityUuid);
      final acc = _needsAccount ? client.findAccountByUuid(_accountUuid) : null;
      if (port == null || sec == null) return;

      setState(() => _isSaving = true);
      bool addedPendingSecurity = false;
      try {
        if (usePendingSec) {
          await notifier.saveSecurity(pendingSec, persist: false);
          addedPendingSecurity = true;
        }
        final pType = switch (_mode) {
          TransactionEditorMode.buy => PortfolioTransactionType.buy,
          TransactionEditorMode.sell => PortfolioTransactionType.sell,
          TransactionEditorMode.deliveryInbound => PortfolioTransactionType.deliveryInbound,
          _ => PortfolioTransactionType.deliveryOutbound,
        };

        await notifier.addBuyOrSell(
          portfolio: port,
          account: acc,
          security: sec,
          date: _date,
          type: pType,
          shares: shares,
          totalAmount: amount,
          currencyCode: acc?.currencyCode ?? sec.currencyCode,
          fees: fees,
          taxes: taxes,
          note: note,
          existingTx: widget.existing?.portfolioTx,
          originalPortfolio: widget.existing?.portfolio,
          originalAccount: widget.existing?.account,
          originalAccountTx:
              widget.existing?.portfolioTx == null ? widget.existing?.accountTx : null,
        );
        if (mounted) Navigator.of(context).pop(true);
      } catch (e) {
        if (addedPendingSecurity && pendingSec != null) {
          client.securities.removeWhere((s) => s.uuid == pendingSec.uuid);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('$e')),
          );
        }
      } finally {
        if (mounted) setState(() => _isSaving = false);
      }
    } else {
      final acc = client.findAccountByUuid(_accountUuid);
      if (acc == null) return;

      setState(() => _isSaving = true);
      bool addedPendingSecurity = false;
      try {
        if (usePendingSec) {
          await notifier.saveSecurity(pendingSec, persist: false);
          addedPendingSecurity = true;
        }
        final aType = switch (_mode) {
          TransactionEditorMode.dividend => AccountTransactionType.dividends,
          TransactionEditorMode.deposit => AccountTransactionType.deposit,
          TransactionEditorMode.removal => AccountTransactionType.removal,
          TransactionEditorMode.interest => AccountTransactionType.interest,
          TransactionEditorMode.interestCharge => AccountTransactionType.interestCharge,
          TransactionEditorMode.fees => AccountTransactionType.fees,
          TransactionEditorMode.feesRefund => AccountTransactionType.feesRefund,
          TransactionEditorMode.taxes => AccountTransactionType.taxes,
          TransactionEditorMode.taxRefund => AccountTransactionType.taxRefund,
          TransactionEditorMode.accountTransfer => AccountTransactionType.transferOut,
          _ => AccountTransactionType.deposit,
        };

        await notifier.addAccountTransaction(
          account: acc,
          date: _date,
          type: aType,
          amount: amount,
          securityUuid: _mode == TransactionEditorMode.dividend ? _securityUuid : null,
          shares: shares,
          fees: fees,
          taxes: taxes,
          note: note,
          transferTargetAccount: _mode == TransactionEditorMode.accountTransfer
              ? client.findAccountByUuid(_targetAccountUuid)
              : null,
          existingTx: widget.existing?.accountTx,
          originalAccount: widget.existing?.account,
          originalPortfolio: widget.existing?.portfolio,
          originalPortfolioTx: widget.existing?.portfolioTx,
        );
        if (mounted) Navigator.of(context).pop(true);
      } catch (e) {
        if (addedPendingSecurity && pendingSec != null) {
          client.securities.removeWhere((s) => s.uuid == pendingSec.uuid);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('$e')),
          );
        }
      } finally {
        if (mounted) setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _confirmDelete() async {
    if (_isSaving) return;
    final ex = widget.existing;
    if (ex == null) return;
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.txDeleteTitle),
        content: Text(l10n.txDeleteContent),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.loss),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _isSaving = true);
    try {
      final notifier = ref.read(portfolioProvider.notifier);
      if (ex.portfolio != null && ex.portfolioTx != null) {
        await notifier.deletePortfolioTransaction(ex.portfolio!, ex.portfolioTx!);
      } else if (ex.account != null && ex.accountTx != null) {
        await notifier.deleteAccountTransaction(ex.account!, ex.accountTx!);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }
}
