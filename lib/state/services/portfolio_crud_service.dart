import 'package:flutter/foundation.dart' show VoidCallback;
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';

typedef ClientMutationRunner = Future<void> Function(
  VoidCallback? Function(PortfolioClient client) mutator, {
  bool persist,
  bool syncBackgroundAlerts,
  bool requestNotificationPermission,
});

/// Dedicated domain CRUD service executing atomic mutations with rollback capture
/// directly through an injected [ClientMutationRunner] (zero forwarding boilerplate
/// in [PortfolioController]).
class PortfolioCrudService {
  final ClientMutationRunner _runMutation;

  const PortfolioCrudService(this._runMutation);

  /// Lightweight in-memory runner for isolated domain unit tests (optionally
  /// simulating persistence failure to exercise rollback callbacks directly).
  factory PortfolioCrudService.inMemory(
    PortfolioClient client, {
    bool failPersist = false,
  }) {
    return PortfolioCrudService((
      mutator, {
      persist = true,
      syncBackgroundAlerts = false,
      requestNotificationPermission = false,
    }) async {
      final rollback = mutator(client);
      if (rollback == null) return;
      if (persist && failPersist) {
        rollback();
        throw StateError('Simulated persistence failure');
      }
    });
  }

  static VoidCallback _captureTransactionRollback(
    PortfolioClient client, {
    Portfolio? extraPortfolio,
    Portfolio? extraOriginalPortfolio,
    Account? extraAccount,
    Account? extraOriginalAccount,
    Account? extraTargetAccount,
    Security? addedPendingSecurity,
  }) {
    final portSnapshots = <Portfolio, List<PortfolioTransaction>>{
      for (final p in client.portfolios) p: List<PortfolioTransaction>.of(p.transactions),
    };
    for (final p in [extraPortfolio, extraOriginalPortfolio]) {
      if (p != null) {
        portSnapshots.putIfAbsent(p, () => List<PortfolioTransaction>.of(p.transactions));
      }
    }
    final accSnapshots = <Account, List<AccountTransaction>>{
      for (final a in client.accounts) a: List<AccountTransaction>.of(a.transactions),
    };
    for (final a in [extraAccount, extraOriginalAccount, extraTargetAccount]) {
      if (a != null) {
        accSnapshots.putIfAbsent(a, () => List<AccountTransaction>.of(a.transactions));
      }
    }
    final planSnapshots = <InvestmentPlan, List<String>>{
      for (final pl in client.plans) pl: List<String>.of(pl.transactionUuids),
    };
    return () {
      portSnapshots.forEach((p, txs) {
        p.transactions
          ..clear()
          ..addAll(txs);
      });
      accSnapshots.forEach((a, txs) {
        a.transactions
          ..clear()
          ..addAll(txs);
      });
      planSnapshots.forEach((pl, uuids) {
        pl.transactionUuids
          ..clear()
          ..addAll(uuids);
      });
      if (addedPendingSecurity != null) {
        client.securities.removeWhere((s) => s.uuid == addedPendingSecurity.uuid);
      }
    };
  }

  static void _prunePlanTransactionUuids(PortfolioClient client, Set<String> deletedUuids) {
    if (deletedUuids.isEmpty) return;
    for (final plan in client.plans) {
      plan.transactionUuids.removeWhere(deletedUuids.contains);
    }
  }

