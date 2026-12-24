part of '../portfolio_providers.dart';

extension PortfolioCrudExtension on PortfolioController {
  // ---------------------------------------------------------------------------
  // TRANSACTIONS CRUD
  // ---------------------------------------------------------------------------

  VoidCallback _captureTransactionRollback(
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
    if (extraPortfolio != null) {
      portSnapshots.putIfAbsent(
        extraPortfolio,
        () => List<PortfolioTransaction>.of(extraPortfolio.transactions),
      );
    }
    if (extraOriginalPortfolio != null) {
      portSnapshots.putIfAbsent(
        extraOriginalPortfolio,
        () => List<PortfolioTransaction>.of(extraOriginalPortfolio.transactions),
      );
    }
    final accSnapshots = <Account, List<AccountTransaction>>{
      for (final a in client.accounts) a: List<AccountTransaction>.of(a.transactions),
    };
    if (extraAccount != null) {
      accSnapshots.putIfAbsent(
        extraAccount,
        () => List<AccountTransaction>.of(extraAccount.transactions),
      );
    }
    if (extraOriginalAccount != null) {
      accSnapshots.putIfAbsent(
        extraOriginalAccount,
        () => List<AccountTransaction>.of(extraOriginalAccount.transactions),
      );
    }
    if (extraTargetAccount != null) {
      accSnapshots.putIfAbsent(
        extraTargetAccount,
        () => List<AccountTransaction>.of(extraTargetAccount.transactions),
      );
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
  }) async {
    final client = _s.client;
    if (client == null) return;

    final addedPendingSec = pendingNewSecurity != null &&
        !client.securities.any((s) => s.uuid == pendingNewSecurity.uuid);
    final rollback = persist
        ? _captureTransactionRollback(
            client,
            extraPortfolio: portfolio,
            extraOriginalPortfolio: originalPortfolio,
            extraAccount: account,
            extraOriginalAccount: originalAccount,
            addedPendingSecurity: addedPendingSec ? pendingNewSecurity : null,
          )
        : null;

    if (addedPendingSec) {
      client.securities.add(pendingNewSecurity);
    }

    // Remove the original transaction from its ORIGINAL container (prevents duplication
    // if the user moved the tx to a different portfolio or switched from account -> security!)
    if (existingTx != null) {
      final ownerPort = originalPortfolio ??
          client.portfolios
              .where((p) => p.transactions.any((t) => t.uuid == existingTx.uuid))
              .firstOrNull ??
          portfolio;
      await deletePortfolioTransaction(ownerPort, existingTx, persist: false);
    } else if (originalAccountTx != null) {
      final ownerAcc = originalAccount ??
          client.accounts
              .where((a) => a.transactions.any((t) => t.uuid == originalAccountTx.uuid))
              .firstOrNull;
      if (ownerAcc != null) {
        await deleteAccountTransaction(ownerAcc, originalAccountTx, persist: false);
      }
    }

    // Preserve any existing GROSS_VALUE forex units (embedded broker FX rate!),
    // or attach an explicitly constructed GROSS_VALUE unit (e.g. multi-currency DCA).
    final preservedGrossUnits = grossValueUnit != null
        ? <TransactionUnit>[grossValueUnit]
        : (existingTx?.units
                .where((u) => u.type == TransactionUnitType.grossValue)
                .toList() ??
            const <TransactionUnit>[]);

    final units = <TransactionUnit>[...preservedGrossUnits];
    if (fees > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.fee,
        currencyCode: currencyCode,
        amountRaw: PpScale.doubleToAmount(fees),
      ));
    }
    if (taxes > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.tax,
        currencyCode: currencyCode,
        amountRaw: PpScale.doubleToAmount(taxes),
      ));
    }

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
    if (persist) await _persistMutation(onErrorRollback: rollback);
  }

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
  }) async {
    final client = _s.client;
    if (client == null) return;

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

    // Remove the original transaction from its ORIGINAL container (prevents duplication/orphans!)
    if (originalPortfolioTx != null) {
      final ownerPort = originalPortfolio ??
          client.portfolios
              .where((p) => p.transactions.any((t) => t.uuid == originalPortfolioTx.uuid))
              .firstOrNull;
      if (ownerPort != null) {
        await deletePortfolioTransaction(ownerPort, originalPortfolioTx, persist: false);
      }
    } else if (existingTx != null) {
      final ownerAcc = originalAccount ??
          client.accounts
              .where((a) => a.transactions.any((t) => t.uuid == existingTx.uuid))
              .firstOrNull ??
          account;
      await deleteAccountTransaction(ownerAcc, existingTx, persist: false);
    }

    final preservedGrossUnits = existingTx?.units
            .where((u) => u.type == TransactionUnitType.grossValue)
            .toList() ??
        const <TransactionUnit>[];

    final units = <TransactionUnit>[...preservedGrossUnits];
    if (fees > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.fee,
        currencyCode: account.currencyCode,
        amountRaw: PpScale.doubleToAmount(fees),
      ));
    }
    if (taxes > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.tax,
        currencyCode: account.currencyCode,
        amountRaw: PpScale.doubleToAmount(taxes),
      ));
    }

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
    await _persistMutation(onErrorRollback: rollback);
  }

  Future<void> deletePortfolioTransaction(
    Portfolio portfolio,
    PortfolioTransaction tx, {
    bool persist = true,
  }) async {
    final client = _s.client;
    final rollback = (persist && client != null)
        ? _captureTransactionRollback(client, extraPortfolio: portfolio)
        : null;
    portfolio.transactions.removeWhere((t) => t.uuid == tx.uuid);
    final cross = tx.crossEntry;
    if (cross != null && client != null) {
      if (cross.type == CrossEntryType.buySell && cross.accountUuid != null) {
        final acc = client.findAccountByUuid(cross.accountUuid);
        acc?.transactions.removeWhere((t) => t.uuid == cross.accountTransactionUuid);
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
    if (persist) await _persistMutation(onErrorRollback: rollback);
  }

  Future<void> deleteAccountTransaction(
    Account account,
    AccountTransaction tx, {
    bool persist = true,
  }) async {
    final client = _s.client;
    final rollback = (persist && client != null)
        ? _captureTransactionRollback(client, extraAccount: account)
        : null;
    account.transactions.removeWhere((t) => t.uuid == tx.uuid);
    final cross = tx.crossEntry;
    if (cross != null && client != null) {
      if (cross.type == CrossEntryType.buySell && cross.portfolioUuid != null) {
        final port = client.findPortfolioByUuid(cross.portfolioUuid);
        port?.transactions.removeWhere((t) => t.uuid == cross.portfolioTransactionUuid);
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
    if (persist) await _persistMutation(onErrorRollback: rollback);
  }

  // ---------------------------------------------------------------------------
  // SECURITIES, ACCOUNTS, PORTFOLIOS, TAXONOMIES, WATCHLISTS, PLANS CRUD
  // ---------------------------------------------------------------------------

  Future<void> saveSecurity(Security sec, {bool persist = true}) async {
    final client = _s.client;
    if (client == null) return;
    final idx = client.securities.indexWhere((s) => s.uuid == sec.uuid);
    if (idx >= 0) {
      client.securities[idx] = sec;
    } else {
      client.securities.add(sec);
    }
    if (persist) await _persistMutation();
  }

  Future<void> upsertSecurityPrice(Security sec, DateTime date, double price) async {
    sec.upsertPrice(date, price);
    await _persistMutation();
  }

  Future<void> saveAccount(Account acc) async {
    final client = _s.client;
    if (client == null) return;
    final idx = client.accounts.indexWhere((a) => a.uuid == acc.uuid);
    if (idx >= 0) {
      client.accounts[idx] = acc;
    } else {
      client.accounts.add(acc);
    }
    await _persistMutation();
  }

  Future<void> savePortfolio(Portfolio port) async {
    final client = _s.client;
    if (client == null) return;
    final idx = client.portfolios.indexWhere((p) => p.uuid == port.uuid);
    if (idx >= 0) {
      client.portfolios[idx] = port;
    } else {
      client.portfolios.add(port);
    }
    await _persistMutation();
  }

  Future<void> saveTaxonomy(Taxonomy tax) async {
    final client = _s.client;
    if (client == null) return;
    final idx = client.taxonomies.indexWhere((t) => t.id == tax.id);
    if (idx >= 0) {
      client.taxonomies[idx] = tax;
    } else {
      client.taxonomies.add(tax);
    }
    await _persistMutation();
  }

  Future<void> updateClassificationTargetWeight(Classification cls, int weightOutOf10000) async {
    cls.weight = weightOutOf10000.clamp(0, PpScale.weightFactor);
    await _persistMutation();
  }

  Future<void> toggleVehicleAssignment(
    Classification cls,
    InvestmentVehicleType type,
    String vehicleUuid,
  ) async {
    final idx = cls.assignments.indexWhere(
      (a) => a.vehicleType == type && a.vehicleUuid == vehicleUuid,
    );
    if (idx >= 0) {
      cls.assignments.removeAt(idx);
    } else {
      cls.assignments.add(ClassificationAssignment(vehicleType: type, vehicleUuid: vehicleUuid));
    }
    await _persistMutation();
  }

  Future<void> saveWatchlist(Watchlist watchlist, {int? replaceIndex}) async {
    final client = _s.client;
    if (client == null) return;
    if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < client.watchlists.length) {
      client.watchlists[replaceIndex] = watchlist;
    } else {
      client.watchlists.add(watchlist);
    }
    await _persistMutation();
  }

  Future<void> deleteWatchlist(int index) async {
    final client = _s.client;
    if (client == null || index < 0 || index >= client.watchlists.length) return;
    client.watchlists.removeAt(index);
    await _persistMutation();
  }

  Future<void> saveInvestmentPlan(InvestmentPlan plan, {int? replaceIndex}) async {
    final client = _s.client;
    if (client == null) return;
    if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < client.plans.length) {
      client.plans[replaceIndex] = plan;
    } else {
      client.plans.add(plan);
    }
    await _persistMutation();
    unawaited(BackgroundAlertsScheduler.syncForClient(client));
  }

  Future<void> executeInvestmentPlanNow(
    InvestmentPlan plan, {
    double? customAmount,
    double? customUnitPrice,
    double? customShares,
    double? customFees,
    DateTime? customDate,
  }) async {
    final client = _s.client;
    if (client == null) return;
    final sec = client.findSecurityByUuid(plan.securityUuid);
    final port = client.findPortfolioByUuid(plan.portfolioUuid);
    final acc = client.findAccountByUuid(plan.accountUuid);
    if (sec == null || port == null) return;

    final txDate = customDate ?? DateTime.now();
    final amount = customAmount ?? plan.amount;
    final fees = customFees ?? plan.fees;
    final txCurrency = acc?.currencyCode ?? sec.currencyCode;
    final secCurrency = sec.currencyCode;
    final isCrossCurrency = txCurrency.toUpperCase() != secCurrency.toUpperCase();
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

    if (customUnitPrice != null && customUnitPrice > 0) {
      sec.upsertPrice(txDate, customUnitPrice);
    }

    await addBuyOrSell(
      portfolio: port,
      account: acc,
      security: sec,
      date: txDate,
      type: acc != null ? PortfolioTransactionType.buy : PortfolioTransactionType.deliveryInbound,
      shares: shares,
      totalAmount: amount,
      currencyCode: txCurrency,
      fees: fees,
      taxes: plan.taxes,
      note: 'Plan DCA : ${plan.name}',
      grossValueUnit: grossValueUnit,
      persist: false, // Persist ONCE after linking plan.transactionUuids!
    );
    if (port.transactions.isNotEmpty) {
      plan.transactionUuids.add(port.transactions.last.uuid);
    }
    await _persistMutation();
    unawaited(BackgroundAlertsScheduler.syncForClient(client));
  }

}
