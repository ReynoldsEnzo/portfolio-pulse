import 'package:flutter/foundation.dart' show VoidCallback;
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';

typedef ClientMutationRunner = Future<void> Function(
  VoidCallback? Function(PortfolioClient client) mutator, {
  bool persist,
  bool syncBackgroundAlerts,
  bool requestNotificationPermission,
});

/// Immutable value descriptor for creating a new [Security] atomically inside
/// a transaction mutation (e.g. broker PDF import of an unknown ISIN), avoiding
/// passing mutable domain objects across async UI boundaries.
class SecurityDraft {
  final String uuid;
  final String name;
  final String currencyCode;
  final String? isin;
  final String? wkn;
  final String? tickerSymbol;
  final String? note;
  final String? feed;
  final String? feedUrl;
  final String? latestFeed;
  final String? latestFeedUrl;
  final String? onlineId;
  final double? initialPrice;
  final DateTime? initialPriceDate;

  const SecurityDraft({
    required this.uuid,
    required this.name,
    this.currencyCode = 'EUR',
    this.isin,
    this.wkn,
    this.tickerSymbol,
    this.note,
    this.feed = 'YAHOO',
    this.feedUrl,
    this.latestFeed,
    this.latestFeedUrl,
    this.onlineId,
    this.initialPrice,
    this.initialPriceDate,
  });

  Security toSecurity() {
    final sec = Security(
      uuid: uuid,
      onlineId: onlineId,
      name: name,
      currencyCode: currencyCode,
      isin: isin,
      wkn: wkn,
      tickerSymbol: tickerSymbol,
      note: note,
      feed: feed,
      feedUrl: feedUrl,
      latestFeed: latestFeed,
      latestFeedUrl: latestFeedUrl,
      updatedAt: DateTime.now(),
    );
    if (initialPrice != null && initialPrice!.isFinite && initialPrice! > 0) {
      sec.upsertPrice(initialPriceDate ?? DateTime.now(), initialPrice!);
    }
    return sec;
  }
}

/// Dedicated domain CRUD service executing atomic mutations with rollback capture
/// directly through an injected [ClientMutationRunner].
///
/// Architectural guarantees:
/// 1. Every public method accepts UUIDs/IDs and immutable value fields (never mutable
///    domain entities) and resolves live entities inside `_runMutation((client) => ...)`.
/// 2. Explicit `createX` vs. fail-closed `updateX` operations: `updateX` throws
///    [StateError] if the target does not exist or if [expectedEpoch] has advanced
///    (no silent duplication of plans/watchlists, no resurrecting deleted records).
/// 3. All domain preconditions (`shares > 0`, `amount > 0`, `fees + taxes < totalAmount`,
///    `.isFinite`, currency locks) are validated upfront BEFORE mutating any list.
/// 4. Every update patches the live canonical object verbatim, preserving any field,
///    unit (`TAX`, `FEE`, `GROSS_VALUE`), or link (`securityUuid`, `referenceAccountUuid`,
///    `accountUuid`) that the caller did not explicitly modify.
class PortfolioCrudService {
  final ClientMutationRunner _runMutation;
  final int Function()? _epochProvider;

  const PortfolioCrudService(
    this._runMutation, {
    int Function()? currentEpoch,
  }) : _epochProvider = currentEpoch;

  /// Current session epoch when bound to a [PortfolioController], or `null` in
  /// standalone in-memory test harnesses.
  int? get currentEpoch => _epochProvider?.call();

  /// Lightweight in-memory runner for isolated domain unit tests (optionally
  /// simulating persistence failure to exercise rollback callbacks directly).
  factory PortfolioCrudService.inMemory(
    PortfolioClient client, {
    bool failPersist = false,
    int Function()? currentEpoch,
  }) {
    return PortfolioCrudService(
      (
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
      },
      currentEpoch: currentEpoch,
    );
  }

  void _assertExpectedEpoch(int? expectedEpoch) {
    if (expectedEpoch != null && _epochProvider != null) {
      final actual = _epochProvider();
      if (actual != expectedEpoch) {
        throw StateError(
          'Portfolio was reloaded while editing (expected epoch $expectedEpoch, '
          'current epoch $actual). Please reopen and retry.',
        );
      }
    }
  }