  static VoidCallback _upsertByMatch<T>(List<T> list, T item, bool Function(T) match) {
    final prev = List<T>.of(list);
    final idx = list.indexWhere(match);
    if (idx >= 0) {
      list[idx] = item;
    } else {
      list.add(item);
    }
    return () {
      list
        ..clear()
        ..addAll(prev);
    };
  }

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// Resolves the `GROSS_VALUE` units to attach to a [PortfolioTransaction], ensuring
  /// cross-currency trades always carry a consistent FX unit and edits never copy a
  /// stale old `GROSS_VALUE` unit verbatim onto changed amounts, currencies, or dates.
  static List<TransactionUnit> _resolvePortfolioGrossUnits({
    required PortfolioClient client,
    required Security security,
    required DateTime date,
    required PortfolioTransactionType type,
    required double shares,
    required double totalAmount,
    required String currencyCode,
    required double fees,
    required double taxes,
    TransactionUnit? explicitGrossValueUnit,
    PortfolioTransaction? existingTx,
  }) {
    if (explicitGrossValueUnit != null) {
      return <TransactionUnit>[explicitGrossValueUnit];
    }

    final isCrossCurrency = !PortfolioClient.isSameCurrencyUnit(currencyCode, security.currencyCode);
    final newGrossAmount = type.isPurchaseOrInbound
        ? (totalAmount - fees - taxes).clamp(0.0, double.infinity)
        : (totalAmount + fees + taxes).clamp(0.0, double.infinity);
    final newGrossAmountRaw = PpScale.doubleToAmount(newGrossAmount);

    final existingGrossList = existingTx?.units
            .where((u) => u.type == TransactionUnitType.grossValue)
            .toList() ??
        const <TransactionUnit>[];
    final existingGross = existingGrossList.isNotEmpty ? existingGrossList.last : null;

    if (existingTx != null && existingGross != null) {
      final sameCurrencies =
          PortfolioClient.isSameCurrencyUnit(existingGross.currencyCode, currencyCode) &&
              existingGross.forexCurrencyCode != null &&
              (isCrossCurrency
                  ? PortfolioClient.isSameCurrencyUnit(
                      existingGross.forexCurrencyCode!,
                      security.currencyCode,
                    )
                  : !PortfolioClient.isSameCurrencyUnit(
                      existingGross.forexCurrencyCode!,
                      currencyCode,
                    ));
      final unchangedEconomics = sameCurrencies &&
          existingTx.securityUuid == security.uuid &&
          existingTx.type == type &&
          existingGross.amountRaw == newGrossAmountRaw &&
          existingTx.sharesRaw == PpScale.doubleToShares(shares) &&
          _isSameDay(existingTx.date, date);
      if (unchangedEconomics) {
        return <TransactionUnit>[existingGross];
      }

      if (isCrossCurrency &&
          newGrossAmount > 1e-9 &&
          sameCurrencies &&
          existingTx.securityUuid == security.uuid &&
          _isSameDay(existingTx.date, date)) {
        final existingRate =
            (existingGross.exchangeRate != null && existingGross.exchangeRate! > 1e-9)
                ? existingGross.exchangeRate!
                : (existingGross.forexAmount != null &&
                        existingGross.forexAmount! > 1e-9 &&
                        existingGross.amount > 1e-9
                    ? existingGross.amount / existingGross.forexAmount!
                    : null);
        if (existingRate != null && existingRate > 1e-9) {
          final forexAmt = newGrossAmount / existingRate;
          if (forexAmt > 1e-9) {
            return <TransactionUnit>[
              TransactionUnit(
                type: TransactionUnitType.grossValue,
                currencyCode: currencyCode,
                amountRaw: newGrossAmountRaw,
                forexCurrencyCode: security.currencyCode,
                forexAmountRaw: PpScale.doubleToAmount(forexAmt),
                exchangeRate: existingRate,
              ),
            ];
          }
        }
      }
    }

    if (isCrossCurrency && newGrossAmount > 1e-9) {
      final forexAmt = client.convertCurrency(
        newGrossAmount,
        currencyCode,
        security.currencyCode,
        date,
      );
      if (forexAmt > 1e-9) {
        return <TransactionUnit>[
          TransactionUnit(
            type: TransactionUnitType.grossValue,
            currencyCode: currencyCode,
            amountRaw: newGrossAmountRaw,
            forexCurrencyCode: security.currencyCode,
            forexAmountRaw: PpScale.doubleToAmount(forexAmt),
            exchangeRate: newGrossAmount / forexAmt,
          ),
        ];
      }
    }

    return const <TransactionUnit>[];
  }

  static VoidCallback _deletePortfolioTxInMemory(
    PortfolioClient client,
    Portfolio portfolio,
    PortfolioTransaction tx, {
    bool prunePlans = true,
  }) {
    final resolvedPort = client.findPortfolioByUuid(portfolio.uuid) ??
        client.portfolios
            .where((p) => p.transactions.any((t) => t.uuid == tx.uuid))
            .firstOrNull;
    if (resolvedPort == null) {
      return _captureTransactionRollback(client);
    }
    var ownerPort = resolvedPort;
    var liveTx = ownerPort.transactions.where((t) => t.uuid == tx.uuid).firstOrNull;
    if (liveTx == null) {
      for (final p in client.portfolios) {
        final match = p.transactions.where((t) => t.uuid == tx.uuid).firstOrNull;
        if (match != null) {
          ownerPort = p;
          liveTx = match;
          break;
        }
      }
    }
    if (liveTx == null) {
      return _captureTransactionRollback(client);
    }

    final rollback = _captureTransactionRollback(client, extraPortfolio: ownerPort);
    final deletedUuids = <String>{liveTx.uuid};
    ownerPort.transactions.removeWhere((t) => t.uuid == liveTx!.uuid);
    final cross = liveTx.crossEntry;
    if (cross != null) {
      if (cross.type == CrossEntryType.buySell && cross.accountUuid != null) {
        if (cross.accountTransactionUuid != null) {
          deletedUuids.add(cross.accountTransactionUuid!);
        }
        client
            .findAccountByUuid(cross.accountUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == cross.accountTransactionUuid);
      } else if (cross.type == CrossEntryType.portfolioTransfer) {
        final otherPortUuid = cross.portfolioFromTxUuid == liveTx.uuid
            ? cross.portfolioToUuid
            : cross.portfolioFromUuid;
        final otherTxUuid = cross.portfolioFromTxUuid == liveTx.uuid
            ? cross.portfolioToTxUuid
            : cross.portfolioFromTxUuid;
        if (otherTxUuid != null) deletedUuids.add(otherTxUuid);
        client
            .findPortfolioByUuid(otherPortUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == otherTxUuid);
      }
    }
    if (prunePlans) {
      _prunePlanTransactionUuids(client, deletedUuids);
    }
    return rollback;
  }

