import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

XmlElement _resolveRelativeXPath(XmlElement el) {
  final ref = el.getAttribute('reference');
  if (ref == null || ref.isEmpty) return el;
  XmlElement? current = el;
  for (final seg in ref.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      current = current?.parentElement;
      if (current == null) {
        throw StateError('Broken XPath "$ref" climbed above root');
      }
      continue;
    }
    final m = RegExp(r'^([^\[]+)(?:\[(\d+)\])?$').firstMatch(seg)!;
    final tag = m.group(1)!;
    final idx = m.group(2) != null ? int.parse(m.group(2)!) : 1;
    int seen = 0;
    XmlElement? found;
    for (final c in current!.childElements) {
      if (c.name.local == tag) {
        seen++;
        if (seen == idx) {
          found = c;
          break;
        }
      }
    }
    if (found == null) {
      throw StateError('Dangling XPath "$ref" at "$seg"');
    }
    current = found;
  }
  return current!;
}

void _assertStrictlyBackwardXStreamRefs(String xmlStr) {
  final doc = XmlDocument.parse(xmlStr);
  final order = <XmlElement, int>{};
  int i = 0;
  for (final el in doc.descendants.whereType<XmlElement>()) {
    order[el] = i++;
  }
  for (final el in doc.descendants.whereType<XmlElement>()) {
    final ref = el.getAttribute('reference');
    if (ref == null) continue;
    final target = _resolveRelativeXPath(el);
    expect(
      order[target]!,
      lessThan(order[el]!),
      reason:
          'Forward XPath reference "$ref" from <${el.name.qualified}> to <${target.name.qualified}>',
    );
    expect(
      target.getAttribute('reference'),
      isNull,
      reason: 'Reference "$ref" points to another reference element instead of the serialized object',
    );
  }
}