  static bool _securityHasTransactions(PortfolioClient client, String securityUuid) {
    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        if (tx.securityUuid == securityUuid) return true;
      }
    }
    for (final a in client.accounts) {
      for (final tx in a.transactions) {
        if (tx.securityUuid == securityUuid) return true;
      }
    }
    return false;
  }

  static VoidCallback _captureTransactionRollback(
    PortfolioClient client, {
    String? addedPendingSecurityUuid,
  }) {
    final portSnapshots = <Portfolio, List<PortfolioTransaction>>{
      for (final p in client.portfolios) p: List<PortfolioTransaction>.of(p.transactions),
    };
    final accSnapshots = <Account, List<AccountTransaction>>{
      for (final a in client.accounts) a: List<AccountTransaction>.of(a.transactions),
    };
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
      if (addedPendingSecurityUuid != null) {
        client.securities.removeWhere((s) => s.uuid == addedPendingSecurityUuid);
      }
    };
  }

  static void _prunePlanTransactionUuids(PortfolioClient client, Set<String> deletedUuids) {
    if (deletedUuids.isEmpty) return;
    for (final plan in client.plans) {
      plan.transactionUuids.removeWhere(deletedUuids.contains);
    }
  }

  static VoidCallback _replaceAt<T>(List<T> list, int index, T item) {
    final prev = List<T>.of(list);
    list[index] = item;
    return () {
      list
        ..clear()
        ..addAll(prev);
    };
  }

  static VoidCallback _append<T>(List<T> list, T item) {
    final prev = List<T>.of(list);
    list.add(item);
    return () {
      list
        ..clear()
        ..addAll(prev);
    };
  }

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// Resolves FEE or TAX units for an edited or new transaction.
  ///
  /// - When [requestedAmount] is `null` (caller/UI mode does not edit this unit
  ///   type), existing units of [unitType] on [existingUnits] are preserved verbatim.
  /// - When [requestedAmount] matches the sum of existing units of [unitType] in
  ///   the same currency, the existing unit objects (including forex metadata &
  ///   preserved XML/protobuf fields) are preserved verbatim.
  static List<TransactionUnit> _resolveFeeOrTaxUnits({
    required TransactionUnitType unitType,
    required double? requestedAmount,
    required String currencyCode,
    required List<TransactionUnit>? existingUnits,
    required String? existingTxCurrency,
  }) {
    final existingOfType = existingUnits?.where((u) => u.type == unitType).toList() ??
        const <TransactionUnit>[];
    if (requestedAmount == null) {
      return existingOfType;
    }
    if (requestedAmount <= 0) {
      return const <TransactionUnit>[];
    }
    final requestedRaw = PpScale.doubleToAmount(requestedAmount);
    if (existingOfType.isNotEmpty &&
        existingTxCurrency != null &&
        PortfolioClient.isSameCurrencyUnit(existingTxCurrency, currencyCode)) {
      final existingSumRaw = existingOfType.fold<int>(0, (s, u) => s + u.amountRaw);
      if (existingSumRaw == requestedRaw) {
        return existingOfType;
      }
    }
    return <TransactionUnit>[
      TransactionUnit(
        type: unitType,
        currencyCode: currencyCode,
        amountRaw: requestedRaw,
      ),
    ];
  }

  static TransactionUnit? _findMatchingGrossUnit(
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
    double? explicitForexGrossAmount,
    PortfolioTransaction? existingTx,
  }) {
    final isCrossCurrency = !PortfolioClient.isSameCurrencyUnit(currencyCode, security.currencyCode);
    final newGrossAmount = type.isPurchaseOrInbound
        ? (totalAmount - fees - taxes).clamp(0.0, double.infinity)
        : (totalAmount + fees + taxes).clamp(0.0, double.infinity);
    final newGrossAmountRaw = PpScale.doubleToAmount(newGrossAmount);

    if (explicitForexGrossAmount != null &&
        isCrossCurrency &&
        newGrossAmount > 1e-9 &&
        explicitForexGrossAmount > 1e-9) {
      final forexAmtRaw = PpScale.doubleToAmount(explicitForexGrossAmount);
      final matchingOld = existingTx != null && existingTx.securityUuid == security.uuid
          ? _findMatchingGrossUnit(existingTx, currencyCode, security.currencyCode)
          : null;
      final preserveMetadata = matchingOld != null &&
          matchingOld.amountRaw == newGrossAmountRaw &&
          matchingOld.forexAmountRaw == forexAmtRaw;
      return <TransactionUnit>[
        TransactionUnit(
          type: TransactionUnitType.grossValue,
          currencyCode: currencyCode,
          amountRaw: newGrossAmountRaw,
          forexCurrencyCode: security.currencyCode,
          forexAmountRaw: forexAmtRaw,
          exchangeRate: newGrossAmount / explicitForexGrossAmount,
          preservedChildrenXml:
              preserveMetadata ? matchingOld.preservedChildrenXml.toList() : null,
          preservedProtobufFields:
              preserveMetadata ? matchingOld.preservedProtobufFields.toList() : null,
        ),
      ];
    }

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

  static VoidCallback? _deletePortfolioTxInMemory(
    PortfolioClient client,
    String portfolioUuid,
    String txUuid, {
    bool prunePlans = true,
  }) {
    final resolvedPort = client.findPortfolioByUuid(portfolioUuid) ??
        client.portfolios
            .where((p) => p.transactions.any((t) => t.uuid == txUuid))
            .firstOrNull;
    if (resolvedPort == null) return null;

    var ownerPort = resolvedPort;
    var liveTx = ownerPort.transactions.where((t) => t.uuid == txUuid).firstOrNull;
    if (liveTx == null) {
      for (final p in client.portfolios) {
        final match = p.transactions.where((t) => t.uuid == txUuid).firstOrNull;
        if (match != null) {
          ownerPort = p;
          liveTx = match;
          break;
        }
      }
    }
    if (liveTx == null) return null;

    final rollback = _captureTransactionRollback(client);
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

  static VoidCallback? _deleteAccountTxInMemory(
    PortfolioClient client,
    String accountUuid,
    String txUuid, {
    bool prunePlans = true,
  }) {
    final resolvedAcc = client.findAccountByUuid(accountUuid) ??
        client.accounts
            .where((a) => a.transactions.any((t) => t.uuid == txUuid))
            .firstOrNull;
    if (resolvedAcc == null) return null;

    var ownerAcc = resolvedAcc;
    var liveTx = ownerAcc.transactions.where((t) => t.uuid == txUuid).firstOrNull;
    if (liveTx == null) {
      for (final a in client.accounts) {
        final match = a.transactions.where((t) => t.uuid == txUuid).firstOrNull;
        if (match != null) {
          ownerAcc = a;
          liveTx = match;
          break;
        }
      }
    }
    if (liveTx == null) return null;

    final rollback = _captureTransactionRollback(client);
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
    required String portfolioUuid,
    String? accountUuid,
    required String securityUuid,
    required DateTime date,
    required PortfolioTransactionType type,
    required double shares,
    required double totalAmount,
    required String currencyCode,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    double? explicitForexGrossAmount,
    String? existingTxUuid,
    String? originalPortfolioUuid,
    String? originalAccountUuid,
    String? originalAccountTxUuid,
    SecurityDraft? pendingNewSecurity,
  }) {
    // -------------------------------------------------------------------------
    // 1. Validate ALL preconditions upfront BEFORE touching any list in memory.
    // -------------------------------------------------------------------------
    if (!shares.isFinite || shares <= 0) {
      throw ArgumentError.value(shares, 'shares', 'Shares must be finite and > 0');
    }
    if (!totalAmount.isFinite || totalAmount <= 0) {
      throw ArgumentError.value(totalAmount, 'totalAmount', 'Total amount must be finite and > 0');
    }
    if (!fees.isFinite || fees < 0) {
      throw ArgumentError.value(fees, 'fees', 'Fees must be finite and >= 0');
    }
    if (!taxes.isFinite || taxes < 0) {
      throw ArgumentError.value(taxes, 'taxes', 'Taxes must be finite and >= 0');
    }
    if (type.isPurchaseOrInbound && fees + taxes >= totalAmount) {
      throw ArgumentError(
        'Fees ($fees) + taxes ($taxes) must be strictly less than totalAmount ($totalAmount) '
        'for ${type.xmlName} transactions.',
      );
    }
    if (explicitForexGrossAmount != null &&
        (!explicitForexGrossAmount.isFinite || explicitForexGrossAmount <= 0)) {
      throw ArgumentError.value(
        explicitForexGrossAmount,
        'explicitForexGrossAmount',
        'Explicit forex gross amount must be finite and > 0',
      );
    }
    if (accountUuid != null &&
        PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(accountUuid)) {
      throw ArgumentError.value(
        accountUuid,
        'accountUuid',
        'Cannot mutate synthetic envelope account',
      );
    }

    final livePortfolio = client.findPortfolioByUuid(portfolioUuid);
    if (livePortfolio == null) {
      throw StateError('Portfolio not found: $portfolioUuid');
    }
    final liveAccount = accountUuid != null ? client.findAccountByUuid(accountUuid) : null;
    if (accountUuid != null && liveAccount == null) {
      throw StateError('Account not found: $accountUuid');
    }

    final existingSecurity = client.findSecurityByUuid(securityUuid);
    final shouldAddPendingSec = pendingNewSecurity != null &&
        client.findSecurityByUuid(pendingNewSecurity.uuid) == null;
    if (existingSecurity == null &&
        !(shouldAddPendingSec && pendingNewSecurity.uuid == securityUuid)) {
      throw StateError('Security not found: $securityUuid');
    }

    final liveOriginalPortfolio = client.findPortfolioByUuid(originalPortfolioUuid);
    final liveOriginalAccount = client.findAccountByUuid(originalAccountUuid);

    // Resolve and verify any existing transaction target BEFORE mutating any list
    // so editing a deleted transaction fails closed instead of silently resurrecting it.
    Portfolio? existingOwnerPort;
    PortfolioTransaction? canonicalExistingTx;
    AccountTransaction? existingPairedAccTx;
    CrossEntryRef? existingBuySellCross;
    if (existingTxUuid != null) {
      existingOwnerPort = (liveOriginalPortfolio != null &&
              liveOriginalPortfolio.transactions.any((t) => t.uuid == existingTxUuid))
          ? liveOriginalPortfolio
          : client.portfolios
              .where((p) => p.transactions.any((t) => t.uuid == existingTxUuid))
              .firstOrNull;
      canonicalExistingTx =
          existingOwnerPort?.transactions.where((t) => t.uuid == existingTxUuid).firstOrNull;
      if (canonicalExistingTx == null) {
        throw StateError('Portfolio transaction not found: $existingTxUuid');
      }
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
    }

    Account? existingOriginalAcc;
    if (existingTxUuid == null && originalAccountTxUuid != null) {
      existingOriginalAcc = (liveOriginalAccount != null &&
              liveOriginalAccount.transactions.any((t) => t.uuid == originalAccountTxUuid))
          ? liveOriginalAccount
          : client.accounts
              .where((a) => a.transactions.any((t) => t.uuid == originalAccountTxUuid))
              .firstOrNull;
      if (existingOriginalAcc == null) {
        throw StateError('Original account transaction not found: $originalAccountTxUuid');
      }
    }

    // -------------------------------------------------------------------------
    // 2. All preconditions passed — capture rollback and apply mutations.
    // -------------------------------------------------------------------------
    final rollback = _captureTransactionRollback(
      client,
      addedPendingSecurityUuid: shouldAddPendingSec ? pendingNewSecurity.uuid : null,
    );

    Security? addedSecurity;
    if (shouldAddPendingSec) {
      addedSecurity = pendingNewSecurity.toSecurity();
      client.securities.add(addedSecurity);
    }
    final liveSecurity = existingSecurity ?? addedSecurity!;

    if (canonicalExistingTx != null && existingOwnerPort != null) {
      _deletePortfolioTxInMemory(
        client,
        existingOwnerPort.uuid,
        canonicalExistingTx.uuid,
        prunePlans: false,
      );
    } else if (existingOriginalAcc != null && originalAccountTxUuid != null) {
      _deleteAccountTxInMemory(
        client,
        existingOriginalAcc.uuid,
        originalAccountTxUuid,
        prunePlans: true,
      );
    }

    final feeUnits = _resolveFeeOrTaxUnits(
      unitType: TransactionUnitType.fee,
      requestedAmount: fees,
      currencyCode: currencyCode,
      existingUnits: canonicalExistingTx?.units,
      existingTxCurrency: canonicalExistingTx?.currencyCode,
    );
    final taxUnits = _resolveFeeOrTaxUnits(
      unitType: TransactionUnitType.tax,
      requestedAmount: taxes,
      currencyCode: currencyCode,
      existingUnits: canonicalExistingTx?.units,
      existingTxCurrency: canonicalExistingTx?.currencyCode,
    );

    final units = <TransactionUnit>[
      ..._resolvePortfolioGrossUnits(
        client: client,
        security: liveSecurity,
        date: date,
        type: type,
        shares: shares,
        totalAmount: totalAmount,
        currencyCode: currencyCode,
        fees: fees,
        taxes: taxes,
        explicitForexGrossAmount: explicitForexGrossAmount,
        existingTx: canonicalExistingTx,
      ),
      ...feeUnits,
      ...taxUnits,
    ];

    final pTx = PortfolioTransaction(
      uuid: canonicalExistingTx?.uuid,
      date: date,
      currencyCode: currencyCode,
      amountRaw: PpScale.doubleToAmount(totalAmount),
      sharesRaw: PpScale.doubleToShares(shares),
      type: type,
      securityUuid: liveSecurity.uuid,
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
        securityUuid: liveSecurity.uuid,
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

  /// Creates a new portfolio trade/delivery transaction.
  Future<void> createBuyOrSell({
    required String portfolioUuid,
    String? accountUuid,
    required String securityUuid,
    required DateTime date,
    required PortfolioTransactionType type,
    required double shares,
    required double totalAmount,
    required String currencyCode,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    double? explicitForexGrossAmount,
    SecurityDraft? pendingNewSecurity,
    bool persist = true,
  }) =>
      _runMutation(
        (client) => _applyBuyOrSellInMemory(
          client,
          portfolioUuid: portfolioUuid,
          accountUuid: accountUuid,
          securityUuid: securityUuid,
          date: date,
          type: type,
          shares: shares,
          totalAmount: totalAmount,
          currencyCode: currencyCode,
          fees: fees,
          taxes: taxes,
          note: note,
          explicitForexGrossAmount: explicitForexGrossAmount,
          pendingNewSecurity: pendingNewSecurity,
        ),
        persist: persist,
      );

  /// Updates an existing portfolio trade/delivery transaction (or converts an
  /// existing account transaction into a trade). Fails closed if the target does
  /// not exist in the live client.
  Future<void> updateBuyOrSell({
    required String portfolioUuid,
    String? accountUuid,
    required String securityUuid,
    required DateTime date,
    required PortfolioTransactionType type,
    required double shares,
    required double totalAmount,
    required String currencyCode,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    double? explicitForexGrossAmount,
    String? existingTxUuid,
    String? originalPortfolioUuid,
    String? originalAccountUuid,
    String? originalAccountTxUuid,
    int? expectedEpoch,
    SecurityDraft? pendingNewSecurity,
    bool persist = true,
  }) {
    if (existingTxUuid == null && originalAccountTxUuid == null) {
      throw ArgumentError('updateBuyOrSell requires existingTxUuid or originalAccountTxUuid');
    }
    return _runMutation(
      (client) {
        _assertExpectedEpoch(expectedEpoch);
        return _applyBuyOrSellInMemory(
          client,
          portfolioUuid: portfolioUuid,
          accountUuid: accountUuid,
          securityUuid: securityUuid,
          date: date,
          type: type,
          shares: shares,
          totalAmount: totalAmount,
          currencyCode: currencyCode,
          fees: fees,
          taxes: taxes,
          note: note,
          explicitForexGrossAmount: explicitForexGrossAmount,
          existingTxUuid: existingTxUuid,
          originalPortfolioUuid: originalPortfolioUuid,
          originalAccountUuid: originalAccountUuid,
          originalAccountTxUuid: originalAccountTxUuid,
          pendingNewSecurity: pendingNewSecurity,
        );
      },
      persist: persist,
    );
  }

  Future<void> addBuyOrSell({
    required String portfolioUuid,
    String? accountUuid,
    required String securityUuid,
    required DateTime date,
    required PortfolioTransactionType type,
    required double shares,
    required double totalAmount,
    required String currencyCode,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    double? explicitForexGrossAmount,
    String? existingTxUuid,
    String? originalPortfolioUuid,
    String? originalAccountUuid,
    String? originalAccountTxUuid,
    int? expectedEpoch,
    SecurityDraft? pendingNewSecurity,
    bool persist = true,
  }) =>
      _runMutation(
        (client) {
          _assertExpectedEpoch(expectedEpoch);
          return _applyBuyOrSellInMemory(
            client,
            portfolioUuid: portfolioUuid,
            accountUuid: accountUuid,
            securityUuid: securityUuid,
            date: date,
            type: type,
            shares: shares,
            totalAmount: totalAmount,
            currencyCode: currencyCode,
            fees: fees,
            taxes: taxes,
            note: note,
            explicitForexGrossAmount: explicitForexGrossAmount,
            existingTxUuid: existingTxUuid,
            originalPortfolioUuid: originalPortfolioUuid,
            originalAccountUuid: originalAccountUuid,
            originalAccountTxUuid: originalAccountTxUuid,
            pendingNewSecurity: pendingNewSecurity,
          );
        },
        persist: persist,
      );

  VoidCallback _applyAccountTransactionInMemory(
    PortfolioClient client, {
    required String accountUuid,
    required DateTime date,
    required AccountTransactionType type,
    required double amount,
    String? securityUuid,
    bool preserveSecurityUuid = false,
    double? shares,
    double? fees,
    double? taxes,
    String? note,
    String? transferTargetAccountUuid,
    double? transferTargetAmount,
    String? existingTxUuid,
    String? originalAccountUuid,
    String? originalPortfolioUuid,
    String? originalPortfolioTxUuid,
    SecurityDraft? pendingNewSecurity,
  }) {
    // -------------------------------------------------------------------------
    // 1. Validate ALL preconditions upfront BEFORE mutating any list.
    // -------------------------------------------------------------------------
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError.value(amount, 'amount', 'Amount must be finite and > 0');
    }
    if (shares != null && (!shares.isFinite || shares < 0)) {
      throw ArgumentError.value(shares, 'shares', 'Shares must be finite and >= 0');
    }
    if (fees != null && (!fees.isFinite || fees < 0)) {
      throw ArgumentError.value(fees, 'fees', 'Fees must be finite and >= 0');
    }
    if (taxes != null && (!taxes.isFinite || taxes < 0)) {
      throw ArgumentError.value(taxes, 'taxes', 'Taxes must be finite and >= 0');
    }
    if (transferTargetAmount != null &&
        (!transferTargetAmount.isFinite || transferTargetAmount <= 0)) {
      throw ArgumentError.value(
        transferTargetAmount,
        'transferTargetAmount',
        'Transfer target amount must be finite and > 0',
      );
    }
    if (PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(accountUuid)) {
      throw ArgumentError.value(
        accountUuid,
        'accountUuid',
        'Cannot mutate synthetic envelope account',
      );
    }
    if (transferTargetAccountUuid != null &&
        PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(transferTargetAccountUuid)) {
      throw ArgumentError.value(
        transferTargetAccountUuid,
        'transferTargetAccountUuid',
        'Cannot transfer into synthetic envelope account',
      );
    }
    if (type == AccountTransactionType.transferOut &&
        transferTargetAccountUuid != null &&
        transferTargetAccountUuid == accountUuid) {
      throw ArgumentError(
        'Transfer source and destination accounts must be different ($accountUuid).',
      );
    }

    final liveAccount = client.findAccountByUuid(accountUuid);
    if (liveAccount == null) {
      throw StateError('Account not found: $accountUuid');
    }
    final liveTargetAccount = transferTargetAccountUuid != null
        ? client.findAccountByUuid(transferTargetAccountUuid)
        : null;
    if (transferTargetAccountUuid != null && liveTargetAccount == null) {
      throw StateError('Transfer target account not found: $transferTargetAccountUuid');
    }

    final liveOriginalPortfolio = client.findPortfolioByUuid(originalPortfolioUuid);
    final liveOriginalAccount = client.findAccountByUuid(originalAccountUuid);

    // Resolve and verify any existing transaction target BEFORE mutating any list
    // so editing a deleted transaction fails closed instead of silently resurrecting it.
    Portfolio? existingOriginalPort;
    Account? existingOwnerAcc;
    AccountTransaction? canonicalExistingTx;
    AccountTransaction? existingPairedInTx;
    CrossEntryRef? existingTransferCross;

    if (originalPortfolioTxUuid != null) {
      existingOriginalPort = (liveOriginalPortfolio != null &&
              liveOriginalPortfolio.transactions.any((t) => t.uuid == originalPortfolioTxUuid))
          ? liveOriginalPortfolio
          : client.portfolios
              .where((p) => p.transactions.any((t) => t.uuid == originalPortfolioTxUuid))
              .firstOrNull;
      if (existingOriginalPort == null) {
        throw StateError('Original portfolio transaction not found: $originalPortfolioTxUuid');
      }
    } else if (existingTxUuid != null) {
      existingOwnerAcc = (liveOriginalAccount != null &&
              liveOriginalAccount.transactions.any((t) => t.uuid == existingTxUuid))
          ? liveOriginalAccount
          : client.accounts
              .where((a) => a.transactions.any((t) => t.uuid == existingTxUuid))
              .firstOrNull;
      canonicalExistingTx =
          existingOwnerAcc?.transactions.where((t) => t.uuid == existingTxUuid).firstOrNull;
      if (canonicalExistingTx == null) {
        throw StateError('Account transaction not found: $existingTxUuid');
      }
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
    }

    // -------------------------------------------------------------------------
    // 2. All preconditions passed — capture rollback and apply mutations.
    // -------------------------------------------------------------------------
    final shouldAddPendingSec = pendingNewSecurity != null &&
        client.findSecurityByUuid(pendingNewSecurity.uuid) == null;

    final rollback = _captureTransactionRollback(
      client,
      addedPendingSecurityUuid: shouldAddPendingSec ? pendingNewSecurity.uuid : null,
    );

    if (shouldAddPendingSec) {
      client.securities.add(pendingNewSecurity.toSecurity());
    }

    if (existingOriginalPort != null && originalPortfolioTxUuid != null) {
      _deletePortfolioTxInMemory(
        client,
        existingOriginalPort.uuid,
        originalPortfolioTxUuid,
        prunePlans: true,
      );
    } else if (canonicalExistingTx != null && existingOwnerAcc != null) {
      _deleteAccountTxInMemory(
        client,
        existingOwnerAcc.uuid,
        canonicalExistingTx.uuid,
        prunePlans: false,
      );
    }

    // Preserve unrendered fields/units verbatim when editing an existing transaction.
    final effectiveSecurityUuid = preserveSecurityUuid
        ? (securityUuid ?? canonicalExistingTx?.securityUuid)
        : securityUuid;
    final effectiveShares =
        shares ?? (canonicalExistingTx != null && canonicalExistingTx.type == type
            ? canonicalExistingTx.shares
            : 0.0);

    final feeUnits = _resolveFeeOrTaxUnits(
      unitType: TransactionUnitType.fee,
      requestedAmount: fees,
      currencyCode: liveAccount.currencyCode,
      existingUnits: canonicalExistingTx?.units,
      existingTxCurrency: canonicalExistingTx?.currencyCode,
    );
    final taxUnits = _resolveFeeOrTaxUnits(
      unitType: TransactionUnitType.tax,
      requestedAmount: taxes,
      currencyCode: liveAccount.currencyCode,
      existingUnits: canonicalExistingTx?.units,
      existingTxCurrency: canonicalExistingTx?.currencyCode,
    );

    final effectiveFeesRaw = feeUnits.fold<int>(0, (s, u) => s + u.amountRaw);
    final effectiveTaxesRaw = taxUnits.fold<int>(0, (s, u) => s + u.amountRaw);

    final canPreserveAccountGross = canonicalExistingTx != null &&
        type != AccountTransactionType.transferOut &&
        canonicalExistingTx.type == type &&
        PortfolioClient.isSameCurrencyUnit(
          canonicalExistingTx.currencyCode,
          liveAccount.currencyCode,
        ) &&
        canonicalExistingTx.securityUuid == effectiveSecurityUuid &&
        canonicalExistingTx.amountRaw == PpScale.doubleToAmount(amount) &&
        PpScale.doubleToAmount(canonicalExistingTx.fees) == effectiveFeesRaw &&
        PpScale.doubleToAmount(canonicalExistingTx.taxes) == effectiveTaxesRaw &&
        _isSameDay(canonicalExistingTx.date, date);

    final units = <TransactionUnit>[
      if (canPreserveAccountGross)
        ...canonicalExistingTx.units.where((u) => u.type == TransactionUnitType.grossValue),
      ...feeUnits,
      ...taxUnits,
    ];

    final newAmountRaw = PpScale.doubleToAmount(amount);
    final tx = AccountTransaction(
      uuid: canonicalExistingTx?.uuid,
      date: date,
      currencyCode: liveAccount.currencyCode,
      amountRaw: newAmountRaw,
      sharesRaw: PpScale.doubleToShares(effectiveShares),
      type: type,
      securityUuid: effectiveSecurityUuid,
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
  }

  /// Creates a new account transaction (dividend, deposit, removal, interest,
  /// fees, taxes, or account transfer).
  Future<void> createAccountTransaction({
    required String accountUuid,
    required DateTime date,
    required AccountTransactionType type,
    required double amount,
    String? securityUuid,
    double shares = 0.0,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    String? transferTargetAccountUuid,
    double? transferTargetAmount,
    SecurityDraft? pendingNewSecurity,
  }) =>
      _runMutation(
        (client) => _applyAccountTransactionInMemory(
          client,
          accountUuid: accountUuid,
          date: date,
          type: type,
          amount: amount,
          securityUuid: securityUuid,
          shares: shares,
          fees: fees,
          taxes: taxes,
          note: note,
          transferTargetAccountUuid: transferTargetAccountUuid,
          transferTargetAmount: transferTargetAmount,
          pendingNewSecurity: pendingNewSecurity,
        ),
      );

  /// Updates an existing account transaction (or converts an existing portfolio
  /// transaction into an account transaction). Fails closed if the target does
  /// not exist. Passing `null` for [fees], [taxes], or [shares] or setting
  /// [preserveSecurityUuid] to `true` preserves those unrendered fields/units
  /// verbatim from the live canonical transaction.
  Future<void> updateAccountTransaction({
    required String accountUuid,
    required DateTime date,
    required AccountTransactionType type,
    required double amount,
    String? securityUuid,
    bool preserveSecurityUuid = false,
    double? shares,
    double? fees,
    double? taxes,
    String? note,
    String? transferTargetAccountUuid,
    double? transferTargetAmount,
    String? existingTxUuid,
    String? originalAccountUuid,
    String? originalPortfolioUuid,
    String? originalPortfolioTxUuid,
    int? expectedEpoch,
    SecurityDraft? pendingNewSecurity,
  }) {
    if (existingTxUuid == null && originalPortfolioTxUuid == null) {
      throw ArgumentError(
        'updateAccountTransaction requires existingTxUuid or originalPortfolioTxUuid',
      );
    }
    return _runMutation((client) {
      _assertExpectedEpoch(expectedEpoch);
      return _applyAccountTransactionInMemory(
        client,
        accountUuid: accountUuid,
        date: date,
        type: type,
        amount: amount,
        securityUuid: securityUuid,
        preserveSecurityUuid: preserveSecurityUuid,
        shares: shares,
        fees: fees,
        taxes: taxes,
        note: note,
        transferTargetAccountUuid: transferTargetAccountUuid,
        transferTargetAmount: transferTargetAmount,
        existingTxUuid: existingTxUuid,
        originalAccountUuid: originalAccountUuid,
        originalPortfolioUuid: originalPortfolioUuid,
        originalPortfolioTxUuid: originalPortfolioTxUuid,
        pendingNewSecurity: pendingNewSecurity,
      );
    });
  }

  Future<void> addAccountTransaction({
    required String accountUuid,
    required DateTime date,
    required AccountTransactionType type,
    required double amount,
    String? securityUuid,
    bool preserveSecurityUuid = false,
    double? shares = 0.0,
    double? fees = 0.0,
    double? taxes = 0.0,
    String? note,
    String? transferTargetAccountUuid,
    double? transferTargetAmount,
    String? existingTxUuid,
    String? originalAccountUuid,
    String? originalPortfolioUuid,
    String? originalPortfolioTxUuid,
    int? expectedEpoch,
    SecurityDraft? pendingNewSecurity,
  }) =>
      _runMutation((client) {
        _assertExpectedEpoch(expectedEpoch);
        return _applyAccountTransactionInMemory(
          client,
          accountUuid: accountUuid,
          date: date,
          type: type,
          amount: amount,
          securityUuid: securityUuid,
          preserveSecurityUuid: preserveSecurityUuid,
          shares: shares,
          fees: fees,
          taxes: taxes,
          note: note,
          transferTargetAccountUuid: transferTargetAccountUuid,
          transferTargetAmount: transferTargetAmount,
          existingTxUuid: existingTxUuid,
          originalAccountUuid: originalAccountUuid,
          originalPortfolioUuid: originalPortfolioUuid,
          originalPortfolioTxUuid: originalPortfolioTxUuid,
          pendingNewSecurity: pendingNewSecurity,
        );
      });

  Future<void> deletePortfolioTransaction(
    String portfolioUuid,
    String txUuid, {
    bool persist = true,
  }) =>
      _runMutation(
        (client) => _deletePortfolioTxInMemory(client, portfolioUuid, txUuid),
        persist: persist,
      );

  Future<void> deleteAccountTransaction(
    String accountUuid,
    String txUuid, {
    bool persist = true,
  }) =>
      _runMutation(
        (client) => _deleteAccountTxInMemory(client, accountUuid, txUuid),
        persist: persist,
      );

  // ---------------------------------------------------------------------------
  // SECURITIES — Explicit Create vs. Fail-Closed Update
  // ---------------------------------------------------------------------------

  Future<void> createSecurity({
    String? uuid,
    required String name,
    String currencyCode = 'EUR',
    String? tickerSymbol,
    String? isin,
    String? wkn,
    String? note,
    String? feed = 'YAHOO',
    String? feedUrl,
    String? latestFeed,
    String? latestFeedUrl,
    String? onlineId,
    bool isRetired = false,
    double? initialPrice,
    DateTime? initialPriceDate,
    bool persist = true,
  }) =>
      _runMutation(
        (client) {
          if (initialPrice != null && (!initialPrice.isFinite || initialPrice <= 0)) {
            throw ArgumentError.value(
              initialPrice,
              'initialPrice',
              'Initial price must be a finite positive number',
            );
          }
          if (uuid != null && client.findSecurityByUuid(uuid) != null) {
            throw StateError('Security already exists: $uuid');
          }
          final created = Security(
            uuid: uuid,
            onlineId: onlineId,
            name: name,
            currencyCode: currencyCode,
            isin: isin,
            wkn: wkn,
            tickerSymbol: tickerSymbol,
            note: note,
            feed: feed,
            feedUrl: feedUrl,
            latestFeed: latestFeed,
            latestFeedUrl: latestFeedUrl,
            isRetired: isRetired,
            updatedAt: DateTime.now(),
          );
          if (initialPrice != null && initialPrice > 0) {
            created.upsertPrice(initialPriceDate ?? DateTime.now(), initialPrice);
          }
          return _append(client.securities, created);
        },
        persist: persist,
        syncBackgroundAlerts: true,
      );

  Future<void> updateSecurity({
    required String uuid,
    required String name,
    String? currencyCode,
    String? tickerSymbol,
    bool clearTickerSymbol = false,
    String? isin,
    bool clearIsin = false,
    String? wkn,
    bool clearWkn = false,
    String? note,
    bool clearNote = false,
    String? feed,
    bool clearFeed = false,
    String? feedUrl,
    bool clearFeedUrl = false,
    String? latestFeed,
    bool clearLatestFeed = false,
    String? latestFeedUrl,
    bool clearLatestFeedUrl = false,
    String? onlineId,
    bool clearOnlineId = false,
    bool? isRetired,
    int? expectedEpoch,
    bool persist = true,
  }) =>
      _runMutation(
        (client) {
          _assertExpectedEpoch(expectedEpoch);
          final idx = client.securities.indexWhere((s) => s.uuid == uuid);
          if (idx < 0) {
            throw StateError('Security not found: $uuid');
          }
          final existing = client.securities[idx];
          final nextCurrency = currencyCode ?? existing.currencyCode;
          if (!PortfolioClient.isSameCurrencyUnit(existing.currencyCode, nextCurrency) &&
              _securityHasTransactions(client, existing.uuid)) {
            throw StateError(
              'Cannot change currency of "${existing.name}" from ${existing.currencyCode} '
              'to $nextCurrency while it has existing transaction(s).',
            );
          }
          final updated = existing.copyWithMetadata(
            name: name,
            currencyCode: nextCurrency,
            tickerSymbol: clearTickerSymbol
                ? () => null
                : (tickerSymbol != null ? () => tickerSymbol : null),
            isin: clearIsin ? () => null : (isin != null ? () => isin : null),
            wkn: clearWkn ? () => null : (wkn != null ? () => wkn : null),
            note: clearNote ? () => null : (note != null ? () => note : null),
            feed: clearFeed ? () => null : (feed != null ? () => feed : null),
            feedUrl: clearFeedUrl ? () => null : (feedUrl != null ? () => feedUrl : null),
            latestFeed:
                clearLatestFeed ? () => null : (latestFeed != null ? () => latestFeed : null),
            latestFeedUrl: clearLatestFeedUrl
                ? () => null
                : (latestFeedUrl != null ? () => latestFeedUrl : null),
            onlineId: clearOnlineId ? () => null : (onlineId != null ? () => onlineId : null),
            isRetired: isRetired,
            updatedAt: DateTime.now(),
          );
          return _replaceAt(client.securities, idx, updated);
        },
        persist: persist,
        syncBackgroundAlerts: true,
      );

  Future<void> saveSecurity({
    String? uuid,
    required String name,
    String? currencyCode,
    String? tickerSymbol,
    bool clearTickerSymbol = false,
    String? isin,
    bool clearIsin = false,
    String? wkn,
    bool clearWkn = false,
    String? note,
    bool clearNote = false,
    String? feed,
    bool clearFeed = false,
    String? feedUrl,
    bool clearFeedUrl = false,
    String? latestFeed,
    bool clearLatestFeed = false,
    String? latestFeedUrl,
    bool clearLatestFeedUrl = false,
    String? onlineId,
    bool clearOnlineId = false,
    bool? isRetired,
    double? initialPrice,
    DateTime? initialPriceDate,
    bool persist = true,
  }) =>
      _runMutation(
        (client) {
          if (initialPrice != null && (!initialPrice.isFinite || initialPrice <= 0)) {
            throw ArgumentError.value(
              initialPrice,
              'initialPrice',
              'Initial price must be a finite positive number',
            );
          }
          final idx = uuid != null ? client.securities.indexWhere((s) => s.uuid == uuid) : -1;
          if (idx >= 0) {
            final existing = client.securities[idx];
            final nextCurrency = currencyCode ?? existing.currencyCode;
            if (!PortfolioClient.isSameCurrencyUnit(existing.currencyCode, nextCurrency) &&
                _securityHasTransactions(client, existing.uuid)) {
              throw StateError(
                'Cannot change currency of "${existing.name}" from ${existing.currencyCode} '
                'to $nextCurrency while it has existing transaction(s).',
              );
            }
            final updated = existing.copyWithMetadata(
              name: name,
              currencyCode: nextCurrency,
              tickerSymbol: clearTickerSymbol
                  ? () => null
                  : (tickerSymbol != null ? () => tickerSymbol : null),
              isin: clearIsin ? () => null : (isin != null ? () => isin : null),
              wkn: clearWkn ? () => null : (wkn != null ? () => wkn : null),
              note: clearNote ? () => null : (note != null ? () => note : null),
              feed: clearFeed ? () => null : (feed != null ? () => feed : null),
              feedUrl: clearFeedUrl ? () => null : (feedUrl != null ? () => feedUrl : null),
              latestFeed:
                  clearLatestFeed ? () => null : (latestFeed != null ? () => latestFeed : null),
              latestFeedUrl: clearLatestFeedUrl
                  ? () => null
                  : (latestFeedUrl != null ? () => latestFeedUrl : null),
              onlineId: clearOnlineId ? () => null : (onlineId != null ? () => onlineId : null),
              isRetired: isRetired,
              updatedAt: DateTime.now(),
            );
            return _replaceAt(client.securities, idx, updated);
          }
          final created = Security(
            uuid: uuid,
            onlineId: clearOnlineId ? null : onlineId,
            name: name,
            currencyCode: currencyCode ?? 'EUR',
            isin: clearIsin ? null : isin,
            wkn: clearWkn ? null : wkn,
            tickerSymbol: clearTickerSymbol ? null : tickerSymbol,
            note: clearNote ? null : note,
            feed: clearFeed ? null : (feed ?? 'YAHOO'),
            feedUrl: clearFeedUrl ? null : feedUrl,
            latestFeed: clearLatestFeed ? null : latestFeed,
            latestFeedUrl: clearLatestFeedUrl ? null : latestFeedUrl,
            isRetired: isRetired ?? false,
            updatedAt: DateTime.now(),
          );
          if (initialPrice != null && initialPrice > 0) {
            created.upsertPrice(initialPriceDate ?? DateTime.now(), initialPrice);
          }
          return _append(client.securities, created);
        },
        persist: persist,
        syncBackgroundAlerts: true,
      );

  Future<void> upsertSecurityPrice(
    String securityUuid,
    DateTime date,
    double price,
  ) =>
      _runMutation((client) {
        if (!price.isFinite || price <= 0) {
          throw ArgumentError.value(price, 'price', 'Price must be finite and > 0');
        }
        final sec = client.findSecurityByUuid(securityUuid);
        if (sec == null) {
          throw StateError('Security not found: $securityUuid');
        }
        final rollback = sec.capturePriceSnapshot();
        sec.upsertPrice(date, price);
        return rollback;
      });

  // ---------------------------------------------------------------------------
  // ACCOUNTS — Explicit Create vs. Fail-Closed Update
  // ---------------------------------------------------------------------------

  Future<void> createAccount({
    String? uuid,
    required String name,
    String currencyCode = 'EUR',
    String? note,
    bool isRetired = false,
  }) =>
      _runMutation((client) {
        if (uuid != null && PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(uuid)) {
          throw ArgumentError.value(uuid, 'uuid', 'Cannot mutate synthetic envelope account');
        }
        if (uuid != null && client.findAccountByUuid(uuid) != null) {
          throw StateError('Account already exists: $uuid');
        }
        return _append(
          client.accounts,
          Account(
            uuid: uuid,
            name: name,
            currencyCode: currencyCode,
            isRetired: isRetired,
            note: note,
            updatedAt: DateTime.now(),
          ),
        );
      });

  Future<void> updateAccount({
    required String uuid,
    required String name,
    String? currencyCode,
    String? note,
    bool clearNote = false,
    bool? isRetired,
    int? expectedEpoch,
  }) =>
      _runMutation((client) {
        _assertExpectedEpoch(expectedEpoch);
        if (PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(uuid)) {
          throw ArgumentError.value(uuid, 'uuid', 'Cannot mutate synthetic envelope account');
        }
        final idx = client.accounts.indexWhere((a) => a.uuid == uuid);
        if (idx < 0) {
          throw StateError('Account not found: $uuid');
        }
        final existing = client.accounts[idx];
        final nextCurrency = currencyCode ?? existing.currencyCode;
        if (existing.transactions.isNotEmpty &&
            !PortfolioClient.isSameCurrencyUnit(existing.currencyCode, nextCurrency)) {
          throw StateError(
            'Cannot change currency of "${existing.name}" from ${existing.currencyCode} '
            'to $nextCurrency while it has ${existing.transactions.length} transaction(s).',
          );
        }
        final updated = Account(
          uuid: existing.uuid,
          name: name,
          currencyCode: existing.transactions.isNotEmpty ? existing.currencyCode : nextCurrency,
          isRetired: isRetired ?? existing.isRetired,
          note: clearNote ? null : (note ?? existing.note),
          updatedAt: DateTime.now(),
          transactions: List<AccountTransaction>.of(existing.transactions),
          preservedChildrenXml: existing.preservedChildrenXml.toList(),
          preservedProtobufFields: existing.preservedProtobufFields.toList(),
        );
        return _replaceAt(client.accounts, idx, updated);
      });

  Future<void> saveAccount({
    String? uuid,
    required String name,
    String? currencyCode,
    String? note,
    bool clearNote = false,
    bool? isRetired,
  }) =>
      _runMutation((client) {
        if (uuid != null && PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(uuid)) {
          throw ArgumentError.value(uuid, 'uuid', 'Cannot mutate synthetic envelope account');
        }
        final idx = uuid != null ? client.accounts.indexWhere((a) => a.uuid == uuid) : -1;
        if (idx >= 0) {
          final existing = client.accounts[idx];
          final nextCurrency = currencyCode ?? existing.currencyCode;
          if (existing.transactions.isNotEmpty &&
              !PortfolioClient.isSameCurrencyUnit(existing.currencyCode, nextCurrency)) {
            throw StateError(
              'Cannot change currency of "${existing.name}" from ${existing.currencyCode} '
              'to $nextCurrency while it has ${existing.transactions.length} transaction(s).',
            );
          }
          final updated = Account(
            uuid: existing.uuid,
            name: name,
            currencyCode: existing.transactions.isNotEmpty ? existing.currencyCode : nextCurrency,
            isRetired: isRetired ?? existing.isRetired,
            note: clearNote ? null : (note ?? existing.note),
            updatedAt: DateTime.now(),
            transactions: List<AccountTransaction>.of(existing.transactions),
            preservedChildrenXml: existing.preservedChildrenXml.toList(),
            preservedProtobufFields: existing.preservedProtobufFields.toList(),
          );
          return _replaceAt(client.accounts, idx, updated);
        }
        return _append(
          client.accounts,
          Account(
            uuid: uuid,
            name: name,
            currencyCode: currencyCode ?? 'EUR',
            isRetired: isRetired ?? false,
            note: clearNote ? null : note,
            updatedAt: DateTime.now(),
          ),
        );
      });

  // ---------------------------------------------------------------------------
  // PORTFOLIOS — Explicit Create vs. Fail-Closed Update
  // ---------------------------------------------------------------------------

  Future<void> createPortfolio({
    String? uuid,
    required String name,
    String? referenceAccountUuid,
    String? note,
    bool isRetired = false,
  }) =>
      _runMutation((client) {
        if (uuid != null && client.findPortfolioByUuid(uuid) != null) {
          throw StateError('Portfolio already exists: $uuid');
        }
        return _append(
          client.portfolios,
          Portfolio(
            uuid: uuid,
            name: name,
            referenceAccountUuid: referenceAccountUuid,
            isRetired: isRetired,
            note: note,
            updatedAt: DateTime.now(),
          ),
        );
      });

  Future<void> updatePortfolio({
    required String uuid,
    required String name,
    String? referenceAccountUuid,
    bool clearReferenceAccount = false,
    String? note,
    bool clearNote = false,
    bool? isRetired,
    int? expectedEpoch,
  }) =>
      _runMutation((client) {
        _assertExpectedEpoch(expectedEpoch);
        final idx = client.portfolios.indexWhere((p) => p.uuid == uuid);
        if (idx < 0) {
          throw StateError('Portfolio not found: $uuid');
        }
        final existing = client.portfolios[idx];
        final updated = Portfolio(
          uuid: existing.uuid,
          name: name,
          referenceAccountUuid: clearReferenceAccount
              ? null
              : (referenceAccountUuid ?? existing.referenceAccountUuid),
          isRetired: isRetired ?? existing.isRetired,
          note: clearNote ? null : (note ?? existing.note),
          updatedAt: DateTime.now(),
          transactions: List<PortfolioTransaction>.of(existing.transactions),
          preservedChildrenXml: existing.preservedChildrenXml.toList(),
          preservedProtobufFields: existing.preservedProtobufFields.toList(),
        );
        return _replaceAt(client.portfolios, idx, updated);
      });

  Future<void> savePortfolio({
    String? uuid,
    required String name,
    String? referenceAccountUuid,
    bool clearReferenceAccount = false,
    String? note,
    bool clearNote = false,
    bool? isRetired,
  }) =>
      _runMutation((client) {
        final idx = uuid != null ? client.portfolios.indexWhere((p) => p.uuid == uuid) : -1;
        if (idx >= 0) {
          final existing = client.portfolios[idx];
          final updated = Portfolio(
            uuid: existing.uuid,
            name: name,
            referenceAccountUuid: clearReferenceAccount
                ? null
                : (referenceAccountUuid ?? existing.referenceAccountUuid),
            isRetired: isRetired ?? existing.isRetired,
            note: clearNote ? null : (note ?? existing.note),
            updatedAt: DateTime.now(),
            transactions: List<PortfolioTransaction>.of(existing.transactions),
            preservedChildrenXml: existing.preservedChildrenXml.toList(),
            preservedProtobufFields: existing.preservedProtobufFields.toList(),
          );
          return _replaceAt(client.portfolios, idx, updated);
        }
        return _append(
          client.portfolios,
          Portfolio(
            uuid: uuid,
            name: name,
            referenceAccountUuid: clearReferenceAccount ? null : referenceAccountUuid,
            isRetired: isRetired ?? false,
            note: clearNote ? null : note,
            updatedAt: DateTime.now(),
          ),
        );
      });

  // ---------------------------------------------------------------------------
  // TAXONOMIES — Explicit Create vs. Fail-Closed Update
  // ---------------------------------------------------------------------------

  Future<void> createTaxonomy({
    String? id,
    required String name,
    String? source,
    List<String>? dimensions,
    String? rootId,
    String? rootName,
    int rootWeight = PpScale.weightFactor,
  }) {
    final safeDimensions = dimensions != null ? List<String>.unmodifiable(dimensions) : null;
    return _runMutation((client) {
      if (id != null && client.findTaxonomyById(id) != null) {
        throw StateError('Taxonomy already exists: $id');
      }
      return _append(
        client.taxonomies,
        Taxonomy(
          id: id,
          name: name,
          source: source,
          dimensions: safeDimensions != null ? List<String>.of(safeDimensions) : null,
          root: Classification(
            id: rootId,
            name: rootName ?? name,
            weight: rootWeight.clamp(0, PpScale.weightFactor),
          ),
        ),
      );
    });
  }

  Future<void> updateTaxonomy({
    required String id,
    required String name,
    String? source,
    bool clearSource = false,
    List<String>? dimensions,
    int? expectedEpoch,
  }) {
    final safeDimensions = dimensions != null ? List<String>.unmodifiable(dimensions) : null;
    return _runMutation((client) {
      _assertExpectedEpoch(expectedEpoch);
      final idx = client.taxonomies.indexWhere((t) => t.id == id);
      if (idx < 0) {
        throw StateError('Taxonomy not found: $id');
      }
      final existing = client.taxonomies[idx];
      final updated = Taxonomy(
        id: existing.id,
        name: name,
        source: clearSource ? null : (source ?? existing.source),
        dimensions: safeDimensions != null
            ? List<String>.of(safeDimensions)
            : List<String>.of(existing.dimensions),
        root: existing.root,
        preservedChildrenXml: existing.preservedChildrenXml.toList(),
        preservedProtobufFields: existing.preservedProtobufFields.toList(),
      );
      return _replaceAt(client.taxonomies, idx, updated);
    });
  }

  Future<void> saveTaxonomy({
    String? id,
    required String name,
    String? source,
    bool clearSource = false,
    List<String>? dimensions,
    String? rootId,
    String? rootName,
    int rootWeight = PpScale.weightFactor,
  }) {
    final safeDimensions = dimensions != null ? List<String>.unmodifiable(dimensions) : null;
    return _runMutation((client) {
      final idx = id != null ? client.taxonomies.indexWhere((t) => t.id == id) : -1;
      if (idx >= 0) {
        final existing = client.taxonomies[idx];
        final updated = Taxonomy(
          id: existing.id,
          name: name,
          source: clearSource ? null : (source ?? existing.source),
          dimensions: safeDimensions != null
              ? List<String>.of(safeDimensions)
              : List<String>.of(existing.dimensions),
          root: existing.root,
          preservedChildrenXml: existing.preservedChildrenXml.toList(),
          preservedProtobufFields: existing.preservedProtobufFields.toList(),
        );
        return _replaceAt(client.taxonomies, idx, updated);
      }
      return _append(
        client.taxonomies,
        Taxonomy(
          id: id,
          name: name,
          source: clearSource ? null : source,
          dimensions: safeDimensions != null ? List<String>.of(safeDimensions) : null,
          root: Classification(
            id: rootId,
            name: rootName ?? name,
            weight: rootWeight.clamp(0, PpScale.weightFactor),
          ),
        ),
      );
    });
  }

  /// Atomically appends a new child [Classification] to the live parent resolved
  /// by [parentClassificationId] with full rollback on save failure.
  Future<void> addClassification({
    String? taxonomyId,
    required String parentClassificationId,
    String? id,
    required String name,
    int weight = 0,
    String? colorHex,
    int? rank,
    String? note,
  }) =>
      _runMutation((client) {
        final parent = client.findClassificationById(
          parentClassificationId,
          taxonomyId: taxonomyId,
        );
        if (parent == null) {
          throw StateError('Classification not found: $parentClassificationId');
        }
        final prev = List<Classification>.of(parent.children);
        parent.children.add(
          Classification(
            id: id,
            name: name,
            weight: weight.clamp(0, PpScale.weightFactor),
            colorHex: colorHex,
            rank: rank ?? parent.children.length,
            note: note,
          ),
        );
        return () {
          parent.children
            ..clear()
            ..addAll(prev);
        };
      });

  Future<void> updateClassificationTargetWeight(
    String classificationId,
    int weightOutOf10000, {
    String? taxonomyId,
  }) =>
      _runMutation((client) {
        final cls = client.findClassificationById(
          classificationId,
          taxonomyId: taxonomyId,
        );
        if (cls == null) {
          throw StateError('Classification not found: $classificationId');
        }
        final prevWeight = cls.weight;
        cls.weight = weightOutOf10000.clamp(0, PpScale.weightFactor);
        return () => cls.weight = prevWeight;
      });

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
    String classificationId,
    InvestmentVehicleType type,
    String vehicleUuid, {
    String? taxonomyId,
  }) =>
      _runMutation((client) {
        final resolved = client.findClassificationWithTaxonomyById(
          classificationId,
          taxonomyId: taxonomyId,
        );
        if (resolved == null) {
          throw StateError('Classification not found: $classificationId');
        }
        final owningTaxonomy = resolved.taxonomy;
        final cls = resolved.classification;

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

        final affected = <Classification>[];
        _collectAllClassifications(owningTaxonomy.root, affected);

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
          for (final node in affected) {
            if (identical(node, cls) || node.id == cls.id) continue;
            node.assignments.removeWhere(
              (a) => a.vehicleType == type && a.vehicleUuid == vehicleUuid,
            );
          }
          newWeight = PpScale.weightFactor;
        } else {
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

  // ---------------------------------------------------------------------------
  // WATCHLISTS — Explicit Create vs. Epoch-Bound Fail-Closed Update
  // ---------------------------------------------------------------------------

  Future<void> createWatchlist({
    required String name,
    List<String>? securityUuids,
  }) {
    final safeUuids = securityUuids != null ? List<String>.unmodifiable(securityUuids) : null;
    return _runMutation((client) {
      return _append(
        client.watchlists,
        Watchlist(
          name: name,
          securityUuids: safeUuids != null ? List<String>.of(safeUuids) : null,
        ),
      );
    });
  }

  /// Updates an existing [Watchlist] by its session [internalId].
  /// Fails closed with [StateError] if [expectedEpoch] has changed (e.g. portfolio
  /// reloaded from XML/Protobuf while the dialog was open) or if the watchlist no
  /// longer exists — preventing silent duplication.
  Future<void> updateWatchlist({
    required String internalId,
    required String name,
    List<String>? securityUuids,
    int? expectedEpoch,
  }) {
    final safeUuids = securityUuids != null ? List<String>.unmodifiable(securityUuids) : null;
    return _runMutation((client) {
      _assertExpectedEpoch(expectedEpoch);
      final idx = client.watchlists.indexWhere((w) => w.internalId == internalId);
      if (idx < 0) {
        throw StateError('Watchlist not found (portfolio may have reloaded): $internalId');
      }
      final existing = client.watchlists[idx];
      final updated = Watchlist(
        internalId: existing.internalId,
        name: name,
        securityUuids: safeUuids != null
            ? List<String>.of(safeUuids)
            : List<String>.of(existing.securityUuids),
        preservedChildrenXml: existing.preservedChildrenXml.toList(),
        preservedProtobufFields: existing.preservedProtobufFields.toList(),
      );
      return _replaceAt(client.watchlists, idx, updated);
    });
  }

  /// Dispatches to [createWatchlist] when [internalId] is `null`, or strictly
  /// fail-closed [updateWatchlist] when [internalId] is non-null.
  Future<void> saveWatchlist({
    String? internalId,
    required String name,
    List<String>? securityUuids,
    int? expectedEpoch,
  }) {
    if (internalId == null) {
      return createWatchlist(name: name, securityUuids: securityUuids);
    }
    return updateWatchlist(
      internalId: internalId,
      name: name,
      securityUuids: securityUuids,
      expectedEpoch: expectedEpoch,
    );
  }

  Future<void> deleteWatchlist(
    String watchlistInternalId, {
    int? expectedEpoch,
  }) =>
      _runMutation((client) {
        _assertExpectedEpoch(expectedEpoch);
        final idx = client.watchlists.indexWhere((w) => w.internalId == watchlistInternalId);
        if (idx < 0) return null;
        final prev = List<Watchlist>.of(client.watchlists);
        client.watchlists.removeAt(idx);
        return () {
          client.watchlists
            ..clear()
            ..addAll(prev);
        };
      });

  // ---------------------------------------------------------------------------
  // INVESTMENT PLANS — Explicit Create vs. Epoch-Bound Fail-Closed Update
  // ---------------------------------------------------------------------------

  Future<void> createInvestmentPlan({
    required String name,
    String? note,
    String? securityUuid,
    String? portfolioUuid,
    String? accountUuid,
    bool autoGenerate = false,
    DateTime? startDate,
    int intervalMonths = 1,
    required double amount,
    double fees = 0.0,
    double taxes = 0.0,
    bool requestNotificationPermission = true,
  }) =>
      _runMutation(
        (client) {
          if (name.trim().isEmpty) {
            throw ArgumentError.value(name, 'name', 'Plan name cannot be empty');
          }
          if (securityUuid == null || securityUuid.trim().isEmpty) {
            throw ArgumentError.value(
              securityUuid,
              'securityUuid',
              'A security is required to create an investment plan',
            );
          }
          if (portfolioUuid == null || portfolioUuid.trim().isEmpty) {
            throw ArgumentError.value(
              portfolioUuid,
              'portfolioUuid',
              'A portfolio is required to create an investment plan',
            );
          }
          if (client.findSecurityByUuid(securityUuid) == null) {
            throw StateError('Security not found: $securityUuid');
          }
          if (client.findPortfolioByUuid(portfolioUuid) == null) {
            throw StateError('Portfolio not found: $portfolioUuid');
          }
          final normalizedAccountUuid =
              (accountUuid != null && accountUuid.trim().isNotEmpty)
                  ? accountUuid.trim()
                  : null;
          if (normalizedAccountUuid != null &&
              client.findAccountByUuid(normalizedAccountUuid) == null) {
            throw StateError('Account not found: $normalizedAccountUuid');
          }
          if (!amount.isFinite || amount <= 0) {
            throw ArgumentError.value(amount, 'amount', 'Plan amount must be greater than 0');
          }
          if (!fees.isFinite || fees < 0) {
            throw ArgumentError.value(fees, 'fees', 'Fees cannot be negative');
          }
          if (!taxes.isFinite || taxes < 0) {
            throw ArgumentError.value(taxes, 'taxes', 'Taxes cannot be negative');
          }
          if (intervalMonths <= 0) {
            throw ArgumentError.value(
              intervalMonths,
              'intervalMonths',
              'Interval months must be >= 1',
            );
          }
          return _append(
            client.plans,
            InvestmentPlan(
              name: name,
              note: note,
              securityUuid: securityUuid,
              portfolioUuid: portfolioUuid,
              accountUuid: normalizedAccountUuid,
              autoGenerate: autoGenerate,
              startDate: startDate ?? DateTime.now(),
              intervalMonths: intervalMonths,
              amountRaw: PpScale.doubleToAmount(amount),
              feesRaw: PpScale.doubleToAmount(fees),
              taxesRaw: PpScale.doubleToAmount(taxes),
            ),
          );
        },
        syncBackgroundAlerts: true,
        requestNotificationPermission: requestNotificationPermission,
      );

  /// Updates an existing [InvestmentPlan] by its session [internalId].
  /// Fails closed with [StateError] if [expectedEpoch] has changed (e.g. portfolio
  /// reloaded from XML/Protobuf while the dialog was open) or if the plan no
  /// longer exists — preventing silent duplication.
  Future<void> updateInvestmentPlan({
    required String internalId,
    required String name,
    String? note,
    bool clearNote = false,
    String? securityUuid,
    bool clearSecurity = false,
    String? portfolioUuid,
    bool clearPortfolio = false,
    String? accountUuid,
    bool clearAccount = false,
    bool? autoGenerate,
    DateTime? startDate,
    int? intervalMonths,
    required double amount,
    double fees = 0.0,
    double? taxes,
    int? expectedEpoch,
    bool requestNotificationPermission = true,
  }) =>
      _runMutation(
        (client) {
          _assertExpectedEpoch(expectedEpoch);
          if (!amount.isFinite || amount <= 0) {
            throw ArgumentError.value(amount, 'amount', 'Plan amount must be greater than 0');
          }
          if (!fees.isFinite || fees < 0) {
            throw ArgumentError.value(fees, 'fees', 'Fees cannot be negative');
          }
          if (taxes != null && (!taxes.isFinite || taxes < 0)) {
            throw ArgumentError.value(taxes, 'taxes', 'Taxes cannot be negative');
          }
          if (intervalMonths != null && intervalMonths <= 0) {
            throw ArgumentError.value(
              intervalMonths,
              'intervalMonths',
              'Interval months must be >= 1',
            );
          }
          final idx = client.plans.indexWhere((p) => p.internalId == internalId);
          if (idx < 0) {
            throw StateError(
              'Investment plan not found (portfolio may have reloaded): $internalId',
            );
          }
          final existing = client.plans[idx];
          final updated = InvestmentPlan(
            internalId: existing.internalId,
            name: name,
            note: clearNote ? null : (note ?? existing.note),
            securityUuid: clearSecurity ? null : (securityUuid ?? existing.securityUuid),
            portfolioUuid: clearPortfolio ? null : (portfolioUuid ?? existing.portfolioUuid),
            accountUuid: clearAccount ? null : (accountUuid ?? existing.accountUuid),
            autoGenerate: autoGenerate ?? existing.autoGenerate,
            startDate: startDate ?? existing.startDate,
            intervalMonths: intervalMonths ?? existing.intervalMonths,
            amountRaw: PpScale.doubleToAmount(amount),
            feesRaw: PpScale.doubleToAmount(fees),
            taxesRaw: taxes != null ? PpScale.doubleToAmount(taxes) : existing.taxesRaw,
            transactionUuids: List<String>.of(existing.transactionUuids),
            preservedChildrenXml: existing.preservedChildrenXml.toList(),
            preservedProtobufFields: existing.preservedProtobufFields.toList(),
          );
          return _replaceAt(client.plans, idx, updated);
        },
        syncBackgroundAlerts: true,
        requestNotificationPermission: requestNotificationPermission,
      );

  /// Dispatches to [createInvestmentPlan] when [internalId] is `null`, or strictly
  /// fail-closed [updateInvestmentPlan] when [internalId] is non-null.
  Future<void> saveInvestmentPlan({
    String? internalId,
    required String name,
    String? note,
    bool clearNote = false,
    String? securityUuid,
    bool clearSecurity = false,
    String? portfolioUuid,
    bool clearPortfolio = false,
    String? accountUuid,
    bool clearAccount = false,
    bool? autoGenerate,
    DateTime? startDate,
    int? intervalMonths,
    required double amount,
    double fees = 0.0,
    double? taxes,
    int? expectedEpoch,
    bool requestNotificationPermission = true,
  }) {
    if (internalId == null) {
      return createInvestmentPlan(
        name: name,
        note: clearNote ? null : note,
        securityUuid: clearSecurity ? null : securityUuid,
        portfolioUuid: clearPortfolio ? null : portfolioUuid,
        accountUuid: clearAccount ? null : accountUuid,
        autoGenerate: autoGenerate ?? false,
        startDate: startDate,
        intervalMonths: intervalMonths ?? 1,
        amount: amount,
        fees: fees,
        taxes: taxes ?? 0.0,
        requestNotificationPermission: requestNotificationPermission,
      );
    }
    return updateInvestmentPlan(
      internalId: internalId,
      name: name,
      note: note,
      clearNote: clearNote,
      securityUuid: securityUuid,
      clearSecurity: clearSecurity,
      portfolioUuid: portfolioUuid,
      clearPortfolio: clearPortfolio,
      accountUuid: accountUuid,
      clearAccount: clearAccount,
      autoGenerate: autoGenerate,
      startDate: startDate,
      intervalMonths: intervalMonths,
      amount: amount,
      fees: fees,
      taxes: taxes,
      expectedEpoch: expectedEpoch,
      requestNotificationPermission: requestNotificationPermission,
    );
  }

  /// Executes the live [InvestmentPlan] resolved by [planInternalId] (including
  /// cross-currency FX conversion & `GROSS_VALUE` unit preservation), persists
  /// atomically with full rollback on error, and refreshes background DCA alerts.
  Future<void> executeInvestmentPlanNow(
    String planInternalId, {
    double? customAmount,
    double? customUnitPrice,
    double? customShares,
    double? customFees,
    DateTime? customDate,
    int? expectedEpoch,
  }) =>
      _runMutation(
        (client) {
          _assertExpectedEpoch(expectedEpoch);
          final plan = client.findPlanByInternalId(planInternalId);
          if (plan == null) {
            throw StateError('Investment plan not found: $planInternalId');
          }
          final sec = client.findSecurityByUuid(plan.securityUuid);
          final port = client.findPortfolioByUuid(plan.portfolioUuid);
          final acc = client.findAccountByUuid(plan.accountUuid);
          if (sec == null || port == null) {
            throw StateError(
              'Cannot execute investment plan "${plan.name}": '
              'a valid security and portfolio are required.',
            );
          }
          if (plan.accountUuid != null && acc == null) {
            throw StateError(
              'Cannot execute investment plan "${plan.name}": '
              'the linked cash account no longer exists.',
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
          if (fees + plan.taxes >= amount) {
            throw StateError(
              'Cannot execute investment plan "${plan.name}": '
              'fees + taxes must be less than total amount.',
            );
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

          final prevPlanTxUuids = List<String>.of(plan.transactionUuids);
          VoidCallback? priceRollback;
          if (customUnitPrice != null && customUnitPrice > 0) {
            priceRollback = sec.capturePriceSnapshot();
            sec.upsertPrice(txDate, customUnitPrice);
          }

          final VoidCallback txRollback;
          try {
            txRollback = _applyBuyOrSellInMemory(
              client,
              portfolioUuid: port.uuid,
              accountUuid: acc?.uuid,
              securityUuid: sec.uuid,
              date: txDate,
              type: acc != null
                  ? PortfolioTransactionType.buy
                  : PortfolioTransactionType.deliveryInbound,
              shares: shares,
              totalAmount: amount,
              currencyCode: txCurrency,
              fees: fees,
              taxes: plan.taxes,
              note: 'DCA: ${plan.name}',
              explicitForexGrossAmount:
                  (isCrossCurrency && netForShares > 0 && netInSecCurrency > 0)
                      ? netInSecCurrency
                      : null,
            );
          } catch (_) {
            priceRollback?.call();
            rethrow;
          }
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