  static VoidCallback _deleteAccountTxInMemory(
    PortfolioClient client,
    Account account,
    AccountTransaction tx, {
    bool prunePlans = true,
  }) {
    final resolvedAcc = client.findAccountByUuid(account.uuid) ??
        client.accounts
            .where((a) => a.transactions.any((t) => t.uuid == tx.uuid))
            .firstOrNull;
    if (resolvedAcc == null) {
      return _captureTransactionRollback(client);
    }
    var ownerAcc = resolvedAcc;
    var liveTx = ownerAcc.transactions.where((t) => t.uuid == tx.uuid).firstOrNull;
    if (liveTx == null) {
      for (final a in client.accounts) {
        final match = a.transactions.where((t) => t.uuid == tx.uuid).firstOrNull;
        if (match != null) {
          ownerAcc = a;
          liveTx = match;
          break;
        }
      }
    }
    if (liveTx == null) {
      return _captureTransactionRollback(client);
    }

    final rollback = _captureTransactionRollback(client, extraAccount: ownerAcc);
    final deletedUuids = <String>{liveTx.uuid};
    ownerAcc.transactions.removeWhere((t) => t.uuid == liveTx!.uuid);
    final cross = liveTx.crossEntry;
    if (cross != null) {
      if (cross.type == CrossEntryType.buySell && cross.portfolioUuid != null) {
        if (cross.portfolioTransactionUuid != null) {
          deletedUuids.add(cross.portfolioTransactionUuid!);
        }
        client
            .findPortfolioByUuid(cross.portfolioUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == cross.portfolioTransactionUuid);
      } else if (cross.type == CrossEntryType.accountTransfer) {
        final otherAccUuid =
            cross.accountFromTxUuid == liveTx.uuid ? cross.accountToUuid : cross.accountFromUuid;
        final otherTxUuid =
            cross.accountFromTxUuid == liveTx.uuid ? cross.accountToTxUuid : cross.accountFromTxUuid;
        if (otherTxUuid != null) deletedUuids.add(otherTxUuid);
        client
            .findAccountByUuid(otherAccUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == otherTxUuid);
      }
    }
    if (prunePlans) {
      _prunePlanTransactionUuids(client, deletedUuids);
    }
    return rollback;
  }

