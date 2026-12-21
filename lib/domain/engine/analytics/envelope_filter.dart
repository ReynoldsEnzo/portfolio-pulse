part of '../portfolio_analytics.dart';

class _EnvelopeFilterEngine {
  /// Clones [acc] for a scoped envelope view, converting:
  /// 1. Any `transferIn`/`transferOut` whose counterparty account lies outside [includedAccUuids]
  ///    into `deposit`/`removal`.
  /// 2. Any `buy`/`sell` whose counterparty portfolio lies outside [includedPortUuids]
  ///    (for example when viewing a standalone cash account!) into `removal`/`deposit`.
  /// This ensures TTWROR treats cross-envelope cash flows as external flows with zero false spikes/crashes.
  static Account _scopeAccount(
    Account acc,
    Set<String> includedAccUuids, {
    Set<String> includedPortUuids = const {},
  }) {
    final scopedTxs = acc.transactions.map((tx) {
      if (tx.type == AccountTransactionType.transferIn) {
        final fromUuid = tx.crossEntry?.accountFromUuid;
        if (fromUuid == null || !includedAccUuids.contains(fromUuid)) {
          return AccountTransaction(
            uuid: tx.uuid,
            date: tx.date,
            currencyCode: tx.currencyCode,
            amountRaw: tx.amountRaw,
            sharesRaw: tx.sharesRaw,
            type: AccountTransactionType.deposit,
            securityUuid: tx.securityUuid,
            note: tx.note,
            source: tx.source,
            units: tx.units,
            updatedAt: tx.updatedAt,
          );
        }
      } else if (tx.type == AccountTransactionType.transferOut) {
        final toUuid = tx.crossEntry?.accountToUuid;
        if (toUuid == null || !includedAccUuids.contains(toUuid)) {
          return AccountTransaction(
            uuid: tx.uuid,
            date: tx.date,
            currencyCode: tx.currencyCode,
            amountRaw: tx.amountRaw,
            sharesRaw: tx.sharesRaw,
            type: AccountTransactionType.removal,
            securityUuid: tx.securityUuid,
            note: tx.note,
            source: tx.source,
            units: tx.units,
            updatedAt: tx.updatedAt,
          );
        }
      } else if (tx.type == AccountTransactionType.buy) {
        final portUuid = tx.crossEntry?.portfolioUuid;
        if (portUuid == null || !includedPortUuids.contains(portUuid)) {
          return AccountTransaction(
            uuid: tx.uuid,
            date: tx.date,
            currencyCode: tx.currencyCode,
            amountRaw: tx.amountRaw,
            sharesRaw: tx.sharesRaw,
            type: AccountTransactionType.removal,
            securityUuid: tx.securityUuid,
            note: tx.note,
            source: tx.source,
            units: tx.units,
            updatedAt: tx.updatedAt,
          );
        }
      } else if (tx.type == AccountTransactionType.sell) {
        final portUuid = tx.crossEntry?.portfolioUuid;
        if (portUuid == null || !includedPortUuids.contains(portUuid)) {
          return AccountTransaction(
            uuid: tx.uuid,
            date: tx.date,
            currencyCode: tx.currencyCode,
            amountRaw: tx.amountRaw,
            sharesRaw: tx.sharesRaw,
            type: AccountTransactionType.deposit,
            securityUuid: tx.securityUuid,
            note: tx.note,
            source: tx.source,
            units: tx.units,
            updatedAt: tx.updatedAt,
          );
        }
      }
      return tx;
    }).toList();

    return Account(
      uuid: acc.uuid,
      name: acc.name,
      currencyCode: acc.currencyCode,
      isRetired: acc.isRetired,
      note: acc.note,
      updatedAt: acc.updatedAt,
      transactions: scopedTxs,
    );
  }

  // ===========================================================================
  // v1.3.0 ANALYTICS: ENVELOPE FILTERING, BUY-ONLY REBALANCE, FIRE & FORECAST
  // ===========================================================================

