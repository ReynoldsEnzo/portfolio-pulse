import 'package:flutter/foundation.dart' show VoidCallback;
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
      if (addedPendingSecurity != null) {
        client.securities.removeWhere((s) => s.uuid == addedPendingSecurity.uuid);
      }
    };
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
    PortfolioTransaction tx,
  ) {
    final rollback = _captureTransactionRollback(client, extraPortfolio: portfolio);
    portfolio.transactions.removeWhere((t) => t.uuid == tx.uuid);
    final cross = tx.crossEntry;
    if (cross != null) {
      if (cross.type == CrossEntryType.buySell && cross.accountUuid != null) {
        client
            .findAccountByUuid(cross.accountUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == cross.accountTransactionUuid);
      } else if (cross.type == CrossEntryType.portfolioTransfer) {
        final otherPortUuid = cross.portfolioFromTxUuid == tx.uuid
            ? cross.portfolioToUuid
            : cross.portfolioFromUuid;
        final otherTxUuid = cross.portfolioFromTxUuid == tx.uuid
            ? cross.portfolioToTxUuid
            : cross.portfolioFromTxUuid;
        client
            .findPortfolioByUuid(otherPortUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == otherTxUuid);
      }
    }
    return rollback;
  }

  static VoidCallback _deleteAccountTxInMemory(
    PortfolioClient client,
    Account account,
    AccountTransaction tx,
  ) {
    final rollback = _captureTransactionRollback(client, extraAccount: account);
    account.transactions.removeWhere((t) => t.uuid == tx.uuid);
    final cross = tx.crossEntry;
    if (cross != null) {
      if (cross.type == CrossEntryType.buySell && cross.portfolioUuid != null) {
        client
            .findPortfolioByUuid(cross.portfolioUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == cross.portfolioTransactionUuid);
      } else if (cross.type == CrossEntryType.accountTransfer) {
        final otherAccUuid =
            cross.accountFromTxUuid == tx.uuid ? cross.accountToUuid : cross.accountFromUuid;
        final otherTxUuid =
            cross.accountFromTxUuid == tx.uuid ? cross.accountToTxUuid : cross.accountFromTxUuid;
        client
            .findAccountByUuid(otherAccUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == otherTxUuid);
      }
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
    final addedPendingSec = pendingNewSecurity != null &&
        !client.securities.any((s) => s.uuid == pendingNewSecurity.uuid);
    final rollback = _captureTransactionRollback(
      client,
      extraPortfolio: portfolio,
      extraOriginalPortfolio: originalPortfolio,
      extraAccount: account,
      extraOriginalAccount: originalAccount,
      addedPendingSecurity: addedPendingSec ? pendingNewSecurity : null,
    );

    if (addedPendingSec) {
      client.securities.add(pendingNewSecurity);
    }

    if (existingTx != null) {
      final ownerPort = originalPortfolio ??
          client.portfolios
              .where((p) => p.transactions.any((t) => t.uuid == existingTx.uuid))
              .firstOrNull ??
          portfolio;
      _deletePortfolioTxInMemory(client, ownerPort, existingTx);
    } else if (originalAccountTx != null) {
      final ownerAcc = originalAccount ??
          client.accounts
              .where((a) => a.transactions.any((t) => t.uuid == originalAccountTx.uuid))
              .firstOrNull;
      if (ownerAcc != null) {
        _deleteAccountTxInMemory(client, ownerAcc, originalAccountTx);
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
        existingTx: existingTx,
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
      uuid: existingTx?.uuid,
      date: date,
      currencyCode: currencyCode,
      amountRaw: PpScale.doubleToAmount(totalAmount),
      sharesRaw: PpScale.doubleToShares(shares),
      type: type,
      securityUuid: security.uuid,
      note: note,
      source: existingTx?.source,
      units: units,
      updatedAt: DateTime.now(),
      preservedChildrenXml: existingTx?.preservedChildrenXml.toList(),
      preservedProtobufFields: existingTx?.preservedProtobufFields.toList(),
    );

    if ((type == PortfolioTransactionType.buy || type == PortfolioTransactionType.sell) &&
        account != null) {
      final aTx = AccountTransaction(
        date: date,
        currencyCode: currencyCode,
        amountRaw: PpScale.doubleToAmount(totalAmount),
        sharesRaw: PpScale.doubleToShares(shares),
        type: type == PortfolioTransactionType.buy
            ? AccountTransactionType.buy
            : AccountTransactionType.sell,
        securityUuid: security.uuid,
        note: note,
        source: existingTx?.source,
        updatedAt: DateTime.now(),
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: portfolio.uuid,
        portfolioTransactionUuid: pTx.uuid,
        accountUuid: account.uuid,
        accountTransactionUuid: aTx.uuid,
      );
      pTx.crossEntry = cross;
      aTx.crossEntry = cross;
      account.transactions.add(aTx);
    }

    portfolio.transactions.add(pTx);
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
        final addedPendingSec = pendingNewSecurity != null &&
            !client.securities.any((s) => s.uuid == pendingNewSecurity.uuid);
        final rollback = _captureTransactionRollback(
          client,
          extraOriginalPortfolio: originalPortfolio,
          extraAccount: account,
          extraOriginalAccount: originalAccount,
          extraTargetAccount: transferTargetAccount,
          addedPendingSecurity: addedPendingSec ? pendingNewSecurity : null,
        );

        if (addedPendingSec) {
          client.securities.add(pendingNewSecurity);
        }

        if (originalPortfolioTx != null) {
          final ownerPort = originalPortfolio ??
              client.portfolios
                  .where((p) => p.transactions.any((t) => t.uuid == originalPortfolioTx.uuid))
                  .firstOrNull;
          if (ownerPort != null) {
            _deletePortfolioTxInMemory(client, ownerPort, originalPortfolioTx);
          }
        } else if (existingTx != null) {
          final ownerAcc = originalAccount ??
              client.accounts
                  .where((a) => a.transactions.any((t) => t.uuid == existingTx.uuid))
                  .firstOrNull ??
              account;
          _deleteAccountTxInMemory(client, ownerAcc, existingTx);
        }

        final canPreserveAccountGross = existingTx != null &&
            type != AccountTransactionType.transferOut &&
            existingTx.type == type &&
            PortfolioClient.isSameCurrencyUnit(existingTx.currencyCode, account.currencyCode) &&
            existingTx.securityUuid == securityUuid &&
            existingTx.amountRaw == PpScale.doubleToAmount(amount) &&
            PpScale.doubleToAmount(existingTx.fees) == PpScale.doubleToAmount(fees) &&
            PpScale.doubleToAmount(existingTx.taxes) == PpScale.doubleToAmount(taxes) &&
            _isSameDay(existingTx.date, date);

        final units = <TransactionUnit>[
          if (canPreserveAccountGross)
            ...existingTx.units.where((u) => u.type == TransactionUnitType.grossValue),
          if (fees > 0)
            TransactionUnit(
              type: TransactionUnitType.fee,
              currencyCode: account.currencyCode,
              amountRaw: PpScale.doubleToAmount(fees),
            ),
          if (taxes > 0)
            TransactionUnit(
              type: TransactionUnitType.tax,
              currencyCode: account.currencyCode,
              amountRaw: PpScale.doubleToAmount(taxes),
            ),
        ];

        final tx = AccountTransaction(
          uuid: existingTx?.uuid,
          date: date,
          currencyCode: account.currencyCode,
          amountRaw: PpScale.doubleToAmount(amount),
          sharesRaw: PpScale.doubleToShares(shares),
          type: type,
          securityUuid: securityUuid,
          note: note,
          source: existingTx?.source,
          units: units,
          updatedAt: DateTime.now(),
          preservedChildrenXml: existingTx?.preservedChildrenXml.toList(),
          preservedProtobufFields: existingTx?.preservedProtobufFields.toList(),
        );

        if (type == AccountTransactionType.transferOut && transferTargetAccount != null) {
          final targetAmt = client.convertCurrency(
            amount,
            account.currencyCode,
            transferTargetAccount.currencyCode,
            date,
          );
          final inTx = AccountTransaction(
            date: date,
            currencyCode: transferTargetAccount.currencyCode,
            amountRaw: PpScale.doubleToAmount(targetAmt),
            type: AccountTransactionType.transferIn,
            note: note,
            updatedAt: DateTime.now(),
          );
          final cross = CrossEntryRef(
            type: CrossEntryType.accountTransfer,
            accountFromUuid: account.uuid,
            accountFromTxUuid: tx.uuid,
            accountToUuid: transferTargetAccount.uuid,
            accountToTxUuid: inTx.uuid,
          );
          tx.crossEntry = cross;
          inTx.crossEntry = cross;
          transferTargetAccount.transactions.add(inTx);
        }

        account.transactions.add(tx);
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

  Future<void> saveAccount(Account acc) => _runMutation(
        (client) => _upsertByMatch(client.accounts, acc, (a) => a.uuid == acc.uuid),
      );

  Future<void> savePortfolio(Portfolio port) => _runMutation(
        (client) => _upsertByMatch(client.portfolios, port, (p) => p.uuid == port.uuid),
      );

  Future<void> saveTaxonomy(Taxonomy tax) => _runMutation(
        (client) => _upsertByMatch(client.taxonomies, tax, (t) => t.id == tax.id),
      );

  Future<void> updateClassificationTargetWeight(Classification cls, int weightOutOf10000) =>
      _runMutation((_) {
        final prevWeight = cls.weight;
        cls.weight = weightOutOf10000.clamp(0, PpScale.weightFactor);
        return () => cls.weight = prevWeight;
      });

  Future<void> toggleVehicleAssignment(
    Classification cls,
    InvestmentVehicleType type,
    String vehicleUuid,
  ) =>
      _runMutation((_) {
        final prev = List<ClassificationAssignment>.of(cls.assignments);
        final idx = cls.assignments.indexWhere(
          (a) => a.vehicleType == type && a.vehicleUuid == vehicleUuid,
        );
        if (idx >= 0) {
          cls.assignments.removeAt(idx);
        } else {
          cls.assignments.add(ClassificationAssignment(vehicleType: type, vehicleUuid: vehicleUuid));
        }
        return () {
          cls.assignments
            ..clear()
            ..addAll(prev);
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
          if (sec == null || port == null) return null;

          final txDate = customDate ?? DateTime.now();
          final amount = customAmount ?? plan.amount;
          final fees = customFees ?? plan.fees;
          final txCurrency = acc?.currencyCode ?? sec.currencyCode;
          final secCurrency = sec.currencyCode;
          final isCrossCurrency = !PortfolioClient.isSameCurrencyUnit(txCurrency, secCurrency);
          final price = (customUnitPrice != null && customUnitPrice > 0)
              ? customUnitPrice
              : sec.latestPrice;
          final netForShares = (amount - fees - plan.taxes).clamp(0.0, double.infinity);
          final netInSecCurrency = isCrossCurrency
              ? client.convertCurrency(netForShares, txCurrency, secCurrency, txDate)
              : netForShares;
          final shares = customShares ?? (price > 0 ? netInSecCurrency / price : 0.0);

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