  static VoidCallback _applyBuyOrSellInMemory(
    PortfolioClient client, {
    required Portfolio portfolio,
    Account? account,
    required Security security,
    required DateTime date,
    required PortfolioTransactionType type,
    required double shares,
    required double totalAmount,
    required String currencyCode,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    TransactionUnit? grossValueUnit,
    PortfolioTransaction? existingTx,
    Portfolio? originalPortfolio,
    Account? originalAccount,
    AccountTransaction? originalAccountTx,
    Security? pendingNewSecurity,
  }) {
    if (fees < 0 || !fees.isFinite) {
      throw ArgumentError.value(fees, 'fees', 'Fees cannot be negative');
    }
    if (taxes < 0 || !taxes.isFinite) {
      throw ArgumentError.value(taxes, 'taxes', 'Taxes cannot be negative');
    }
    if (account != null && PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(account.uuid)) {
      throw ArgumentError.value(account.uuid, 'account', 'Cannot mutate synthetic envelope account');
    }
    final livePortfolio = client.findPortfolioByUuid(portfolio.uuid) ?? portfolio;
    final liveAccount = account != null ? (client.findAccountByUuid(account.uuid) ?? account) : null;
    final liveOriginalPortfolio = originalPortfolio != null
        ? client.findPortfolioByUuid(originalPortfolio.uuid)
        : null;
    final liveOriginalAccount = originalAccount != null
        ? client.findAccountByUuid(originalAccount.uuid)
        : null;
    final addedPendingSec = pendingNewSecurity != null &&
        !client.securities.any((s) => s.uuid == pendingNewSecurity.uuid);
    final rollback = _captureTransactionRollback(
      client,
      extraPortfolio: livePortfolio,
      extraOriginalPortfolio: liveOriginalPortfolio,
      extraAccount: liveAccount,
      extraOriginalAccount: liveOriginalAccount,
      addedPendingSecurity: addedPendingSec ? pendingNewSecurity : null,
    );

    if (addedPendingSec) {
      client.securities.add(pendingNewSecurity);
    }

    PortfolioTransaction? canonicalExistingTx = existingTx;
    AccountTransaction? existingPairedAccTx;
    CrossEntryRef? existingBuySellCross;
    if (existingTx != null) {
      final ownerPort = liveOriginalPortfolio ??
          client.portfolios
              .where((p) => p.transactions.any((t) => t.uuid == existingTx.uuid))
              .firstOrNull ??
          livePortfolio;
      canonicalExistingTx =
          ownerPort.transactions.where((t) => t.uuid == existingTx.uuid).firstOrNull ?? existingTx;
      final oldCross = canonicalExistingTx.crossEntry;
      if (oldCross != null &&
          oldCross.type == CrossEntryType.buySell &&
          oldCross.accountUuid != null &&
          oldCross.accountTransactionUuid != null) {
        existingBuySellCross = oldCross;
        final oldAcc = client.findAccountByUuid(oldCross.accountUuid);
        existingPairedAccTx = oldAcc?.transactions
            .where((t) => t.uuid == oldCross.accountTransactionUuid)
            .firstOrNull;
      }
      _deletePortfolioTxInMemory(client, ownerPort, canonicalExistingTx, prunePlans: false);
    } else if (originalAccountTx != null) {
      final ownerAcc = liveOriginalAccount ??
          client.accounts
              .where((a) => a.transactions.any((t) => t.uuid == originalAccountTx.uuid))
              .firstOrNull;
      if (ownerAcc != null) {
        _deleteAccountTxInMemory(client, ownerAcc, originalAccountTx, prunePlans: true);
      }
    }

    final units = <TransactionUnit>[
      ..._resolvePortfolioGrossUnits(
        client: client,
        security: security,
        date: date,
        type: type,
        shares: shares,
        totalAmount: totalAmount,
        currencyCode: currencyCode,
        fees: fees,
        taxes: taxes,
        explicitGrossValueUnit: grossValueUnit,
        existingTx: canonicalExistingTx,
      ),
      if (fees > 0)
        TransactionUnit(
          type: TransactionUnitType.fee,
          currencyCode: currencyCode,
          amountRaw: PpScale.doubleToAmount(fees),
        ),
      if (taxes > 0)
        TransactionUnit(
          type: TransactionUnitType.tax,
          currencyCode: currencyCode,
          amountRaw: PpScale.doubleToAmount(taxes),
        ),
    ];

    final pTx = PortfolioTransaction(
      uuid: canonicalExistingTx?.uuid,
      date: date,
      currencyCode: currencyCode,
      amountRaw: PpScale.doubleToAmount(totalAmount),
      sharesRaw: PpScale.doubleToShares(shares),
      type: type,
      securityUuid: security.uuid,
      note: note,
      source: canonicalExistingTx?.source,
      units: units,
      updatedAt: DateTime.now(),
      preservedChildrenXml: canonicalExistingTx?.preservedChildrenXml.toList(),
      preservedProtobufFields: canonicalExistingTx?.preservedProtobufFields.toList(),
    );

    final willHavePairedAccountTx =
        (type == PortfolioTransactionType.buy || type == PortfolioTransactionType.sell) &&
            liveAccount != null;
    if (willHavePairedAccountTx) {
      final newAmountRaw = PpScale.doubleToAmount(totalAmount);
      final preserveAccUnits = existingPairedAccTx != null &&
          PortfolioClient.isSameCurrencyUnit(existingPairedAccTx.currencyCode, currencyCode) &&
          existingPairedAccTx.amountRaw == newAmountRaw &&
          _isSameDay(existingPairedAccTx.date, date);
      final aTx = AccountTransaction(
        uuid: existingPairedAccTx?.uuid,
        date: date,
        currencyCode: currencyCode,
        amountRaw: newAmountRaw,
        sharesRaw: 0,
        type: type == PortfolioTransactionType.buy
            ? AccountTransactionType.buy
            : AccountTransactionType.sell,
        securityUuid: security.uuid,
        note: note,
        source: existingPairedAccTx?.source ?? canonicalExistingTx?.source,
        units: preserveAccUnits ? existingPairedAccTx.units.toList() : null,
        updatedAt: DateTime.now(),
        preservedChildrenXml: existingPairedAccTx?.preservedChildrenXml.toList(),
        preservedProtobufFields: existingPairedAccTx?.preservedProtobufFields.toList(),
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: livePortfolio.uuid,
        portfolioTransactionUuid: pTx.uuid,
        accountUuid: liveAccount.uuid,
        accountTransactionUuid: aTx.uuid,
        preservedChildrenXml: existingBuySellCross?.preservedChildrenXml.toList(),
      );
      pTx.crossEntry = cross;
      aTx.crossEntry = cross;
      liveAccount.transactions.add(aTx);
    } else if (existingPairedAccTx != null) {
      // Paired account tx was dropped (e.g., BUY edited into DELIVERY_INBOUND): prune its UUID.
      _prunePlanTransactionUuids(client, {existingPairedAccTx.uuid});
    }

    livePortfolio.transactions.add(pTx);
    return rollback;
  }

  Future<void> addBuyOrSell({
    required Portfolio portfolio,
    Account? account,
    required Security security,
    required DateTime date,
    required PortfolioTransactionType type,
    required double shares,
    required double totalAmount,
    required String currencyCode,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    TransactionUnit? grossValueUnit,
    PortfolioTransaction? existingTx,
    Portfolio? originalPortfolio,
    Account? originalAccount,
    AccountTransaction? originalAccountTx,
    Security? pendingNewSecurity,
    bool persist = true,
  }) =>
      _runMutation(
        (client) => _applyBuyOrSellInMemory(
          client,
          portfolio: portfolio,
          account: account,
          security: security,
          date: date,
          type: type,
          shares: shares,
          totalAmount: totalAmount,
          currencyCode: currencyCode,
          fees: fees,
          taxes: taxes,
          note: note,
          grossValueUnit: grossValueUnit,
          existingTx: existingTx,
          originalPortfolio: originalPortfolio,
          originalAccount: originalAccount,
          originalAccountTx: originalAccountTx,
          pendingNewSecurity: pendingNewSecurity,
        ),
        persist: persist,
      );