  /// Creates a lightweight filtered view of [client] scoped to a single [portfolioUuid]
  /// or a single [accountUuid]. Any Buy/Sell whose linked cash account is outside the
  /// scope, and any cross-scope cash or security transfer, is transparently converted
  /// to an external flow so TTWROR, IRR, and invested capital remain mathematically exact.
  static PortfolioClient createFilteredClient(
    PortfolioClient client, {
    String? portfolioUuid,
    String? accountUuid,
  }) {
    if (portfolioUuid == null && accountUuid == null) return client;

    if (accountUuid != null) {
      final acc = client.findAccountByUuid(accountUuid);
      if (acc == null) return client;
      final scopedAcc = _scopeAccount(acc, {acc.uuid});
      return PortfolioClient(
        version: client.version,
        baseCurrency: client.baseCurrency,
        securities: client.securities,
        accounts: [scopedAcc],
        portfolios: const [],
        taxonomies: client.taxonomies,
        watchlists: client.watchlists,
        plans: client.plans,
        exchangeRates: client.exchangeRates,
      );
    }

    final port = client.findPortfolioByUuid(portfolioUuid);
    if (port == null) return client;

    // Include reference account only if it belongs exclusively to this portfolio
    final rawAccounts = <Account>[];
    if (port.referenceAccountUuid != null) {
      final refCount = client.portfolios
          .where((p) => p.referenceAccountUuid == port.referenceAccountUuid)
          .length;
      if (refCount == 1) {
        final refAcc = client.findAccountByUuid(port.referenceAccountUuid);
        if (refAcc != null) rawAccounts.add(refAcc);
      }
    }
    final includedAccUuids = rawAccounts.map((a) => a.uuid).toSet();
    final includedAccounts = [
      for (final acc in rawAccounts)
        _scopeAccount(
          acc,
          includedAccUuids,
          includedPortUuids: {port.uuid},
        ),
    ];

    // Clone portfolio transactions:
    // 1. Convert Buy/Sell whose cash account is excluded into DeliveryInbound/Outbound
    // 2. Convert TransferIn/TransferOut into DeliveryInbound/Outbound so FIFO holdings
    //    and performance calculations agree 100% on single-portfolio envelopes!
    final scopedTxs = port.transactions.map((tx) {
      final linkedAcc = tx.crossEntry?.accountUuid;
      final accountIncluded = linkedAcc != null && includedAccUuids.contains(linkedAcc);
      if ((!accountIncluded && tx.type == PortfolioTransactionType.buy) ||
          tx.type == PortfolioTransactionType.transferIn) {
        return PortfolioTransaction(
          uuid: tx.uuid,
          date: tx.date,
          currencyCode: tx.currencyCode,
          amountRaw: tx.amountRaw,
          sharesRaw: tx.sharesRaw,
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: tx.securityUuid,
          note: tx.note,
          units: tx.units,
          updatedAt: tx.updatedAt,
        );
      }
      if ((!accountIncluded && tx.type == PortfolioTransactionType.sell) ||
          tx.type == PortfolioTransactionType.transferOut) {
        return PortfolioTransaction(
          uuid: tx.uuid,
          date: tx.date,
          currencyCode: tx.currencyCode,
          amountRaw: tx.amountRaw,
          sharesRaw: tx.sharesRaw,
          type: PortfolioTransactionType.deliveryOutbound,
          securityUuid: tx.securityUuid,
          note: tx.note,
          units: tx.units,
          updatedAt: tx.updatedAt,
        );
      }
      return tx;
    }).toList();

    final scopedPort = Portfolio(
      uuid: port.uuid,
      name: port.name,
      referenceAccountUuid: includedAccounts.isNotEmpty ? includedAccounts.first.uuid : null,
      isRetired: port.isRetired,
      note: port.note,
      transactions: scopedTxs,
      updatedAt: port.updatedAt,
    );

    return PortfolioClient(
      version: client.version,
      baseCurrency: client.baseCurrency,
      securities: client.securities,
      accounts: includedAccounts,
      portfolios: [scopedPort],
      taxonomies: client.taxonomies,
      watchlists: client.watchlists,
      plans: client.plans,
      exchangeRates: client.exchangeRates,
    );
  }

}
