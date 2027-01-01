import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/state/services/portfolio_crud_service.dart';

void main() {
  group('PortfolioCrudService ID-based live entity resolution', () {
    test('saveAccount & savePortfolio resolve live entities and preserve concurrent transactions/metadata',
        () async {
      final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
      acc.preservedChildrenXml.add('<accMeta>keep</accMeta>');
      final port = Portfolio(uuid: 'port-1', name: 'Depot', referenceAccountUuid: acc.uuid);
      port.preservedProtobufFields.add(Uint8List.fromList([7, 8, 9]));
      final sec = Security(uuid: 'sec-1', name: 'ETF', currencyCode: 'EUR');
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [port],
        securities: [sec],
      );
      final crud = PortfolioCrudService.inMemory(client);

      // Simulate concurrent mutations arriving while edit dialogs are open
      await crud.addAccountTransaction(
        accountUuid: acc.uuid,
        date: DateTime(2026, 6, 1),
        type: AccountTransactionType.deposit,
        amount: 1000.0,
      );
      await crud.addBuyOrSell(
        portfolioUuid: port.uuid,
        accountUuid: acc.uuid,
        securityUuid: sec.uuid,
        date: DateTime(2026, 6, 2),
        type: PortfolioTransactionType.buy,
        shares: 5.0,
        totalAmount: 500.0,
        currencyCode: 'EUR',
      );

      // Currency change MUST be rejected against live account transactions
      await expectLater(
        crud.saveAccount(uuid: acc.uuid, name: 'Renamed Cash', currencyCode: 'USD'),
        throwsStateError,
      );

      // Metadata-only edit via UUID preserves all live transactions & desktop metadata
      await crud.saveAccount(
        uuid: acc.uuid,
        name: 'Renamed Cash',
        currencyCode: 'EUR',
        note: 'Updated note',
      );
      final liveAcc = client.findAccountByUuid(acc.uuid)!;
      expect(liveAcc.name, 'Renamed Cash');
      expect(liveAcc.note, 'Updated note');
      expect(liveAcc.transactions, hasLength(2));
      expect(liveAcc.preservedChildrenXml, contains('<accMeta>keep</accMeta>'));

      await crud.savePortfolio(
        uuid: port.uuid,
        name: 'Renamed Depot',
        referenceAccountUuid: acc.uuid,
        note: 'Broker A',
      );
      final livePort = client.findPortfolioByUuid(port.uuid)!;
      expect(livePort.name, 'Renamed Depot');
      expect(livePort.note, 'Broker A');
      expect(livePort.transactions, hasLength(1));
      expect(livePort.preservedProtobufFields, hasLength(1));
    });

    test('saveSecurity resolves live entity and preserves prices & cached quotes fetched while dialog is open',
        () async {
      final sec = Security(
        uuid: 'sec-live',
        name: 'World ETF',
        currencyCode: 'EUR',
        tickerSymbol: 'IWDA.AS',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0)],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec]);
      final crud = PortfolioCrudService.inMemory(client);

      // Simulate quote refresh & manual price arriving while editor dialog is open
      await crud.upsertSecurityPrice(sec.uuid, DateTime(2026, 6, 1), 112.5);
      client.findSecurityByUuid(sec.uuid)!.applyCachedLatestPrice(DateTime(2026, 6, 2), 115.0);

      // Save edited metadata by UUID only
      await crud.saveSecurity(
        uuid: sec.uuid,
        name: 'MSCI World ETF',
        note: 'Core holding',
        clearTickerSymbol: true,
      );

      final liveSec = client.findSecurityByUuid(sec.uuid)!;
      expect(liveSec.name, 'MSCI World ETF');
      expect(liveSec.tickerSymbol, isNull);
      expect(liveSec.note, 'Core holding');
      expect(liveSec.prices, hasLength(2));
      expect(liveSec.latestPrice, closeTo(115.0, 1e-6));
      expect(liveSec.hasCachedQuotes, isTrue);
    });

    test('saveInvestmentPlan & executeInvestmentPlanNow resolve by internalId (immune to reordering & concurrent executions)',
        () async {
      final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'Depot');
      final sec = Security(
        uuid: 'sec-1',
        name: 'ETF',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 50.0)],
      );
      final planA = InvestmentPlan(
        internalId: 'plan-a',
        name: 'Plan A',
        securityUuid: sec.uuid,
        portfolioUuid: port.uuid,
        accountUuid: acc.uuid,
        startDate: DateTime(2026, 1, 1),
        amountRaw: PpScale.doubleToAmount(100.0),
      );
      final planB = InvestmentPlan(
        internalId: 'plan-b',
        name: 'Plan B',
        securityUuid: sec.uuid,
        portfolioUuid: port.uuid,
        accountUuid: acc.uuid,
        startDate: DateTime(2026, 1, 15),
        amountRaw: PpScale.doubleToAmount(250.0),
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [port],
        securities: [sec],
        plans: [planA, planB],
      );
      final crud = PortfolioCrudService.inMemory(client);

      // Concurrent execution on Plan B AND removal of Plan A (shifting indices!)
      await crud.executeInvestmentPlanNow(planB.internalId);
      client.plans.removeWhere((p) => p.internalId == planA.internalId);

      // Saving Plan B by internalId MUST update Plan B and preserve its live transactionUuids
      await crud.saveInvestmentPlan(
        internalId: planB.internalId,
        name: 'Plan B Updated',
        securityUuid: sec.uuid,
        portfolioUuid: port.uuid,
        accountUuid: acc.uuid,
        amount: 300.0,
        fees: 1.5,
      );

      expect(client.plans, hasLength(1));
      final liveB = client.findPlanByInternalId('plan-b')!;
      expect(liveB.name, 'Plan B Updated');
      expect(liveB.amount, closeTo(300.0, 1e-6));
      expect(liveB.fees, closeTo(1.5, 1e-6));
      expect(liveB.transactionUuids, hasLength(1));

      // Executing deleted Plan A MUST fail with StateError instead of mutating stale object
      await expectLater(
        crud.executeInvestmentPlanNow('plan-a'),
        throwsStateError,
      );
    });

    test('saveWatchlist & deleteWatchlist resolve by internalId (immune to concurrent index shifts)',
        () async {
      final wl1 = Watchlist(internalId: 'wl-1', name: 'First', securityUuids: ['sec-1']);
      final wl2 = Watchlist(internalId: 'wl-2', name: 'Second', securityUuids: ['sec-2']);
      final wl3 = Watchlist(internalId: 'wl-3', name: 'Third', securityUuids: ['sec-3']);
      final client = PortfolioClient(baseCurrency: 'EUR', watchlists: [wl1, wl2, wl3]);
      final crud = PortfolioCrudService.inMemory(client);

      // Remove wl1 first (shifts indices of wl2 and wl3)
      await crud.deleteWatchlist('wl-1');
      // Delete wl3 by internalId -> MUST delete wl3, leaving wl2 intact!
      await crud.deleteWatchlist('wl-3');
      expect(client.watchlists.map((w) => w.internalId).toList(), ['wl-2']);

      // Re-deleting already-removed wl3 is a clean no-op
      await crud.deleteWatchlist('wl-3');
      expect(client.watchlists.map((w) => w.internalId).toList(), ['wl-2']);

      // Updating wl2 by internalId updates in place
      await crud.saveWatchlist(
        internalId: 'wl-2',
        name: 'Second Renamed',
        securityUuids: ['sec-2', 'sec-9'],
      );
      expect(client.watchlists.single.name, 'Second Renamed');
      expect(client.watchlists.single.securityUuids, ['sec-2', 'sec-9']);
    });

    test('Taxonomy & Classification mutations resolve live tree by ID and fail closed when missing',
        () async {
      final sec = Security(uuid: 'sec-1', name: 'ETF', currencyCode: 'EUR');
      final tax = Taxonomy(
        id: 'tax-1',
        name: 'Asset Classes',
        root: Classification(id: 'root-1', name: 'Root', weight: 10000),
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        taxonomies: [tax],
      );
      final crud = PortfolioCrudService.inMemory(client);

      await crud.addClassification(
        taxonomyId: tax.id,
        parentClassificationId: tax.root.id,
        id: 'cls-eq',
        name: 'Equities',
        weight: 7000,
      );
      expect(tax.root.children.single.id, 'cls-eq');
      expect(tax.root.children.single.rank, 0);

      await crud.updateClassificationTargetWeight('cls-eq', 8000, taxonomyId: tax.id);
      expect(client.findClassificationById('cls-eq', taxonomyId: tax.id)!.weight, 8000);

      await crud.toggleVehicleAssignment(
        'cls-eq',
        InvestmentVehicleType.security,
        sec.uuid,
        taxonomyId: tax.id,
      );
      expect(client.findClassificationById('cls-eq')!.assignments, hasLength(1));

      await expectLater(
        crud.addClassification(parentClassificationId: 'missing-cls', name: 'X'),
        throwsStateError,
      );
      await expectLater(
        crud.updateClassificationTargetWeight('missing-cls', 5000),
        throwsStateError,
      );
      await expectLater(
        crud.toggleVehicleAssignment('missing-cls', InvestmentVehicleType.security, sec.uuid),
        throwsStateError,
      );
    });

    test('Queued mutations snapshot caller lists eagerly and fail cleanly on missing target UUIDs',
        () async {
      final client = PortfolioClient(baseCurrency: 'EUR');
      final gate = Completer<void>();
      final crud = PortfolioCrudService((
        mutator, {
        bool persist = true,
        bool syncBackgroundAlerts = false,
        bool requestNotificationPermission = false,
      }) async {
        await gate.future;
        mutator(client);
      });

      final callerUuids = <String>['sec-a'];
      final callerDims = <String>['Sector'];
      final wlFuture = crud.saveWatchlist(name: 'Queued WL', securityUuids: callerUuids);
      final taxFuture = crud.saveTaxonomy(name: 'Queued Tax', dimensions: callerDims);

      // Mutate caller lists while mutations are still queued
      callerUuids.add('sec-mutated-later');
      callerDims.add('MutatedLater');

      gate.complete();
      await Future.wait<void>([wlFuture, taxFuture]);

      expect(client.watchlists.single.securityUuids, ['sec-a']);
      expect(client.taxonomies.single.dimensions, ['Sector']);

      final syncCrud = PortfolioCrudService.inMemory(client);
      await expectLater(
        syncCrud.upsertSecurityPrice('missing-sec', DateTime(2026, 6, 1), 10.0),
        throwsStateError,
      );
      await expectLater(
        syncCrud.addBuyOrSell(
          portfolioUuid: 'missing-port',
          securityUuid: 'missing-sec',
          date: DateTime(2026, 6, 1),
          type: PortfolioTransactionType.buy,
          shares: 1.0,
          totalAmount: 100.0,
          currencyCode: 'EUR',
        ),
        throwsStateError,
      );
      await expectLater(
        syncCrud.addAccountTransaction(
          accountUuid: 'missing-acc',
          date: DateTime(2026, 6, 1),
          type: AccountTransactionType.deposit,
          amount: 100.0,
        ),
        throwsStateError,
      );
    });
  });
}