  Future<void> addAccountTransaction({
    required Account account,
    required DateTime date,
    required AccountTransactionType type,
    required double amount,
    String? securityUuid,
    double shares = 0.0,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    Account? transferTargetAccount,
    double? transferTargetAmount,
    AccountTransaction? existingTx,
    Account? originalAccount,
    Portfolio? originalPortfolio,
    PortfolioTransaction? originalPortfolioTx,
    Security? pendingNewSecurity,
  }) =>
      _runMutation((client) {
        if (fees < 0 || !fees.isFinite) {
          throw ArgumentError.value(fees, 'fees', 'Fees cannot be negative');
        }
        if (taxes < 0 || !taxes.isFinite) {
          throw ArgumentError.value(taxes, 'taxes', 'Taxes cannot be negative');
        }
        if (transferTargetAmount != null &&
            (!transferTargetAmount.isFinite || transferTargetAmount <= 0)) {
          throw ArgumentError.value(
            transferTargetAmount,
            'transferTargetAmount',
            'Transfer target amount must be finite and > 0',
          );
        }
        if (PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(account.uuid)) {
          throw ArgumentError.value(
            account.uuid,
            'account',
            'Cannot mutate synthetic envelope account',
          );
        }
        if (transferTargetAccount != null &&
            PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(transferTargetAccount.uuid)) {
          throw ArgumentError.value(
            transferTargetAccount.uuid,
            'transferTargetAccount',
            'Cannot transfer into synthetic envelope account',
          );
        }
        final liveAccount = client.findAccountByUuid(account.uuid) ?? account;
        final liveTargetAccount = transferTargetAccount != null
            ? (client.findAccountByUuid(transferTargetAccount.uuid) ?? transferTargetAccount)
            : null;
        final liveOriginalPortfolio = originalPortfolio != null
            ? client.findPortfolioByUuid(originalPortfolio.uuid)
            : null;
        final liveOriginalAccount = originalAccount != null
            ? client.findAccountByUuid(originalAccount.uuid)
            : null;
        final addedPendingSec = pendingNewSecurity != null &&
            !client.securities.any((s) => s.uuid == pendingNewSecurity.uuid);
        final rollback = _captureTransactionRollback(
          client,
          extraOriginalPortfolio: liveOriginalPortfolio,
          extraAccount: liveAccount,
          extraOriginalAccount: liveOriginalAccount,
          extraTargetAccount: liveTargetAccount,
          addedPendingSecurity: addedPendingSec ? pendingNewSecurity : null,
        );

        if (addedPendingSec) {
          client.securities.add(pendingNewSecurity);
        }

        AccountTransaction? canonicalExistingTx = existingTx;
        AccountTransaction? existingPairedInTx;
        CrossEntryRef? existingTransferCross;
        if (originalPortfolioTx != null) {
          final ownerPort = liveOriginalPortfolio ??
              client.portfolios
                  .where((p) => p.transactions.any((t) => t.uuid == originalPortfolioTx.uuid))
                  .firstOrNull;
          if (ownerPort != null) {
            _deletePortfolioTxInMemory(client, ownerPort, originalPortfolioTx, prunePlans: true);
          }
        } else if (existingTx != null) {
          final ownerAcc = liveOriginalAccount ??
              client.accounts
                  .where((a) => a.transactions.any((t) => t.uuid == existingTx.uuid))
                  .firstOrNull ??
              liveAccount;
          canonicalExistingTx =
              ownerAcc.transactions.where((t) => t.uuid == existingTx.uuid).firstOrNull ??
                  existingTx;
          final oldCross = canonicalExistingTx.crossEntry;
          if (oldCross != null &&
              oldCross.type == CrossEntryType.accountTransfer &&
              oldCross.accountToUuid != null &&
              oldCross.accountToTxUuid != null) {
            existingTransferCross = oldCross;
            final oldTarget = client.findAccountByUuid(oldCross.accountToUuid);
            existingPairedInTx = oldTarget?.transactions
                .where((t) => t.uuid == oldCross.accountToTxUuid)
                .firstOrNull;
          }
          _deleteAccountTxInMemory(client, ownerAcc, canonicalExistingTx, prunePlans: false);
        }

        final canPreserveAccountGross = canonicalExistingTx != null &&
            type != AccountTransactionType.transferOut &&
            canonicalExistingTx.type == type &&
            PortfolioClient.isSameCurrencyUnit(
              canonicalExistingTx.currencyCode,
              liveAccount.currencyCode,
            ) &&
            canonicalExistingTx.securityUuid == securityUuid &&
            canonicalExistingTx.amountRaw == PpScale.doubleToAmount(amount) &&
            PpScale.doubleToAmount(canonicalExistingTx.fees) == PpScale.doubleToAmount(fees) &&
            PpScale.doubleToAmount(canonicalExistingTx.taxes) == PpScale.doubleToAmount(taxes) &&
            _isSameDay(canonicalExistingTx.date, date);

        final units = <TransactionUnit>[
          if (canPreserveAccountGross)
            ...canonicalExistingTx.units.where((u) => u.type == TransactionUnitType.grossValue),
          if (fees > 0)
            TransactionUnit(
              type: TransactionUnitType.fee,
              currencyCode: liveAccount.currencyCode,
              amountRaw: PpScale.doubleToAmount(fees),
            ),
          if (taxes > 0)
            TransactionUnit(
              type: TransactionUnitType.tax,
              currencyCode: liveAccount.currencyCode,
              amountRaw: PpScale.doubleToAmount(taxes),
            ),
        ];

        final newAmountRaw = PpScale.doubleToAmount(amount);
        final tx = AccountTransaction(
          uuid: canonicalExistingTx?.uuid,
          date: date,
          currencyCode: liveAccount.currencyCode,
          amountRaw: newAmountRaw,
          sharesRaw: PpScale.doubleToShares(shares),
          type: type,
          securityUuid: securityUuid,
          note: note,
          source: canonicalExistingTx?.source,
          units: units,
          updatedAt: DateTime.now(),
          preservedChildrenXml: canonicalExistingTx?.preservedChildrenXml.toList(),
          preservedProtobufFields: canonicalExistingTx?.preservedProtobufFields.toList(),
        );

        if (type == AccountTransactionType.transferOut && liveTargetAccount != null) {
          final sameCurrency = PortfolioClient.isSameCurrencyUnit(
            liveAccount.currencyCode,
            liveTargetAccount.currencyCode,
          );
          final int targetAmtRaw;
          if (transferTargetAmount != null) {
            targetAmtRaw = PpScale.doubleToAmount(transferTargetAmount);
          } else if (sameCurrency) {
            targetAmtRaw = newAmountRaw;
          } else if (canonicalExistingTx != null &&
              existingPairedInTx != null &&
              PortfolioClient.isSameCurrencyUnit(
                canonicalExistingTx.currencyCode,
                liveAccount.currencyCode,
              ) &&
              PortfolioClient.isSameCurrencyUnit(
                existingPairedInTx.currencyCode,
                liveTargetAccount.currencyCode,
              )) {
            if (canonicalExistingTx.amountRaw == newAmountRaw) {
              // Preserve the exact real bank-credited destination amount on edits.
              targetAmtRaw = existingPairedInTx.amountRaw;
            } else if (_isSameDay(canonicalExistingTx.date, date) &&
                canonicalExistingTx.amount > 1e-9 &&
                existingPairedInTx.amount > 1e-9) {
              // Scale proportionally by the original real bank FX rate when amount changes on same day.
              final realRate = existingPairedInTx.amount / canonicalExistingTx.amount;
              targetAmtRaw = PpScale.doubleToAmount(amount * realRate);
            } else {
              targetAmtRaw = PpScale.doubleToAmount(
                client.convertCurrency(
                  amount,
                  liveAccount.currencyCode,
                  liveTargetAccount.currencyCode,
                  date,
                ),
              );
            }
          } else {
            final targetAmt = client.convertCurrency(
              amount,
              liveAccount.currencyCode,
              liveTargetAccount.currencyCode,
              date,
            );
            targetAmtRaw = PpScale.doubleToAmount(targetAmt);
          }

          final inTxDate = (canonicalExistingTx != null &&
                  existingPairedInTx != null &&
                  _isSameDay(canonicalExistingTx.date, date))
              ? existingPairedInTx.date
              : date;
          final preserveInUnits = existingPairedInTx != null &&
              existingPairedInTx.amountRaw == targetAmtRaw &&
              PortfolioClient.isSameCurrencyUnit(
                existingPairedInTx.currencyCode,
                liveTargetAccount.currencyCode,
              );
          final inTx = AccountTransaction(
            uuid: existingPairedInTx?.uuid,
            date: inTxDate,
            currencyCode: liveTargetAccount.currencyCode,
            amountRaw: targetAmtRaw,
            type: AccountTransactionType.transferIn,
            note: note,
            source: existingPairedInTx?.source ?? canonicalExistingTx?.source,
            units: preserveInUnits ? existingPairedInTx.units.toList() : null,
            updatedAt: DateTime.now(),
            preservedChildrenXml: existingPairedInTx?.preservedChildrenXml.toList(),
            preservedProtobufFields: existingPairedInTx?.preservedProtobufFields.toList(),
          );
          final cross = CrossEntryRef(
            type: CrossEntryType.accountTransfer,
            accountFromUuid: liveAccount.uuid,
            accountFromTxUuid: tx.uuid,
            accountToUuid: liveTargetAccount.uuid,
            accountToTxUuid: inTx.uuid,
            preservedChildrenXml: existingTransferCross?.preservedChildrenXml.toList(),
          );
          tx.crossEntry = cross;
          inTx.crossEntry = cross;
          liveTargetAccount.transactions.add(inTx);
        } else if (existingPairedInTx != null) {
          _prunePlanTransactionUuids(client, {existingPairedInTx.uuid});
        }

        liveAccount.transactions.add(tx);
        return rollback;
      });