void main() {
  group('XML Encoder: Zero Forward XPath References (XStream single-pass compatibility)', () {
    test('buySell, accountTransfer, portfolioTransfer, forward referenceAccount, and plans emit strictly backward references', () {
      final sec = Security(uuid: 'sec-1', name: 'MSCI World', currencyCode: 'EUR');
      final acc1 = Account(uuid: 'acc-1', name: 'Cash 1', currencyCode: 'EUR');
      final acc2 = Account(uuid: 'acc-2', name: 'Cash 2', currencyCode: 'USD');
      // Portfolio 1 references Account 2 (which comes AFTER Account 1 in <accounts>)!
      final port1 = Portfolio(uuid: 'port-1', name: 'Depot 1', referenceAccountUuid: acc2.uuid);
      final port2 = Portfolio(uuid: 'port-2', name: 'Depot 2', referenceAccountUuid: acc1.uuid);

      // 1. BuySell between Account 1 and Portfolio 1
      final buyPtx = PortfolioTransaction(
        uuid: 'ptx-buy-1',
        date: DateTime(2025, 3, 1, 10, 0),
        currencyCode: 'EUR',
        amountRaw: 10000,
        sharesRaw: 100000000,
        type: PortfolioTransactionType.buy,
        securityUuid: sec.uuid,
      );
      final buyAtx = AccountTransaction(
        uuid: 'atx-buy-1',
        date: DateTime(2025, 3, 1, 10, 0),
        currencyCode: 'EUR',
        amountRaw: 10000,
        sharesRaw: 100000000,
        type: AccountTransactionType.buy,
        securityUuid: sec.uuid,
      );
      final buyCross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port1.uuid,
        portfolioTransactionUuid: buyPtx.uuid,
        accountUuid: acc1.uuid,
        accountTransactionUuid: buyAtx.uuid,
      );
      buyPtx.crossEntry = buyCross;
      buyAtx.crossEntry = buyCross;
      acc1.transactions.add(buyAtx);
      port1.transactions.add(buyPtx);

      // 2. Account transfer from Account 1 -> Account 2
      final xferOut = AccountTransaction(
        uuid: 'atx-xfer-out',
        date: DateTime(2025, 3, 2, 11, 0),
        currencyCode: 'EUR',
        amountRaw: 50000,
        type: AccountTransactionType.transferOut,
      );
      final xferIn = AccountTransaction(
        uuid: 'atx-xfer-in',
        date: DateTime(2025, 3, 2, 11, 0),
        currencyCode: 'USD',
        amountRaw: 55000,
        type: AccountTransactionType.transferIn,
      );
      final accXferCross = CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: acc1.uuid,
        accountFromTxUuid: xferOut.uuid,
        accountToUuid: acc2.uuid,
        accountToTxUuid: xferIn.uuid,
      );
      xferOut.crossEntry = accXferCross;
      xferIn.crossEntry = accXferCross;
      acc1.transactions.add(xferOut);
      acc2.transactions.add(xferIn);

      // 3. Portfolio transfer from Portfolio 1 -> Portfolio 2
      final pXferOut = PortfolioTransaction(
        uuid: 'ptx-xfer-out',
        date: DateTime(2025, 3, 3, 12, 0),
        currencyCode: 'EUR',
        amountRaw: 10000,
        sharesRaw: 100000000,
        type: PortfolioTransactionType.transferOut,
        securityUuid: sec.uuid,
      );
      final pXferIn = PortfolioTransaction(
        uuid: 'ptx-xfer-in',
        date: DateTime(2025, 3, 3, 12, 0),
        currencyCode: 'EUR',
        amountRaw: 10000,
        sharesRaw: 100000000,
        type: PortfolioTransactionType.transferIn,
        securityUuid: sec.uuid,
      );
      final portXferCross = CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: port1.uuid,
        portfolioFromTxUuid: pXferOut.uuid,
        portfolioToUuid: port2.uuid,
        portfolioToTxUuid: pXferIn.uuid,
      );
      pXferOut.crossEntry = portXferCross;
      pXferIn.crossEntry = portXferCross;
      port1.transactions.add(pXferOut);
      port2.transactions.add(pXferIn);

      final plan = InvestmentPlan(
        name: 'Monthly Plan',
        securityUuid: sec.uuid,
        portfolioUuid: port1.uuid,
        accountUuid: acc2.uuid,
        startDate: DateTime(2025, 3, 1),
        amountRaw: 10000,
        transactionUuids: [buyPtx.uuid, xferIn.uuid],
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc1, acc2],
        portfolios: [port1, port2],
        plans: [plan],
      );

      final xmlStr = PortfolioXmlCodec.encodeXml(client);
      _assertStrictlyBackwardXStreamRefs(xmlStr);

      // Verify full decode round-trip & byte-for-byte idempotence
      final decoded = PortfolioXmlCodec.decodeXml(xmlStr);
      expect(decoded.accounts, hasLength(2));
      expect(decoded.portfolios, hasLength(2));
      expect(decoded.portfolios[0].referenceAccountUuid, acc2.uuid);
      expect(decoded.portfolios[1].referenceAccountUuid, acc1.uuid);
      expect(decoded.portfolios[0].transactions[0].crossEntry?.accountTransactionUuid, buyAtx.uuid);
      expect(decoded.portfolios[1].transactions[0].crossEntry?.portfolioFromTxUuid, pXferOut.uuid);
      expect(decoded.accounts[1].transactions[0].crossEntry?.accountFromTxUuid, xferOut.uuid);
      expect(decoded.plans.single.transactionUuids, [buyPtx.uuid, xferIn.uuid]);

      final xmlStr2 = PortfolioXmlCodec.encodeXml(decoded);
      expect(xmlStr2, equals(xmlStr));
    });

    test('Non-standard xmlSectionOrder (<taxonomies> before <securities>/<accounts>) materializes assignments instead of dropping them', () {
      final sec = Security(uuid: 'sec-1', name: 'MSCI World', currencyCode: 'EUR');
      final acc = Account(uuid: 'acc-1', name: 'Cash EUR', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'Depot', referenceAccountUuid: acc.uuid);
      final tax = Taxonomy(
        id: 'tax-1',
        name: 'Asset Allocation',
        root: Classification(
          id: 'cls-root',
          name: 'Root',
          weight: 10000,
          children: [
            Classification(
              id: 'cls-eq',
              name: 'Equities',
              weight: 10000,
              assignments: [
                ClassificationAssignment(
                  vehicleType: InvestmentVehicleType.security,
                  vehicleUuid: sec.uuid,
                  weight: 10000,
                  rank: 0,
                ),
                ClassificationAssignment(
                  vehicleType: InvestmentVehicleType.account,
                  vehicleUuid: acc.uuid,
                  weight: 5000,
                  rank: 1,
                ),
              ],
            ),
          ],
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
        taxonomies: [tax],
        xmlSectionOrder: const [
          'version',
          'baseCurrency',
          'taxonomies',
          'portfolios',
          'accounts',
          'securities',
          'watchlists',
          'plans',
          'properties',
        ],
      );

      final xmlStr = PortfolioXmlCodec.encodeXml(client);
      _assertStrictlyBackwardXStreamRefs(xmlStr);

      final decoded = PortfolioXmlCodec.decodeXml(xmlStr);
      expect(decoded.securities.single.uuid, sec.uuid);
      expect(decoded.accounts.single.uuid, acc.uuid);
      expect(decoded.portfolios.single.referenceAccountUuid, acc.uuid);
      final assignments = decoded.taxonomies.single.root.children.single.assignments;
      expect(assignments, hasLength(2));
      expect(assignments[0].vehicleType, InvestmentVehicleType.security);
      expect(assignments[0].vehicleUuid, sec.uuid);
      expect(assignments[1].vehicleType, InvestmentVehicleType.account);
      expect(assignments[1].vehicleUuid, acc.uuid);

      // Second round-trip remains strictly byte-for-byte idempotent.
      expect(PortfolioXmlCodec.encodeXml(decoded), equals(xmlStr));
    });

    test('Non-standard xmlSectionOrder (<dashboards> before domain sections) materializes preserved _pp_xstream_ref and omits deleted targets', () {
      const nonStandardXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client id="1">
  <version>69</version>
  <baseCurrency>EUR</baseCurrency>
  <dashboards id="50">
    <dashboard id="51">
      <name>Overview</name>
      <widget id="52">
        <security reference="3"/>
        <account reference="10"/>
        <portfolio reference="15"/>
        <taxonomy reference="22"/>
        <classification reference="26"/>
      </widget>
    </dashboard>
  </dashboards>
  <securities id="2">
    <security id="3">
      <uuid>sec-1</uuid>
      <name>World ETF</name>
      <currencyCode>EUR</currencyCode>
      <prices id="4">
        <price t="2025-01-10" v="10000000000"/>
      </prices>
      <isRetired>false</isRetired>
    </security>
    <security id="300">
      <uuid>sec-to-delete</uuid>
      <name>Deleted ETF</name>
      <currencyCode>EUR</currencyCode>
      <prices id="301"/>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists id="6"/>
  <accounts id="9">
    <account id="10">
      <uuid>acc-1</uuid>
      <name>Cash</name>
      <currencyCode>EUR</currencyCode>
      <isRetired>false</isRetired>
      <transactions id="11"/>
    </account>
  </accounts>
  <portfolios id="14">
    <portfolio id="15">
      <uuid>port-1</uuid>
      <name>Depot</name>
      <isRetired>false</isRetired>
      <referenceAccount reference="10"/>
      <transactions id="16"/>
    </portfolio>
  </portfolios>
  <plans id="18"/>
  <taxonomies id="21">
    <taxonomy id="22">
      <id>tax-1</id>
      <name>Regions</name>
      <dimensions id="23"/>
      <root id="24">
        <id>cls-root</id>
        <name>Root</name>
        <children id="25">
          <classification id="26">
            <id>cls-eu</id>
            <name>Europe</name>
            <parent reference="24"/>
            <children id="27"/>
            <assignments id="28">
              <assignment id="29">
                <investmentVehicle class="security" reference="3"/>
                <weight>10000</weight>
                <rank>0</rank>
              </assignment>
            </assignments>
            <weight>10000</weight>
            <rank>0</rank>
          </classification>
        </children>
        <assignments id="290"/>
        <weight>10000</weight>
        <rank>0</rank>
      </root>
    </taxonomy>
  </taxonomies>
  <properties id="39"/>
</client>''';

      final client = PortfolioXmlCodec.decodeXml(nonStandardXml);
      // Also inject a preserved ref to a deleted security to verify it is still omitted cleanly.
      client.preservedSections['dashboards'] = client.preservedSections['dashboards']!.replaceFirst(
        '</widget>',
        '  <deletedSec _pp_xstream_ref="security:sec-deleted-missing"/>\n      </widget>',
      );
      client.securities.removeWhere((s) => s.uuid == 'sec-to-delete');

      final encoded = PortfolioXmlCodec.encodeXml(client);
      _assertStrictlyBackwardXStreamRefs(encoded);

      final doc = XmlDocument.parse(encoded);
      final widgetEl = doc.rootElement
          .getElement('dashboards')!
          .getElement('dashboard')!
          .getElement('widget')!;
      expect(widgetEl.getElement('security'), isNotNull);
      expect(widgetEl.getElement('account'), isNotNull);
      expect(widgetEl.getElement('portfolio'), isNotNull);
      expect(widgetEl.getElement('taxonomy'), isNotNull);
      expect(widgetEl.getElement('classification'), isNotNull);
      expect(widgetEl.getElement('deletedSec'), isNull);

      final decoded = PortfolioXmlCodec.decodeXml(encoded);
      expect(decoded.securities.single.uuid, 'sec-1');
      expect(decoded.accounts.single.uuid, 'acc-1');
      expect(decoded.portfolios.single.uuid, 'port-1');
      expect(decoded.taxonomies.single.root.children.single.id, 'cls-eu');
      expect(decoded.taxonomies.single.root.children.single.assignments.single.vehicleUuid, 'sec-1');

      // Second round-trip remains strictly byte-for-byte idempotent.
      expect(PortfolioXmlCodec.encodeXml(decoded), equals(encoded));
    });
  });

  group('Protobuf: Multi-currency transfer editing & proto3 zero defaults', () {
    test('Editing destination amount/currency of multi-currency transfer persists cleanly without duplicate GROSS_VALUE units', () {
      final accEur = Account(uuid: 'acc-eur', name: 'EUR Cash', currencyCode: 'EUR');
      final accUsd = Account(uuid: 'acc-usd', name: 'USD Cash', currencyCode: 'USD');
      final outTx = AccountTransaction(
        uuid: 'tx-out',
        date: DateTime(2025, 5, 1, 10, 0),
        currencyCode: 'EUR',
        amountRaw: 10000, // 100.00 EUR
        type: AccountTransactionType.transferOut,
      );
      final inTx = AccountTransaction(
        uuid: 'tx-in',
        date: DateTime(2025, 5, 1, 10, 0),
        currencyCode: 'USD',
        amountRaw: 11000, // 110.00 USD
        type: AccountTransactionType.transferIn,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: accEur.uuid,
        accountFromTxUuid: outTx.uuid,
        accountToUuid: accUsd.uuid,
        accountToTxUuid: inTx.uuid,
      );
      outTx.crossEntry = cross;
      inTx.crossEntry = cross;
      accEur.transactions.add(outTx);
      accUsd.transactions.add(inTx);

      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [accEur, accUsd]);

      // Round-trip 1: initial save (100 EUR -> 110 USD)
      final rt1 = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(client));
      final rt1Out = rt1.findAccountByUuid('acc-eur')!.transactions.single;
      final rt1In = rt1.findAccountByUuid('acc-usd')!.transactions.single;
      expect(rt1In.amountRaw, 11000);
      expect(rt1Out.units.where((u) => u.type == TransactionUnitType.grossValue), hasLength(1));

      // Edit destination amount from 110.00 USD to 125.50 USD (leaving stale GROSS_VALUE in rt1Out.units)
      rt1In.amountRaw = 12550;
      final rt2 = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(rt1));
      final rt2Out = rt2.findAccountByUuid('acc-eur')!.transactions.single;
      final rt2In = rt2.findAccountByUuid('acc-usd')!.transactions.single;
      expect(rt2In.amountRaw, 12550);
      final grossUnits2 = rt2Out.units.where((u) => u.type == TransactionUnitType.grossValue).toList();
      expect(grossUnits2, hasLength(1));
      expect(grossUnits2.single.forexAmountRaw, 12550);

      // Edit again to 130.00 USD and source to 105.00 EUR
      rt2Out.amountRaw = 10500;
      rt2In.amountRaw = 13000;
      final rt3 = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(rt2));
      final rt3Out = rt3.findAccountByUuid('acc-eur')!.transactions.single;
      final rt3In = rt3.findAccountByUuid('acc-usd')!.transactions.single;
      expect(rt3Out.amountRaw, 10500);
      expect(rt3In.amountRaw, 13000);
      final grossUnits3 = rt3Out.units.where((u) => u.type == TransactionUnitType.grossValue).toList();
      expect(grossUnits3, hasLength(1));
      expect(grossUnits3.single.amountRaw, 10500);
      expect(grossUnits3.single.forexAmountRaw, 13000);
    });

    test('Proto3 omitted zero fields decode to 0 (assignment weight=0, latest high/low/volume=0, plan epochDay=0)', () {
      final secZero = Security(
        uuid: 'sec-zero',
        name: 'Zero Vol',
        currencyCode: 'EUR',
        latest: LatestSecurityPrice(
          date: DateTime(2025, 6, 1),
          valueRaw: 1000000000,
          highRaw: 0,
          lowRaw: 0,
          volume: 0,
        ),
      );
      final secNeg = Security(
        uuid: 'sec-neg',
        name: 'Unavailable Vol',
        currencyCode: 'EUR',
        latest: LatestSecurityPrice(
          date: DateTime(2025, 6, 1),
          valueRaw: 1000000000,
          highRaw: -1,
          lowRaw: -1,
          volume: -1,
        ),
      );
      final planEpoch0 = InvestmentPlan(
        name: 'Epoch Zero Plan',
        securityUuid: secZero.uuid,
        startDate: DateTime(1970, 1, 1),
        intervalMonths: 1,
        amountRaw: 5000,
      );
      final tax = Taxonomy(
        id: 'tax-zero',
        name: 'Zero Weight Tax',
        root: Classification(
          id: 'root-1',
          name: 'Root',
          weight: 10000,
          assignments: [
            ClassificationAssignment(
              vehicleType: InvestmentVehicleType.security,
              vehicleUuid: secZero.uuid,
              weight: 0,
              rank: 0,
            ),
          ],
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secZero, secNeg],
        plans: [planEpoch0],
        taxonomies: [tax],
      );

      final decoded = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(client));

      final dSecZero = decoded.findSecurityByUuid('sec-zero')!;
      expect(dSecZero.latest!.highRaw, 0);
      expect(dSecZero.latest!.lowRaw, 0);
      expect(dSecZero.latest!.volume, 0);

      final dSecNeg = decoded.findSecurityByUuid('sec-neg')!;
      expect(dSecNeg.latest!.highRaw, -1);
      expect(dSecNeg.latest!.lowRaw, -1);
      expect(dSecNeg.latest!.volume, -1);

      expect(decoded.plans.single.startDate, DateTime(1970, 1, 1));
      expect(decoded.taxonomies.single.root.assignments.single.weight, 0);
    });
  });

  group('PortfolioStorageRepository: Concurrency & Race Conditions', () {
    test('deleteEntry serializes with in-flight saveClient and never resurrects deleted portfolio', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_delete_race_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
      );
      final initialBytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);

      final safWriteStarted = Completer<void>();
      final allowSafWriteToFinish = Completer<void>();

      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => initialBytes,
        safWriterOverride: (_, _) async {
          if (!safWriteStarted.isCompleted) safWriteStarted.complete();
          await allowSafWriteToFinish.future;
          return true;
        },
      );

      final (entry, _) = await repo.importBytes(
        displayName: 'Doomed Portfolio',
        bytes: initialBytes,
        safUri: 'content://org.syncthing/doomed.portfolio',
      );

      // Start saveClient and wait until it is mid-flight inside _enqueueWrite
      final saveFuture = repo.saveClient(entry, client);
      await safWriteStarted.future;

      // Delete while saveClient is mid-flight
      final deleteFuture = repo.deleteEntry(entry);

      allowSafWriteToFinish.complete();
      await saveFuture.catchError((_) => entry);
      await deleteFuture;

      expect(await repo.listEntries(), isEmpty);
      expect(await File(entry.localPath).exists(), isFalse);
      expect(await repo.listBackupsFor(entry.id), isEmpty);

      // A late saveClient queued after deleteEntry must fail and NOT resurrect the file/entry
      await expectLater(
        repo.saveClient(entry, client),
        throwsA(isA<StateError>()),
      );
      expect(await repo.listEntries(), isEmpty);
      expect(await File(entry.localPath).exists(), isFalse);
    });

    test('loadFromEntry re-verifies hasUnsyncedChanges under lock and does not clobber concurrent local edits', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_load_toctou_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final baseClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
      );
      final oldSafBytes = PortfolioXmlCodec.encodeBytes(baseClient, format: PortfolioFileFormat.zip);

      final safReadStarted = Completer<void>();
      final allowSafReadToReturn = Completer<void>();
      bool failSafWrite = false;

      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async {
          if (!safReadStarted.isCompleted) safReadStarted.complete();
          await allowSafReadToReturn.future;
          return oldSafBytes;
        },
        safWriterOverride: (_, _) async {
          if (failSafWrite) throw const FileSystemException('Offline');
          return true;
        },
      );

      final (entry, _) = await repo.importBytes(
        displayName: 'TOCTOU Portfolio',
        bytes: oldSafBytes,
        safUri: 'content://org.syncthing/toctou.portfolio',
      );

      // 1. Start loadFromEntry while hasUnsyncedChanges is still false
      final loadFuture = repo.loadFromEntry(entry);
      await safReadStarted.future;

      // 2. Concurrently, user makes an offline local edit -> saved to localPath with hasUnsyncedChanges = true
      final editedClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [
          Account(
            uuid: 'acc-1',
            name: 'Cash',
            currencyCode: 'EUR',
            transactions: [
              AccountTransaction(
                date: DateTime(2026, 7, 1),
                currencyCode: 'EUR',
                amountRaw: 99900,
                type: AccountTransactionType.deposit,
                note: 'Concurrent Offline Edit',
              ),
            ],
          ),
        ],
      );
      failSafWrite = true;
      await expectLater(
        repo.saveClient(entry, editedClient, forceOverwriteSaf: true),
        throwsA(isA<FileSystemException>()),
      );
      final localBytesAfterEdit = await File(entry.localPath).readAsBytes();

      // 3. Now let loadFromEntry resume with the stale oldSafBytes
      allowSafReadToReturn.complete();
      await expectLater(loadFuture, throwsA(isA<SafConflictException>()));

      // 4. Local file MUST still contain the concurrent offline edit (not clobbered by oldSafBytes!)
      final localBytesAfterLoad = await File(entry.localPath).readAsBytes();
      expect(localBytesAfterLoad, equals(localBytesAfterEdit));
      final decodedLocal = PortfolioXmlCodec.decodeBytes(localBytesAfterLoad);
      expect(
        decodedLocal.client.findAccountByUuid('acc-1')!.transactions.single.note,
        'Concurrent Offline Edit',
      );
    });
  });
}
