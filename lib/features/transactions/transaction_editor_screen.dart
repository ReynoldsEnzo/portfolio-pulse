import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/portfolio_screen_scaffold.dart';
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
  final SecurityDraft? pendingNewSecurity;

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

  bool _isUnsupportedPairedTransfer = false;
  int? _openedEpoch;
  String? _existingPortfolioTxUuid;
  String? _existingAccountTxUuid;
  AccountTransactionType? _originalAccountTxType;
  String? _originalPortfolioUuid;
  String? _originalAccountUuid;
  String? _originalPortfolioTxCurrencyCode;
  String? _originalPortfolioTxSecurityUuid;
  String? _originalDividendSecurityUuid;
  double _originalDividendShares = 0.0;

  ({String securityUuid, String txCurrency, String secCurrency, DateTime date, double secToTxRate})?
      _preservedFx;

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  ({String uuid, String name, String currencyCode, double latestPrice})? _selectedSecurityInfo(
    PortfolioClient client,
  ) {
    final live = client.findSecurityByUuid(_securityUuid);
    if (live != null) {
      return (
        uuid: live.uuid,
        name: live.name,
        currencyCode: live.currencyCode,
        latestPrice: live.latestPrice,
      );
    }
    final pendingSec = widget.pendingNewSecurity;
    if (pendingSec != null && _securityUuid == pendingSec.uuid) {
      return (
        uuid: pendingSec.uuid,
        name: pendingSec.name,
        currencyCode: pendingSec.currencyCode,
        latestPrice: pendingSec.initialPrice ?? 0.0,
      );
    }
    return null;
  }

  String _resolveTradeCurrency(PortfolioClient client) {
    final sec = _selectedSecurityInfo(client);
    if (_needsAccount) {
      final acc = client.findAccountByUuid(_accountUuid);
      return acc?.currencyCode ?? sec?.currencyCode ?? client.baseCurrency;
    }
    if (_originalPortfolioTxCurrencyCode != null &&
        _originalPortfolioTxSecurityUuid == _securityUuid) {
      return _originalPortfolioTxCurrencyCode!;
    }
    return sec?.currencyCode ?? client.baseCurrency;
  }

  double _resolveSecToTxRate(PortfolioClient client, String secCurrency, String txCurrency) {
    final fx = _preservedFx;
    if (fx != null &&
        fx.securityUuid == _securityUuid &&
        PortfolioClient.isSameCurrencyUnit(fx.txCurrency, txCurrency) &&
        PortfolioClient.isSameCurrencyUnit(fx.secCurrency, secCurrency) &&
        _isSameDay(fx.date, _date)) {
      return fx.secToTxRate;
    }
    return client.getExchangeRate(secCurrency, txCurrency, _date);
  }

  TransactionUnit? _findMatchingGrossUnit(
    PortfolioTransaction ptx,
    String txCurrency,
    String secCurrency,
  ) {
    TransactionUnit? match;
    for (final u in ptx.units) {
      if (u.type != TransactionUnitType.grossValue) continue;
      if (PortfolioClient.isSameCurrencyUnit(u.currencyCode, txCurrency) &&
          u.forexCurrencyCode != null &&
          PortfolioClient.isSameCurrencyUnit(u.forexCurrencyCode!, secCurrency)) {
        match = u;
      }
    }
    return match;
  }

  @override
  void initState() {
    super.initState();
    _openedEpoch = ref.read(portfolioProvider.notifier).portfolioEpoch;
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

    final rawExisting = widget.existing;
    final ex = (rawExisting != null && client != null)
        ? (PortfolioAnalyticsEngine.resolveCanonicalTransaction(client, rawExisting) ?? rawExisting)
        : rawExisting;
    if (ex != null) {
      _existingPortfolioTxUuid = ex.portfolioTx?.uuid;
      _existingAccountTxUuid = ex.accountTx?.uuid;
      _originalAccountTxType = ex.accountTx?.type;
      _originalPortfolioUuid = ex.portfolio?.uuid;
      _originalAccountUuid = ex.account?.uuid;
      _originalPortfolioTxCurrencyCode = ex.portfolioTx?.currencyCode;
      _originalPortfolioTxSecurityUuid = ex.portfolioTx?.securityUuid;
      if (ex.accountTx?.type == AccountTransactionType.dividends) {
        _originalDividendSecurityUuid = ex.accountTx?.securityUuid;
        _originalDividendShares = ex.accountTx?.shares ?? 0.0;
      }
      final pType = ex.portfolioTx?.type;
      _isUnsupportedPairedTransfer = pType == PortfolioTransactionType.transferIn ||
          pType == PortfolioTransactionType.transferOut ||
          ex.accountTx?.type == AccountTransactionType.transferIn;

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
      _mode = _modeFromExisting(ex);
      _amountCtrl.text = AppFormatters.editableNumber(ex.amountNative, minDecimals: 2, maxDecimals: 2);
      _feesCtrl.text = AppFormatters.editableNumber(ex.fees, minDecimals: 2, maxDecimals: 2);
      _taxesCtrl.text = AppFormatters.editableNumber(ex.taxes, minDecimals: 2, maxDecimals: 2);
      _noteCtrl.text = ex.note ?? '';
      if (ex.portfolioTx != null && ex.shares > 0) {
        _sharesCtrl.text = AppFormatters.editableNumber(ex.shares);
        final ptx = ex.portfolioTx!;
        final sec = ex.security ?? client?.findSecurityByUuid(ptx.securityUuid);
        final secCurr = sec?.currencyCode ?? ptx.currencyCode;
        final isCross = !PortfolioClient.isSameCurrencyUnit(ptx.currencyCode, secCurr);
        double grossInSecCurrency = ptx.grossValue;
        if (isCross) {
          final grossUnit = _findMatchingGrossUnit(ptx, ptx.currencyCode, secCurr);
          if (grossUnit != null &&
              grossUnit.forexAmount != null &&
              grossUnit.forexAmount! > 1e-9 &&
              grossUnit.amount > 1e-9) {
            grossInSecCurrency = grossUnit.forexAmount!;
            _preservedFx = (
              securityUuid: ptx.securityUuid,
              txCurrency: ptx.currencyCode,
              secCurrency: secCurr,
              date: ptx.date,
              secToTxRate: grossUnit.amount / grossUnit.forexAmount!,
            );
          } else if (client != null) {
            grossInSecCurrency = client.convertCurrency(
              ptx.grossValue,
              ptx.currencyCode,
              secCurr,
              ptx.date,
            );
          }
        }
        _priceCtrl.text = AppFormatters.editablePrice(grossInSecCurrency / ex.shares);
      }
    } else if (widget.prefilledFromPdf != null) {
      final p = widget.prefilledFromPdf!;
      _mode = switch (p.mode) {
        ParsedBrokerMode.buy => TransactionEditorMode.buy,
        ParsedBrokerMode.sell => TransactionEditorMode.sell,
        ParsedBrokerMode.dividend => TransactionEditorMode.dividend,
      };
      _date = p.date;

      // Prefer a cash account matching the broker PDF currency (non-retired first) so
      // foreign-currency PDF amounts are never silently booked in the wrong account currency.
      Account? selectedAcc;
      if (client != null && client.accounts.isNotEmpty) {
        selectedAcc = client.accounts
                .where(
                  (a) =>
                      !a.isRetired &&
                      PortfolioClient.isSameCurrencyUnit(a.currencyCode, p.currencyCode),
                )
                .firstOrNull ??
            client.accounts
                .where((a) => PortfolioClient.isSameCurrencyUnit(a.currencyCode, p.currencyCode))
                .firstOrNull ??
            client.findAccountByUuid(_accountUuid) ??
            client.accounts.first;
        _accountUuid = selectedAcc.uuid;
        if (_targetAccountUuid == _accountUuid) {
          _targetAccountUuid =
              client.accounts.where((a) => a.uuid != _accountUuid).firstOrNull?.uuid;
        }
        // Also prefer a portfolio linked to the matched currency account when available.
        final matchingPort = client.portfolios
            .where((pt) => !pt.isRetired && pt.referenceAccountUuid == selectedAcc!.uuid)
            .firstOrNull;
        if (matchingPort != null) {
          _portfolioUuid = matchingPort.uuid;
        }
      }

      double convertPdfAmt(double amt, String targetCurrency) {
        if (client == null ||
            amt == 0.0 ||
            PortfolioClient.isSameCurrencyUnit(p.currencyCode, targetCurrency)) {
          return amt;
        }
        return client.convertCurrency(amt, p.currencyCode, targetCurrency, p.date);
      }

      final targetTxCurr = selectedAcc?.currencyCode ?? p.currencyCode;
      final selectedSec = client != null ? _selectedSecurityInfo(client) : null;
      final unitPriceCurr =
          selectedSec?.currencyCode ?? widget.pendingNewSecurity?.currencyCode ?? p.currencyCode;

      if (p.shares > 0) _sharesCtrl.text = AppFormatters.editableNumber(p.shares);
      if (p.unitPrice > 0) {
        _priceCtrl.text = AppFormatters.editablePrice(convertPdfAmt(p.unitPrice, unitPriceCurr));
      }
      if (p.totalAmount > 0) {
        _amountCtrl.text = AppFormatters.editableNumber(
          convertPdfAmt(p.totalAmount, targetTxCurr),
          minDecimals: 2,
          maxDecimals: 2,
        );
      }
      _feesCtrl.text = AppFormatters.editableNumber(
        convertPdfAmt(p.fees, targetTxCurr),
        minDecimals: 2,
        maxDecimals: 2,
      );
      _taxesCtrl.text = AppFormatters.editableNumber(
        convertPdfAmt(p.taxes, targetTxCurr),
        minDecimals: 2,
        maxDecimals: 2,
      );
      _noteCtrl.text = currentAppL10n.txPdfImportNote(p.brokerName);
    } else if (_securityUuid != null && client != null) {
      final sec = client.findSecurityByUuid(_securityUuid);
      if (sec != null && sec.latestPrice > 0) {
        _priceCtrl.text = AppFormatters.editablePrice(sec.latestPrice);
      }
    }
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
    final client = ref.read(portfolioProvider).client;
    if (client == null) return;
    final shares = _parseNum(_sharesCtrl.text);
    final price = _parseNum(_priceCtrl.text);
    final fees = _parseNum(_feesCtrl.text);
    final taxes = _parseNum(_taxesCtrl.text);
    if (shares != null && shares > 0 && price != null && price > 0) {
      final grossInSecCurrency = shares * price;
      final sec = _selectedSecurityInfo(client);
      final txCurr = _resolveTradeCurrency(client);
      final grossInTxCurrency = (sec != null &&
              !PortfolioClient.isSameCurrencyUnit(txCurr, sec.currencyCode))
          ? grossInSecCurrency * _resolveSecToTxRate(client, sec.currencyCode, txCurr)
          : grossInSecCurrency;
      final safeFees = (fees != null && fees > 0) ? fees : 0.0;
      final safeTaxes = (taxes != null && taxes > 0) ? taxes : 0.0;
      final isBuy = _mode == TransactionEditorMode.buy ||
          _mode == TransactionEditorMode.deliveryInbound;
      final total = isBuy
          ? grossInTxCurrency + safeFees + safeTaxes
          : (grossInTxCurrency - safeFees - safeTaxes).clamp(0.0, double.infinity);
      _amountCtrl.text = AppFormatters.editableNumber(total, minDecimals: 2, maxDecimals: 2);
    }
  }

  double? _parseNum(String s) => AppFormatters.parseNumber(s);

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(portfolioProvider).client;
    final isEdit = widget.existing != null;
    final l10n = context.l10n;
    if (client == null) {
      return PortfolioScreenGuard(
        title: isEdit ? l10n.editTransaction : l10n.addTransaction,
      );
    }
    final pendingSec = widget.pendingNewSecurity;
    final availableSecurities = <({String uuid, String name, String currencyCode, double latestPrice})>[
      if (pendingSec != null && !client.securities.any((s) => s.uuid == pendingSec.uuid))
        (
          uuid: pendingSec.uuid,
          name: pendingSec.name,
          currencyCode: pendingSec.currencyCode,
          latestPrice: pendingSec.initialPrice ?? 0.0,
        ),
      for (final s in client.securities)
        (
          uuid: s.uuid,
          name: s.name,
          currencyCode: s.currencyCode,
          latestPrice: s.latestPrice,
        ),
    ];
    final selectedSec = _selectedSecurityInfo(client);
    final txCurr = _resolveTradeCurrency(client);
    final isCrossCurrencyTrade = _isSecurityTrade &&
        selectedSec != null &&
        !PortfolioClient.isSameCurrencyUnit(txCurr, selectedSec.currencyCode);
    final activeSecToTxRate = isCrossCurrencyTrade
        ? _resolveSecToTxRate(client, selectedSec.currencyCode, txCurr)
        : null;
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
              key: ValueKey('tx_mode_${_mode.name}'),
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
                if (v != null) {
                  setState(() {
                    _mode = v;
                    if (_isSecurityTrade) {
                      _recalcTotalFromSharesAndPrice();
                    }
                  });
                }
              },
            ),
            const SizedBox(height: 14),

            // Date Picker
            InkWell(
              onTap: () async {
                final defaultFirst = DateTime(1900);
                final firstDate = _date.isBefore(defaultFirst) ? _date : defaultFirst;
                final defaultLast = DateTime.now().add(const Duration(days: 365 * 5));
                final lastDate = _date.isAfter(defaultLast) ? _date : defaultLast;
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: firstDate,
                  lastDate: lastDate,
                );
                if (picked != null && mounted) {
                  setState(() {
                    _date = picked;
                    if (_isSecurityTrade) {
                      _recalcTotalFromSharesAndPrice();
                    }
                  });
                }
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
                key: ValueKey('tx_security_${_mode.name}_${_securityUuid ?? ''}'),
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
                  if (v == _securityUuid) return;
                  setState(() {
                    _securityUuid = v;
                    _preservedFx = null;
                    final sec = availableSecurities.where((s) => s.uuid == v).firstOrNull;
                    if (sec != null && sec.latestPrice > 0) {
                      _priceCtrl.text = AppFormatters.editablePrice(sec.latestPrice);
                      _recalcTotalFromSharesAndPrice();
                    } else {
                      _priceCtrl.clear();
                      if (_isSecurityTrade) {
                        _amountCtrl.clear();
                      }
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
                key: ValueKey('tx_portfolio_${_mode.name}_${_portfolioUuid ?? ''}'),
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
                key: ValueKey('tx_account_${_mode.name}_${_accountUuid ?? ''}'),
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
                  if (_isSecurityTrade) {
                    _recalcTotalFromSharesAndPrice();
                  }
                }),
                validator: (v) => v == null ? l10n.txSelectAccountError : null,
              ),
              const SizedBox(height: 14),
            ],

            // Transfer Destination Account
            if (_mode == TransactionEditorMode.accountTransfer) ...[
              DropdownButtonFormField<String>(
                key: ValueKey('tx_target_${_accountUuid ?? ''}_${_targetAccountUuid ?? ''}'),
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

            // Shares & Unit Price (for trades)
            if (_isSecurityTrade) ...[
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _sharesCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: l10n.txSharesLabel),
                      onChanged: (_) => _recalcTotalFromSharesAndPrice(),
                      validator: (v) {
                        final parsed = _parseNum(v ?? '');
                        return (parsed == null || parsed <= 0) ? l10n.txRequiredError : null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: selectedSec != null
                            ? '${l10n.txUnitPriceLabel} (${selectedSec.currencyCode})'
                            : l10n.txUnitPriceLabel,
                      ),
                      onChanged: (_) => _recalcTotalFromSharesAndPrice(),
                      validator: (v) {
                        final raw = (v ?? '').trim();
                        if (raw.isEmpty) return null;
                        final parsed = _parseNum(raw);
                        return (parsed == null || parsed < 0) ? l10n.txInvalidAmountError : null;
                      },
                    ),
                  ),
                ],
              ),
              if (isCrossCurrencyTrade && activeSecToTxRate != null) ...[
                const SizedBox(height: 6),
                Text(
                  'FX: 1 ${selectedSec.currencyCode} ≈ ${AppFormatters.editablePrice(activeSecToTxRate, minDecimals: 4, maxDecimals: 6)} $txCurr',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.primaryLight,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ],
              const SizedBox(height: 14),
            ],

            // Total Amount
            TextFormField(
              controller: _amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: '${l10n.txTotalAmountLabel} ($txCurr)',
                helperText: l10n.txTotalAmountHelper,
              ),
              validator: (v) {
                final parsed = _parseNum(v ?? '');
                return (parsed == null || parsed <= 0) ? l10n.txInvalidAmountError : null;
              },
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
                      decoration: InputDecoration(labelText: '${l10n.commonFees} ($txCurr)'),
                      onChanged: (_) => _recalcTotalFromSharesAndPrice(),
                      validator: (v) {
                        final raw = (v ?? '').trim();
                        if (raw.isEmpty) return null;
                        final parsed = _parseNum(raw);
                        return (parsed == null || parsed < 0) ? l10n.txInvalidAmountError : null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _taxesCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: '${l10n.txModeTaxes} ($txCurr)'),
                      onChanged: (_) => _recalcTotalFromSharesAndPrice(),
                      validator: (v) {
                        final raw = (v ?? '').trim();
                        if (raw.isEmpty) return null;
                        final parsed = _parseNum(raw);
                        return (parsed == null || parsed < 0) ? l10n.txInvalidAmountError : null;
                      },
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
    final crud = ref.read(portfolioCrudProvider);
    final client = ref.read(portfolioProvider).client;
    if (client == null) return;

    final amount = _parseNum(_amountCtrl.text);
    if (amount == null || amount <= 0) return;
    final parsedFees = _feesCtrl.text.trim().isEmpty ? 0.0 : _parseNum(_feesCtrl.text);
    final parsedTaxes = _taxesCtrl.text.trim().isEmpty ? 0.0 : _parseNum(_taxesCtrl.text);
    final note = _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim();
    final pendingSec = widget.pendingNewSecurity;
    final usePendingSec = _needsSecurity &&
        pendingSec != null &&
        _securityUuid == pendingSec.uuid &&
        client.findSecurityByUuid(pendingSec.uuid) == null;

    if (_isSecurityTrade) {
      final shares = _parseNum(_sharesCtrl.text);
      final price = _priceCtrl.text.trim().isEmpty ? null : _parseNum(_priceCtrl.text);
      if (shares == null || shares <= 0) return;
      if (parsedFees == null || parsedFees < 0 || parsedTaxes == null || parsedTaxes < 0) return;
      if (_priceCtrl.text.trim().isNotEmpty && (price == null || price < 0)) return;

      final portUuid = _portfolioUuid;
      final secInfo = _selectedSecurityInfo(client);
      final accUuid = _needsAccount ? _accountUuid : null;
      if (portUuid == null || client.findPortfolioByUuid(portUuid) == null || secInfo == null) {
        return;
      }

      final txCurr = _resolveTradeCurrency(client);
      final isCrossCurrency = !PortfolioClient.isSameCurrencyUnit(txCurr, secInfo.currencyCode);
      final pType = switch (_mode) {
        TransactionEditorMode.buy => PortfolioTransactionType.buy,
        TransactionEditorMode.sell => PortfolioTransactionType.sell,
        TransactionEditorMode.deliveryInbound => PortfolioTransactionType.deliveryInbound,
        _ => PortfolioTransactionType.deliveryOutbound,
      };

      double? explicitForexGrossAmount;
      if (isCrossCurrency && price != null && price > 0) {
        final candidate = shares * price;
        if (candidate > 1e-9) {
          explicitForexGrossAmount = candidate;
        }
      }

      setState(() => _isSaving = true);
      try {
        final isUpdating =
            _existingPortfolioTxUuid != null || _existingAccountTxUuid != null;
        if (isUpdating) {
          await crud.updateBuyOrSell(
            portfolioUuid: portUuid,
            accountUuid: accUuid,
            securityUuid: secInfo.uuid,
            date: _date,
            type: pType,
            shares: shares,
            totalAmount: amount,
            currencyCode: txCurr,
            fees: parsedFees,
            taxes: parsedTaxes,
            note: note,
            explicitForexGrossAmount: explicitForexGrossAmount,
            existingTxUuid: _existingPortfolioTxUuid,
            originalPortfolioUuid: _originalPortfolioUuid,
            originalAccountUuid: _originalAccountUuid,
            originalAccountTxUuid:
                _existingPortfolioTxUuid == null ? _existingAccountTxUuid : null,
            expectedEpoch: _openedEpoch,
            pendingNewSecurity: usePendingSec ? pendingSec : null,
          );
        } else {
          await crud.createBuyOrSell(
            portfolioUuid: portUuid,
            accountUuid: accUuid,
            securityUuid: secInfo.uuid,
            date: _date,
            type: pType,
            shares: shares,
            totalAmount: amount,
            currencyCode: txCurr,
            fees: parsedFees,
            taxes: parsedTaxes,
            note: note,
            explicitForexGrossAmount: explicitForexGrossAmount,
            pendingNewSecurity: usePendingSec ? pendingSec : null,
          );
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
    } else {
      final accUuid = _accountUuid;
      if (accUuid == null || client.findAccountByUuid(accUuid) == null) return;
      final supportsFeesAndTaxes = _mode == TransactionEditorMode.dividend;
      if (supportsFeesAndTaxes &&
          (parsedFees == null || parsedFees < 0 || parsedTaxes == null || parsedTaxes < 0)) {
        return;
      }

      // Never attach hidden _sharesCtrl from trade mode to non-dividend account transactions;
      // preserve existing dividend shares on edit AND PDF-extracted dividend shares on import.
      final double preservedDividendShares;
      if (_mode == TransactionEditorMode.dividend) {
        if (_existingAccountTxUuid != null &&
            _originalDividendSecurityUuid == _securityUuid &&
            _originalDividendShares > 0) {
          preservedDividendShares = _originalDividendShares;
        } else if (widget.existing == null &&
            widget.prefilledFromPdf != null &&
            widget.prefilledFromPdf!.mode == ParsedBrokerMode.dividend &&
            widget.prefilledFromPdf!.shares > 0) {
          preservedDividendShares = widget.prefilledFromPdf!.shares;
        } else {
          preservedDividendShares = 0.0;
        }
      } else {
        preservedDividendShares = 0.0;
      }

      setState(() => _isSaving = true);
      try {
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

        final isUpdating =
            _existingAccountTxUuid != null || _existingPortfolioTxUuid != null;
        if (isUpdating) {
          final sameAccountTxType =
              _existingAccountTxUuid != null && aType == _originalAccountTxType;
          await crud.updateAccountTransaction(
            accountUuid: accUuid,
            date: _date,
            type: aType,
            amount: amount,
            securityUuid: _mode == TransactionEditorMode.dividend ? _securityUuid : null,
            preserveSecurityUuid:
                sameAccountTxType && _mode != TransactionEditorMode.dividend,
            shares: _mode == TransactionEditorMode.dividend
                ? preservedDividendShares
                : (sameAccountTxType ? null : 0.0),
            fees: supportsFeesAndTaxes
                ? (parsedFees ?? 0.0)
                : (sameAccountTxType ? null : 0.0),
            taxes: supportsFeesAndTaxes
                ? (parsedTaxes ?? 0.0)
                : (sameAccountTxType ? null : 0.0),
            note: note,
            transferTargetAccountUuid:
                _mode == TransactionEditorMode.accountTransfer ? _targetAccountUuid : null,
            existingTxUuid: _existingAccountTxUuid,
            originalAccountUuid: _originalAccountUuid,
            originalPortfolioUuid: _originalPortfolioUuid,
            originalPortfolioTxUuid: _existingPortfolioTxUuid,
            expectedEpoch: _openedEpoch,
            pendingNewSecurity: usePendingSec ? pendingSec : null,
          );
        } else {
          await crud.createAccountTransaction(
            accountUuid: accUuid,
            date: _date,
            type: aType,
            amount: amount,
            securityUuid: _mode == TransactionEditorMode.dividend ? _securityUuid : null,
            shares: preservedDividendShares,
            fees: supportsFeesAndTaxes ? (parsedFees ?? 0.0) : 0.0,
            taxes: supportsFeesAndTaxes ? (parsedTaxes ?? 0.0) : 0.0,
            note: note,
            transferTargetAccountUuid:
                _mode == TransactionEditorMode.accountTransfer ? _targetAccountUuid : null,
            pendingNewSecurity: usePendingSec ? pendingSec : null,
          );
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

  Future<void> _confirmDelete() async {
    if (_isSaving) return;
    final portUuid = _originalPortfolioUuid;
    final pTxUuid = _existingPortfolioTxUuid;
    final accUuid = _originalAccountUuid;
    final aTxUuid = _existingAccountTxUuid;
    if ((portUuid == null || pTxUuid == null) && (accUuid == null || aTxUuid == null)) return;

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
      final crud = ref.read(portfolioCrudProvider);
      if (portUuid != null && pTxUuid != null) {
        await crud.deletePortfolioTransaction(portUuid, pTxUuid);
      } else if (accUuid != null && aTxUuid != null) {
        await crud.deleteAccountTransaction(accUuid, aTxUuid);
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