  Future<void> deletePortfolioTransaction(
    Portfolio portfolio,
    PortfolioTransaction tx, {
    bool persist = true,
  }) =>
      _runMutation(
        (client) => _deletePortfolioTxInMemory(client, portfolio, tx),
        persist: persist,
      );

  Future<void> deleteAccountTransaction(
    Account account,
    AccountTransaction tx, {
    bool persist = true,
  }) =>
      _runMutation(
        (client) => _deleteAccountTxInMemory(client, account, tx),
        persist: persist,
      );

  Future<void> saveSecurity(Security sec, {bool persist = true}) => _runMutation(
        (client) => _upsertByMatch(client.securities, sec, (s) => s.uuid == sec.uuid),
        persist: persist,
      );

  Future<void> upsertSecurityPrice(Security sec, DateTime date, double price) => _runMutation((_) {
        final rollback = sec.capturePriceSnapshot();
        sec.upsertPrice(date, price);
        return rollback;
      });

  Future<void> saveAccount(Account acc) => _runMutation((client) {
        final existing = client.findAccountByUuid(acc.uuid);
        if (existing != null &&
            existing.transactions.isNotEmpty &&
            !PortfolioClient.isSameCurrencyUnit(existing.currencyCode, acc.currencyCode)) {
          throw StateError(
            'Cannot change currency of "${existing.name}" from ${existing.currencyCode} '
            'to ${acc.currencyCode} while it has ${existing.transactions.length} transaction(s).',
          );
        }
        return _upsertByMatch(client.accounts, acc, (a) => a.uuid == acc.uuid);
      });

  Future<void> savePortfolio(Portfolio port) => _runMutation(
        (client) => _upsertByMatch(client.portfolios, port, (p) => p.uuid == port.uuid),
      );

  Future<void> saveTaxonomy(Taxonomy tax) => _runMutation(
        (client) => _upsertByMatch(client.taxonomies, tax, (t) => t.id == tax.id),
      );

  /// Atomically appends [child] to [parent.children] with full rollback on save failure.
  Future<void> addClassification(Classification parent, Classification child) => _runMutation((_) {
        final prev = List<Classification>.of(parent.children);
        parent.children.add(child);
        return () {
          parent.children
            ..clear()
            ..addAll(prev);
        };
      });

  Future<void> updateClassificationTargetWeight(Classification cls, int weightOutOf10000) =>
      _runMutation((_) {
        final prevWeight = cls.weight;
        cls.weight = weightOutOf10000.clamp(0, PpScale.weightFactor);
        return () => cls.weight = prevWeight;
      });

  static bool _classificationTreeContains(
    Classification root,
    Classification target, [
    Set<Classification>? visited,
  ]) {
    final seen = visited ?? Set<Classification>.identity();
    if (!seen.add(root)) return false;
    if (identical(root, target) || root.id == target.id) return true;
    for (final c in root.children) {
      if (_classificationTreeContains(c, target, seen)) return true;
    }
    return false;
  }

  static void _collectAllClassifications(
    Classification node,
    List<Classification> out, [
    Set<Classification>? visited,
  ]) {
    final seen = visited ?? Set<Classification>.identity();
    if (!seen.add(node)) return;
    out.add(node);
    for (final c in node.children) {
      _collectAllClassifications(c, out, seen);
    }
  }

  Future<void> toggleVehicleAssignment(
    Classification cls,
    InvestmentVehicleType type,
    String vehicleUuid,
  ) =>
      _runMutation((client) {
        final idx = cls.assignments.indexWhere(
          (a) => a.vehicleType == type && a.vehicleUuid == vehicleUuid,
        );
        if (idx >= 0) {
          final prev = List<ClassificationAssignment>.of(cls.assignments);
          cls.assignments.removeAt(idx);
          return () {
            cls.assignments
              ..clear()
              ..addAll(prev);
          };
        }

        // Locate owning taxonomy so total weight for (type, vehicleUuid) never exceeds 100%.
        Taxonomy? owningTaxonomy;
        for (final t in client.taxonomies) {
          if (_classificationTreeContains(t.root, cls)) {
            owningTaxonomy = t;
            break;
          }
        }

        final affected = <Classification>[];
        if (owningTaxonomy != null) {
          _collectAllClassifications(owningTaxonomy.root, affected);
        } else {
          affected.add(cls);
        }

        final snapshots = <Classification, List<ClassificationAssignment>>{
          for (final node in affected) node: List<ClassificationAssignment>.of(node.assignments),
        };

        int existingOtherWeight = 0;
        for (final node in affected) {
          if (identical(node, cls) || node.id == cls.id) continue;
          for (final a in node.assignments) {
            if (a.vehicleType == type && a.vehicleUuid == vehicleUuid) {
              existingOtherWeight += a.weight;
            }
          }
        }

        final int newWeight;
        if (existingOtherWeight >= PpScale.weightFactor) {
          // Vehicle is already 100%+ assigned in sibling classifications -> reassign it cleanly
          // to [cls] by removing sibling assignments in the same taxonomy (no >100% double-counting).
          for (final node in affected) {
            if (identical(node, cls) || node.id == cls.id) continue;
            node.assignments.removeWhere(
              (a) => a.vehicleType == type && a.vehicleUuid == vehicleUuid,
            );
          }
          newWeight = PpScale.weightFactor;
        } else {
          // Assign only the remaining unallocated weight (100% - existingOtherWeight).
          newWeight = PpScale.weightFactor - existingOtherWeight;
        }

        cls.assignments.add(
          ClassificationAssignment(
            vehicleType: type,
            vehicleUuid: vehicleUuid,
            weight: newWeight,
          ),
        );

        return () {
          snapshots.forEach((node, prevList) {
            node.assignments
              ..clear()
              ..addAll(prevList);
          });
        };
      });

  Future<void> saveWatchlist(Watchlist watchlist, {int? replaceIndex}) => _runMutation((client) {
        final prev = List<Watchlist>.of(client.watchlists);
        final prevInternalId = watchlist.internalId;
        if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < client.watchlists.length) {
          watchlist.internalId = client.watchlists[replaceIndex].internalId;
          client.watchlists[replaceIndex] = watchlist;
        } else {
          client.watchlists.add(watchlist);
        }
        return () {
          watchlist.internalId = prevInternalId;
          client.watchlists
            ..clear()
            ..addAll(prev);
        };
      });

  Future<void> deleteWatchlist(int index) => _runMutation((client) {
        if (index < 0 || index >= client.watchlists.length) return null;
        final prev = List<Watchlist>.of(client.watchlists);
        client.watchlists.removeAt(index);
        return () {
          client.watchlists
            ..clear()
            ..addAll(prev);
        };
      });

  Future<void> saveInvestmentPlan(
    InvestmentPlan plan, {
    int? replaceIndex,
    bool requestNotificationPermission = true,
  }) =>
      _runMutation(
        (client) {
          final prev = List<InvestmentPlan>.of(client.plans);
          final prevInternalId = plan.internalId;
          if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < client.plans.length) {
            plan.internalId = client.plans[replaceIndex].internalId;
            client.plans[replaceIndex] = plan;
          } else {
            client.plans.add(plan);
          }
          return () {
            plan.internalId = prevInternalId;
            client.plans
              ..clear()
              ..addAll(prev);
          };
        },
        syncBackgroundAlerts: true,
        requestNotificationPermission: requestNotificationPermission,
      );

  /// Executes [plan] (including cross-currency FX conversion & `GROSS_VALUE` unit
  /// preservation), persists atomically with full rollback on error, and refreshes
  /// background DCA alerts.
  Future<void> executeInvestmentPlanNow(
    InvestmentPlan plan, {
    double? customAmount,
    double? customUnitPrice,
    double? customShares,
    double? customFees,
    DateTime? customDate,
  }) =>
      _runMutation(
        (client) {
          final sec = client.findSecurityByUuid(plan.securityUuid);
          final port = client.findPortfolioByUuid(plan.portfolioUuid);
          final acc = client.findAccountByUuid(plan.accountUuid);
          if (sec == null || port == null) {
            throw StateError(
              'Cannot execute investment plan "${plan.name}": '
              'a valid security and portfolio are required.',
            );
          }

          final txDate = customDate ?? DateTime.now();
          final amount = customAmount ?? plan.amount;
          final fees = customFees ?? plan.fees;
          if (!amount.isFinite || amount <= 0) {
            throw ArgumentError.value(amount, 'customAmount', 'Plan amount must be greater than 0');
          }
          if (!fees.isFinite || fees < 0) {
            throw ArgumentError.value(fees, 'customFees', 'Fees cannot be negative');
          }
          if (customUnitPrice != null && (!customUnitPrice.isFinite || customUnitPrice <= 0)) {
            throw ArgumentError.value(
              customUnitPrice,
              'customUnitPrice',
              'Unit price must be greater than 0',
            );
          }
          if (customShares != null && (!customShares.isFinite || customShares <= 0)) {
            throw ArgumentError.value(
              customShares,
              'customShares',
              'Shares must be greater than 0',
            );
          }

          final txCurrency = acc?.currencyCode ?? sec.currencyCode;
          final secCurrency = sec.currencyCode;
          final isCrossCurrency = !PortfolioClient.isSameCurrencyUnit(txCurrency, secCurrency);
          final price = (customUnitPrice != null && customUnitPrice > 0)
              ? customUnitPrice
              : sec.latestPrice;
          if (customShares == null && (!price.isFinite || price <= 0)) {
            throw StateError(
              'Cannot execute investment plan "${plan.name}": '
              'missing a positive unit price for ${sec.name}.',
            );
          }
          final netForShares = (amount - fees - plan.taxes).clamp(0.0, double.infinity);
          final netInSecCurrency = isCrossCurrency
              ? client.convertCurrency(netForShares, txCurrency, secCurrency, txDate)
              : netForShares;
          final shares = customShares ?? (netInSecCurrency / price);
          if (!shares.isFinite || shares <= 0) {
            throw StateError(
              'Cannot execute investment plan "${plan.name}": '
              'computed shares must be greater than 0.',
            );
          }

          final grossValueUnit = (isCrossCurrency && netForShares > 0 && netInSecCurrency > 0)
              ? TransactionUnit(
                  type: TransactionUnitType.grossValue,
                  currencyCode: txCurrency,
                  amountRaw: PpScale.doubleToAmount(netForShares),
                  forexCurrencyCode: secCurrency,
                  forexAmountRaw: PpScale.doubleToAmount(netInSecCurrency),
                  exchangeRate: netForShares / netInSecCurrency,
                )
              : null;

          final prevPlanTxUuids = List<String>.of(plan.transactionUuids);
          VoidCallback? priceRollback;
          if (customUnitPrice != null && customUnitPrice > 0) {
            priceRollback = sec.capturePriceSnapshot();
            sec.upsertPrice(txDate, customUnitPrice);
          }

          final txRollback = _applyBuyOrSellInMemory(
            client,
            portfolio: port,
            account: acc,
            security: sec,
            date: txDate,
            type: acc != null
                ? PortfolioTransactionType.buy
                : PortfolioTransactionType.deliveryInbound,
            shares: shares,
            totalAmount: amount,
            currencyCode: txCurrency,
            fees: fees,
            taxes: plan.taxes,
            note: 'Plan DCA : ${plan.name}',
            grossValueUnit: grossValueUnit,
          );
          if (port.transactions.isNotEmpty) {
            plan.transactionUuids.add(port.transactions.last.uuid);
          }

          return () {
            txRollback();
            priceRollback?.call();
            plan.transactionUuids
              ..clear()
              ..addAll(prevPlanTxUuids);
          };
        },
        syncBackgroundAlerts: true,
      );
}
