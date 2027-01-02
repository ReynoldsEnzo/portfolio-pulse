import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_gate.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_service.dart';
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/dashboard/dashboard_screen.dart';
import 'package:portfolio_pulse/features/securities/security_detail_screen.dart';
import 'package:portfolio_pulse/features/settings/settings_and_sync_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NullReadSecureStorage extends FlutterSecureStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      null;

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {}

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {}
}

class _UnsupportedBiometricService extends BiometricLockService {
  @override
  bool get isPlatformSupported => false;

  @override
  Future<bool> isBiometricAvailable() async => false;

  @override
  Future<bool> hasEnrolledBiometrics() async => false;
}

class _FakeAlertPlatformBridge implements PlatformBridge {
  final List<({String alertsJson, String dcaJson})> scheduledAlerts = [];
  VoidCallback? shakeCallback;

  @override
  bool get supportsScreenshotProtection => false;
  @override
  bool get supportsShakeToDiscreet => true;
  @override
  bool get supportsLocalNotifications => true;
  @override
  bool get supportsBackgroundAlerts => true;
  @override
  bool get supportsHomeWidget => false;
  @override
  bool get supportsSaf => false;
  @override
  bool get supportsApkInstall => false;
  @override
  bool get supportsBackupExclusion => false;
  @override
  bool get shouldDispatchHomeWidgetUpdate => false;
  @override
  bool get shouldDispatchHomeWidgetClear => false;

  @override
  void registerShakeListener(VoidCallback? callback) {
    shakeCallback = callback;
  }

  @override
  Future<bool> setShakeDetectorEnabled(bool enabled) async => true;

  @override
  Future<bool> setFlagSecure(bool enabled) async => true;

  @override
  Future<bool> updateHomeWidget({
    required String name,
    required String wealth,
    required String perf,
    required String updated,
    String daily = '',
    List<double> sparkline = const [],
    bool discreet = false,
    bool? isPerfNegative,
    bool? isDailyNegative,
  }) async =>
      false;

  @override
  Future<bool> clearHomeWidget() async => true;
  @override
  Future<bool> hasNotificationPermission() async => true;
  @override
  Future<bool> requestNotificationPermission() async => true;
  @override
  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String lang = '',
  }) async =>
      true;

  @override
  Future<bool> scheduleBackgroundAlerts({
    required String alertsJson,
    required String dcaJson,
    String lang = '',
    bool requestPermission = false,
  }) async {
    scheduledAlerts.add((alertsJson: alertsJson, dcaJson: dcaJson));
    return true;
  }

  @override
  Future<bool> isIosGoogleSignInConfigured() async => false;
  @override
  Future<String> getDeviceAbi() async => 'arm64-v8a';
  @override
  Future<bool> verifyApkMatchesInstalledSignature(
    String filePath, {
    String? expectedCertSha256,
  }) async =>
      true;
  @override
  Future<void> installApk(String filePath, {String? expectedCertSha256}) async {}
  @override
  Future<String?> getAppVersion() async => '1.10.7';
  @override
  Future<String?> extractPdfText(Uint8List pdfBytes) async => null;
  @override
  Future<({String uri, String name, Uint8List bytes})?> openSafDocument() async => null;
  @override
  Future<Uint8List?> readSafUri(String uri) async => null;
  @override
  Future<bool> writeSafUri(String uri, Uint8List bytes) async => false;
  @override
  Future<bool> excludeFromBackup(String path) async => false;
}

class _InMemoryPrefs implements AppPreferencesStore {
  final Map<String, Object> _store = {};

  @override
  Future<bool> containsKey(String key) async => _store.containsKey(key);
  @override
  Future<bool?> getBool(String key) async => _store[key] as bool?;
  @override
  Future<int?> getInt(String key) async => _store[key] as int?;
  @override
  Future<String?> getString(String key) async => _store[key] as String?;
  @override
  Future<bool> remove(String key) async => _store.remove(key) != null;
  @override
  Future<bool> setBool(String key, bool value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setInt(String key, int value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setString(String key, String value) async {
    _store[key] = value;
    return true;
  }
}

Uint8List _encodeVarint(int value) {
  final out = <int>[];
  var v = value;
  while (true) {
    if ((v & ~0x7F) == 0) {
      out.add(v & 0x7F);
      break;
    }
    out.add((v & 0x7F) | 0x80);
    v = v >>> 7;
  }
  return Uint8List.fromList(out);
}

Uint8List _wrapProto(List<int> body) {
  return Uint8List.fromList([...utf8.encode('PPPBV1'), ...body]);
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('fr_FR');
  });

  group('3.1 Exponential DAG expansion ("Billion Laughs" DoS) in XML decoder', () {
    test('30-level binary XStream DAG in non-domain section decodes in linear time without OOM', () {
      // Build a 30-level binary DAG inside <properties> (a known non-domain section),
      // referenced once from <settings> (a preserved section). Previously expanded to 2^30 nodes.
      final buf = StringBuffer()
        ..writeln('<client id="1">')
        ..writeln('  <version>66</version>')
        ..writeln('  <baseCurrency>EUR</baseCurrency>')
        ..writeln('  <properties>');
      for (int i = 0; i < 30; i++) {
        buf.writeln('    <entry id="${100 + i}">');
        buf.writeln('      <a reference="${100 + i + 1}"/>');
        buf.writeln('      <b reference="${100 + i + 1}"/>');
        buf.writeln('    </entry>');
      }
      buf
        ..writeln('    <entry id="130"><string>leaf</string><string>v</string></entry>')
        ..writeln('  </properties>')
        ..writeln('  <settings><boom reference="100"/></settings>')
        ..writeln('</client>');

      final sw = Stopwatch()..start();
      final client = PortfolioXmlCodec.decodeXml(buf.toString());
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(client.preservedSections['settings'], isNotNull);
      expect(client.preservedSections['settings']!.length, lessThan(20000));

      // Re-encoding must also succeed linearly
      final encoded = PortfolioXmlCodec.encodeXml(client);
      expect(encoded, contains('<settings>'));
    });

    test('direct-child + single-ref 30-level binary DAG is also deduplicated linearly', () {
      final buf = StringBuffer()
        ..writeln('<client id="1">')
        ..writeln('  <version>66</version>')
        ..writeln('  <baseCurrency>EUR</baseCurrency>')
        ..writeln('  <properties>');
      buf.write('<entry id="100">');
      for (int i = 1; i <= 30; i++) {
        buf.write('<n$i id="${100 + i}">');
      }
      buf.write('<leaf>x</leaf>');
      for (int i = 30; i >= 1; i--) {
        buf.write('<r reference="${100 + i}"/></n$i>');
      }
      buf
        ..writeln('</entry>')
        ..writeln('  </properties>')
        ..writeln('  <settings><rootRef reference="100"/></settings>')
        ..writeln('</client>');

      final sw = Stopwatch()..start();
      final client = PortfolioXmlCodec.decodeXml(buf.toString());
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(client.preservedSections['settings']!.length, lessThan(20000));
    });
  });

  group('3.2 Signed int64 overflow & malformed varints in Protobuf decoder', () {
    test('readBytes with len = 0x7FFFFFFFFFFFFFFF throws FormatException (not RangeError)', () {
      // Field 2 (securities, wire type 2 = length-delimited) with length 0x7FFFFFFFFFFFFFFF
      final payload = _wrapProto([
        (2 << 3) | 2,
        ..._encodeVarint(0x7FFFFFFFFFFFFFFF),
        0x00,
      ]);
      expect(
        () => PortfolioProtobufCodec.decode(payload),
        throwsA(isA<FormatException>()),
      );
    });

    test('skipField(2) on unknown field with len = 0x7FFFFFFFFFFFFFFF throws FormatException', () {
      // Unknown field 99 (wire type 2 = length-delimited) with length 0x7FFFFFFFFFFFFFFF
      final payload = _wrapProto([
        ..._encodeVarint((99 << 3) | 2),
        ..._encodeVarint(0x7FFFFFFFFFFFFFFF),
        0x00,
      ]);
      expect(
        () => PortfolioProtobufCodec.decode(payload),
        throwsA(isA<FormatException>()),
      );
    });

    test('out-of-range epochDay and Timestamp seconds/nanos throw FormatException (not ArgumentError)', () {
      // Security (field 2) containing HistoricalPrice (field 13) with huge epochDay (field 1)
      final badPrice = [
        (1 << 3) | 0,
        ..._encodeVarint(0x0010000000000000), // overflows epochDay * 86400000
      ];
      final badSec = [
        (13 << 3) | 2,
        ..._encodeVarint(badPrice.length),
        ...badPrice,
      ];
      final badEpochDayPayload = _wrapProto([
        (2 << 3) | 2,
        ..._encodeVarint(badSec.length),
        ...badSec,
      ]);
      expect(
        () => PortfolioProtobufCodec.decode(badEpochDayPayload),
        throwsA(isA<FormatException>()),
      );

      // Account (field 3) with huge updatedAt seconds (field 7 -> field 1)
      final badTs = [
        (1 << 3) | 0,
        ..._encodeVarint(0x0010000000000000),
      ];
      final badAcc = [
        (7 << 3) | 2,
        ..._encodeVarint(badTs.length),
        ...badTs,
      ];
      final badTsPayload = _wrapProto([
        (3 << 3) | 2,
        ..._encodeVarint(badAcc.length),
        ...badAcc,
      ]);
      expect(
        () => PortfolioProtobufCodec.decode(badTsPayload),
        throwsA(isA<FormatException>()),
      );

      // Account with invalid Timestamp nanos >= 1_000_000_000
      final badNanosTs = [
        (1 << 3) | 0,
        ..._encodeVarint(1700000000),
        (2 << 3) | 0,
        ..._encodeVarint(1000000000),
      ];
      final badNanosAcc = [
        (7 << 3) | 2,
        ..._encodeVarint(badNanosTs.length),
        ...badNanosTs,
      ];
      final badNanosPayload = _wrapProto([
        (3 << 3) | 2,
        ..._encodeVarint(badNanosAcc.length),
        ...badNanosAcc,
      ]);
      expect(
        () => PortfolioProtobufCodec.decode(badNanosPayload),
        throwsA(isA<FormatException>()),
      );
    });

    test('decodeSignedBigInt(Uint8List(0)) throws FormatException (not RangeError)', () {
      expect(
        () => PortfolioProtobufCodec.decodeSignedBigInt(Uint8List(0)),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('3.3 Cycle guards & recursion depth caps in XML codec & PortfolioClient', () {
    test('taxonomy without <id> containing cyclic classification does not stack-overflow', () {
      const cyclicXml = '''
<client id="1">
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <taxonomies>
    <taxonomy>
      <name>Cyclic Tax</name>
      <root id="10">
        <id>cls-root</id>
        <name>Root</name>
        <children>
          <classification id="11">
            <id>cls-child</id>
            <name>Child</name>
            <children>
              <classification reference="10"/>
            </children>
          </classification>
        </children>
      </root>
    </taxonomy>
  </taxonomies>
</client>
''';
      final client = PortfolioXmlCodec.decodeXml(cyclicXml);
      expect(client.taxonomies, hasLength(1));
      expect(client.taxonomies.single.root.children, hasLength(1));
      expect(client.taxonomies.single.root.children.single.children, isEmpty);
    });

    test('in-memory cyclic Classification does not stack-overflow XML encoder or cross-format check', () {
      final root = Classification(id: 'c1', name: 'Root');
      final child = Classification(id: 'c2', name: 'Child');
      root.children.add(child);
      child.children.add(root); // cycle!

      final client = PortfolioClient(
        taxonomies: [Taxonomy(id: 't1', name: 'Cyclic', root: root)],
      );

      expect(
        client.hasCrossFormatLossyFields(
          fromFormat: PortfolioFileFormat.zip,
          targetFormat: PortfolioFileFormat.protobuf,
        ),
        isFalse,
      );
      expect(
        client.hasCrossFormatLossyFields(
          fromFormat: PortfolioFileFormat.protobuf,
          targetFormat: PortfolioFileFormat.zip,
        ),
        isFalse,
      );
      final xml = PortfolioXmlCodec.encodeXml(client);
      expect(xml, contains('Cyclic'));
    });

    test('deeply nested preserved XML (>128 levels) throws FormatException instead of StackOverflow', () {
      final buf = StringBuffer()
        ..write('<client><version>66</version><baseCurrency>EUR</baseCurrency><settings>');
      for (int i = 0; i < 160; i++) {
        buf.write('<n>');
      }
      buf.write('deep');
      for (int i = 0; i < 160; i++) {
        buf.write('</n>');
      }
      buf.write('</settings></client>');

      expect(
        () => PortfolioXmlCodec.decodeXml(buf.toString()),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('3.4 Missing _resolveXStreamRef, strict XML parsing, payload limits & zipEntryName', () {
    test('resolves XStream references on all 6 previously skipped elements', () {
      const xml = '''
<client id="1">
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <securities>
    <security id="10">
      <uuid>sec-1</uuid>
      <name>World ETF</name>
      <currencyCode>EUR</currencyCode>
      <prices/>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists>
    <watchlist>
      <name>WL1</name>
      <securities id="20">
        <security reference="10"/>
      </securities>
    </watchlist>
    <watchlist>
      <name>WL2</name>
      <securities reference="20"/>
    </watchlist>
  </watchlists>
  <accounts>
    <account id="30">
      <uuid>acc-1</uuid>
      <name>Cash</name>
      <currencyCode>EUR</currencyCode>
      <transactions>
        <account-transaction id="31">
          <uuid>atx-1</uuid>
          <date>2025-01-10T00:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>10000</amount>
          <shares>0</shares>
          <units>
            <unit type="TAX">
              <amount id="40" currency="USD" amount="250"/>
              <forex id="41" currency="EUR" amount="230"/>
            </unit>
            <unit type="FEE">
              <amount reference="40"/>
              <forex reference="41"/>
            </unit>
          </units>
          <type>DIVIDENDS</type>
        </account-transaction>
      </transactions>
    </account>
  </accounts>
  <portfolios/>
  <plans>
    <plan>
      <name>Plan 1</name>
      <date>2025-01-01</date>
      <interval>1</interval>
      <amount>10000</amount>
      <transactions id="50">
        <account-transaction reference="31"/>
      </transactions>
    </plan>
    <plan>
      <name>Plan 2</name>
      <date>2025-01-01</date>
      <interval>1</interval>
      <amount>10000</amount>
      <transactions reference="50"/>
    </plan>
  </plans>
  <taxonomies>
    <taxonomy>
      <id>tax-1</id>
      <name>T1</name>
      <dimensions id="60">
        <string id="61">Region</string>
        <string reference="61"/>
      </dimensions>
      <root>
        <id>r1</id>
        <name>Root1</name>
        <children id="70">
          <classification>
            <id>c1</id>
            <name>Europe</name>
            <children/>
            <assignments/>
          </classification>
        </children>
        <assignments/>
      </root>
    </taxonomy>
    <taxonomy>
      <id>tax-2</id>
      <name>T2</name>
      <dimensions reference="60"/>
      <root>
        <id>r2</id>
        <name>Root2</name>
        <children reference="70"/>
        <assignments/>
      </root>
    </taxonomy>
  </taxonomies>
  <properties>
    <entry id="80">
      <string id="81">k1</string>
      <string id="82">v1</string>
    </entry>
    <entry>
      <string>k2</string>
      <string reference="82"/>
    </entry>
  </properties>
</client>
''';
      final client = PortfolioXmlCodec.decodeXml(xml);
      expect(client.watchlists[1].securityUuids, ['sec-1']);
      expect(client.plans[1].transactionUuids, ['atx-1']);
      expect(client.taxonomies[0].dimensions, ['Region', 'Region']);
      expect(client.taxonomies[1].dimensions, ['Region', 'Region']);
      expect(client.taxonomies[1].root.children.single.name, 'Europe');
      expect(client.properties['k2'], 'v1');
      final feeUnit = client.accounts.single.transactions.single.units[1];
      expect(feeUnit.currencyCode, 'USD');
      expect(feeUnit.amountRaw, 250);
      expect(feeUnit.forexCurrencyCode, 'EUR');
      expect(feeUnit.forexAmountRaw, 230);
    });

    test('rejects unrecognized XML transaction/unit types and unparseable amounts with FormatException', () {
      const badAccType = '''
<client><version>66</version><baseCurrency>EUR</baseCurrency>
  <accounts><account><uuid>a1</uuid><name>A</name><currencyCode>EUR</currencyCode>
    <transactions><account-transaction><uuid>t1</uuid><date>2025-01-01T00:00</date>
      <currencyCode>EUR</currencyCode><amount>100</amount><type>FUTURE_DESKTOP_TYPE</type>
    </account-transaction></transactions>
  </account></accounts>
</client>''';
      expect(() => PortfolioXmlCodec.decodeXml(badAccType), throwsA(isA<FormatException>()));

      const badPortType = '''
<client><version>66</version><baseCurrency>EUR</baseCurrency>
  <securities><security id="s1"><uuid>sec-1</uuid><name>S</name><currencyCode>EUR</currencyCode></security></securities>
  <portfolios><portfolio><uuid>p1</uuid><name>P</name>
    <transactions><portfolio-transaction><uuid>t1</uuid><date>2025-01-01T00:00</date>
      <currencyCode>EUR</currencyCode><amount>100</amount><shares>100000000</shares>
      <security reference="s1"/><type>FUTURE_PORT_TYPE</type>
    </portfolio-transaction></transactions>
  </portfolio></portfolios>
</client>''';
      expect(() => PortfolioXmlCodec.decodeXml(badPortType), throwsA(isA<FormatException>()));

      const badUnitType = '''
<client><version>66</version><baseCurrency>EUR</baseCurrency>
  <accounts><account><uuid>a1</uuid><name>A</name><currencyCode>EUR</currencyCode>
    <transactions><account-transaction><uuid>t1</uuid><date>2025-01-01T00:00</date>
      <currencyCode>EUR</currencyCode><amount>100</amount><type>DEPOSIT</type>
      <units><unit type="UNKNOWN_UNIT"><amount currency="EUR" amount="10"/></unit></units>
    </account-transaction></transactions>
  </account></accounts>
</client>''';
      expect(() => PortfolioXmlCodec.decodeXml(badUnitType), throwsA(isA<FormatException>()));

      const badAmount = '''
<client><version>66</version><baseCurrency>EUR</baseCurrency>
  <accounts><account><uuid>a1</uuid><name>A</name><currencyCode>EUR</currencyCode>
    <transactions><account-transaction><uuid>t1</uuid><date>2025-01-01T00:00</date>
      <currencyCode>EUR</currencyCode><amount>NOT_A_NUM</amount><type>DEPOSIT</type>
    </account-transaction></transactions>
  </account></accounts>
</client>''';
      expect(() => PortfolioXmlCodec.decodeXml(badAmount), throwsA(isA<FormatException>()));
    });

    test('enforces maxDecompressedBytes on raw PPPBV1 and encrypted payloads before decryption', () {
      final oversizedProto = Uint8List(PortfolioXmlCodec.maxDecompressedBytes + 1);
      oversizedProto.setRange(0, 6, utf8.encode('PPPBV1'));
      expect(
        () => PortfolioXmlCodec.decodeBytes(oversizedProto),
        throwsA(isA<FormatException>()),
      );

      final oversizedEnc = Uint8List(PortfolioXmlCodec.maxDecompressedBytes + 1);
      oversizedEnc.setRange(0, 9, utf8.encode('PORTFOLIO'));
      oversizedEnc[9] = 1;
      expect(
        () => PortfolioXmlCodec.decodeBytes(oversizedEnc, password: 'secret'),
        throwsA(isA<FormatException>()),
      );
    });

    test('PortfolioStorageRepository preserves DecodedPortfolio.zipEntryName across save', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_zip_entry_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final storage = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        backupExclusionOverride: (_) async => true,
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
      );
      final initialZip = PortfolioXmlCodec.encodeBytes(
        client,
        format: PortfolioFileFormat.zip,
        zipEntryName: 'portfolio.xml',
      );

      final (entry, loadedClient) = await storage.importBytes(
        displayName: 'CustomEntry',
        bytes: initialZip,
      );
      expect(entry.zipEntryName, 'portfolio.xml');

      loadedClient.accounts.first.name = 'Cash Updated';
      final savedEntry = await storage.saveClient(entry, loadedClient);
      expect(savedEntry.zipEntryName, 'portfolio.xml');

      final onDiskBytes = await File(savedEntry.localPath).readAsBytes();
      final decodedOnDisk = PortfolioXmlCodec.decodeBytes(onDiskBytes);
      expect(decodedOnDisk.zipEntryName, 'portfolio.xml');
      expect(decodedOnDisk.client.accounts.first.name, 'Cash Updated');
    });
  });

  group('3.5 Protobuf zero forexAmountRaw, paired BUY/SELL metadata, source & Timestamp.nanos', () {
    test('cross-currency transfer with 0 destination amount does not fabricate money', () {
      final accEur = Account(uuid: 'acc-eur', name: 'EUR', currencyCode: 'EUR');
      final accUsd = Account(uuid: 'acc-usd', name: 'USD', currencyCode: 'USD');
      final outTx = AccountTransaction(
        uuid: 'tx-out',
        date: DateTime(2025, 5, 1, 10, 30),
        currencyCode: 'EUR',
        amountRaw: 50000,
        type: AccountTransactionType.transferOut,
        source: 'bank-transfer.pdf',
        updatedAt: DateTime.utc(2025, 5, 1, 10, 30, 12, 345, 678),
      );
      final inTx = AccountTransaction(
        uuid: 'tx-in',
        date: DateTime(2025, 5, 1, 10, 30),
        currencyCode: 'USD',
        amountRaw: 0, // Zero destination amount!
        type: AccountTransactionType.transferIn,
        source: 'bank-transfer.pdf',
        updatedAt: DateTime.utc(2025, 5, 1, 10, 30, 13, 111, 222),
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

      final client = PortfolioClient(accounts: [accEur, accUsd]);
      final encoded = PortfolioProtobufCodec.encode(client);
      final decoded = PortfolioProtobufCodec.decode(encoded);

      final decodedOut = decoded.findAccountByUuid('acc-eur')!.transactions.single;
      final decodedIn = decoded.findAccountByUuid('acc-usd')!.transactions.single;
      expect(decodedOut.amountRaw, 50000);
      expect(decodedIn.amountRaw, 0); // Must stay 0, NOT 50000!
      expect(decodedIn.source, 'bank-transfer.pdf');
      expect(decodedOut.updatedAt, DateTime.utc(2025, 5, 1, 10, 30, 12, 345, 678));
      expect(decodedIn.updatedAt, DateTime.utc(2025, 5, 1, 10, 30, 13, 111, 222));
    });

    test('paired BUY/SELL preserves AccountTransaction metadata and sets account sharesRaw to 0', () {
      final sec = Security(uuid: 'sec-1', name: 'MSCI World', currencyCode: 'EUR');
      final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'Depot', referenceAccountUuid: acc.uuid);

      final pTx = PortfolioTransaction(
        uuid: 'ptx-1',
        date: DateTime(2025, 4, 15, 9, 0),
        currencyCode: 'EUR',
        amountRaw: 100500,
        sharesRaw: 1000000000, // 10 shares
        type: PortfolioTransactionType.buy,
        securityUuid: sec.uuid,
        updatedAt: DateTime.utc(2025, 4, 15, 9, 1, 2, 123, 456),
      );
      final unknownField = Uint8List.fromList([
        ..._encodeVarint((99 << 3) | 0),
        ..._encodeVarint(42),
      ]);
      final aTx = AccountTransaction(
        uuid: 'atx-1',
        date: DateTime(2025, 4, 15, 9, 0),
        currencyCode: 'EUR',
        amountRaw: 100500,
        sharesRaw: 0,
        type: AccountTransactionType.buy,
        securityUuid: sec.uuid,
        note: 'Account-leg note',
        source: 'acc-broker.pdf',
        units: [
          TransactionUnit(type: TransactionUnitType.fee, currencyCode: 'EUR', amountRaw: 500),
        ],
        updatedAt: DateTime.utc(2025, 4, 15, 9, 1, 3, 654, 321),
        preservedProtobufFields: [unknownField],
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port.uuid,
        portfolioTransactionUuid: pTx.uuid,
        accountUuid: acc.uuid,
        accountTransactionUuid: aTx.uuid,
      );
      pTx.crossEntry = cross;
      aTx.crossEntry = cross;
      port.transactions.add(pTx);
      acc.transactions.add(aTx);

      final client = PortfolioClient(securities: [sec], accounts: [acc], portfolios: [port]);
      final decoded = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(client));

      final dPtx = decoded.portfolios.single.transactions.single;
      final dAtx = decoded.accounts.single.transactions.single;

      expect(dAtx.uuid, 'atx-1');
      expect(dAtx.sharesRaw, 0); // Must be 0 on account leg, matching kommer.xml
      expect(dPtx.sharesRaw, 1000000000);
      expect(dAtx.note, 'Account-leg note');
      expect(dAtx.source, 'acc-broker.pdf');
      expect(dPtx.units.single.amountRaw, 500);
      expect(dPtx.updatedAt, DateTime.utc(2025, 4, 15, 9, 1, 2, 123, 456));
      expect(dAtx.updatedAt, DateTime.utc(2025, 4, 15, 9, 1, 3, 654, 321));
      expect(dPtx.preservedProtobufFields, hasLength(1));
      expect(dPtx.preservedProtobufFields.single, unknownField);
    });
  });

  group('3.6 Broker PDF Importer — pure-Dart extractor & statement parsing fixes', () {
    test('extractTextPureDart preserves Tj/TJ order, balanced parens, hex strings, octal & escapes', () {
      const streamBody = r'''
BT
/F1 10 Tf
1 0 0 1 50 750 Tm
(Amundi (Acc) \351 \\n) Tj
1 0 0 1 50 730 Tm
(Quantit\351 : ) Tj [(1) -10 (0)] TJ
1 0 0 1 50 710 Tm
<0043006F0075007200730020003A0020> Tj [(123,45) -250 (EUR)] TJ
ET
''';
      final compressed = zlib.encode(latin1.encode(streamBody));
      final pdfBytes = Uint8List.fromList([
        ...latin1.encode('%PDF-1.4\n1 0 obj\n<< /Filter /FlateDecode >>\nstream\n'),
        ...compressed,
        ...latin1.encode('\nendstream\nendobj\n%%EOF\n'),
      ]);

      final extracted = BrokerPdfImporter.extractTextPureDart(pdfBytes);
      expect(extracted, contains('Amundi (Acc) é \\n'));
      expect(extracted, contains('Quantité : 10'));
      expect(extracted, contains('Cours : 123,45 EUR'));
      // Verify label and kerned value stay on the SAME line in order
      final lines = extracted.split('\n');
      expect(lines.any((l) => l.contains('Quantité :') && l.contains('10')), isTrue);
      expect(lines.any((l) => l.contains('Cours :') && l.contains('123,45 EUR')), isTrue);
    });

    test('column-gluing fix: Qty\\t10\\t250.00 parses as 10 shares (not 10,250)', () {
      const statement = '''
Interactive Brokers
Buy
Apple Inc.
US0378331005
Date: 2025-06-10
Qty\t10\t250.00
Price: 250.00 USD
Net Amount: 2,500.00 USD
''';
      final parsed = BrokerPdfImporter.parseStatementText(statement);
      expect(parsed.shares, closeTo(10.0, 1e-6));
      expect(parsed.unitPrice, closeTo(250.0, 1e-6));
      expect(parsed.totalAmount, closeTo(2500.0, 1e-2));
    });

    test('negative fees, zero-then-nonzero fees, multi-tax, Wechselkurs, TTF % and Total titres', () {
      const statement = '''
BoursoBank - Avis d'opéré
ACHAT
TotalEnergies SE
FR0000120271
Date : 10/06/2025
Wechselkurs : 1,0850
Total titres : 10
Quantité : 10
Kurs : 62,50 €
Frais : 0,00 €
Commission : -4,95 €
TTF 0,3% : 1,88 €
Impôt sur le revenu : -12,80 €
Prélèvements sociaux : -17,20 €
Montant net : 629,95 €
''';
      final parsed = BrokerPdfImporter.parseStatementText(statement);
      expect(parsed.unitPrice, closeTo(62.50, 1e-6)); // Not 1.0850 (Wechselkurs)
      expect(parsed.fees, closeTo(4.95, 1e-6)); // Skips 0,00 € and parses -4,95 €
      expect(parsed.taxes, closeTo(1.88 + 12.80 + 17.20, 1e-6)); // TTF 1.88 (not 0.3) + Impôt + PS
      expect(parsed.totalAmount, closeTo(629.95, 1e-2)); // Not 10 (Total titres)
    });

    test('dividend headers containing SE / Inc. / AG / ETF are classified as dividend', () {
      const frDiv = '''
BoursoBank
Dividende TotalEnergies SE
ISIN : FR0000120271
Date : 15/06/2025
Montant net : 45,00 €
''';
      expect(BrokerPdfImporter.parseStatementText(frDiv).mode, ParsedBrokerMode.dividend);

      const usDiv = '''
Interactive Brokers
Dividend Payment - Apple Inc.
US0378331005
Date: 2025-06-15
Net Amount: 12.50 USD
''';
      expect(BrokerPdfImporter.parseStatementText(usDiv).mode, ParsedBrokerMode.dividend);
    });

    test('ISIN check-digit validation rejects PEA000123456/ORD202501011 & parses non-USD dollars', () {
      expect(BrokerPdfImporter.isValidIsin('US0378331005'), isTrue);
      expect(BrokerPdfImporter.isValidIsin('PEA000123456'), isFalse);
      expect(BrokerPdfImporter.isValidIsin('ORD202501011'), isFalse);

      const singleOrderWithFakeIsins = '''
BoursoBank
ACHAT
Compte : PEA000123456
Référence : ORD202501011
Apple Inc.
ISIN : US0378331005
Date : 15/06/2025
Quantité : 5
Cours : CA\$100.00
Montant net : CA\$500.00
''';
      final txs = BrokerPdfImporter.parseAllTransactions(singleOrderWithFakeIsins);
      expect(txs, hasLength(1));
      expect(txs.single.isin, 'US0378331005');
      expect(txs.single.currencyCode, 'CAD');

      for (final (sym, expected) in [
        (r'CA$', 'CAD'),
        (r'A$', 'AUD'),
        (r'HK$', 'HKD'),
        (r'S$', 'SGD'),
        (r'NZ$', 'NZD'),
      ]) {
        final p = BrokerPdfImporter.parseStatementText(
          'Buy\nDate: 2025-06-15\nShares: 2\nPrice: ${sym}50.00\nNet Amount: ${sym}100.00',
        );
        expect(p.currencyCode, expected, reason: 'Failed for $sym');
      }
    });
  });

  group('3.7 & 3.8 AES-256 decrypt auth fail-closed, locked state, Protobuf label & short password', () {
    test('PortfolioFilesService.convertActivePortfolioFormat throws StateError when locked', () async {
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        initialState: PortfolioState(
          isLoading: false,
          client: null,
          activeEntry: PortfolioFileEntry(
            id: 'enc-1',
            name: 'Locked',
            localPath: '/tmp/locked.portfolio',
            format: PortfolioFileFormat.encryptedProtobuf,
            lastModifiedLocal: DateTime(2025),
          ),
        ),
        autoInit: false,
      );
      final files = PortfolioFilesService(controller);

      await expectLater(
        () => files.convertActivePortfolioFormat(targetFormat: PortfolioFileFormat.protobuf),
        throwsA(isA<StateError>()),
      );
    });

    testWidgets('locked encryptedProtobuf disables buttons and uses Protobuf decrypt label',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final lockedEntry = PortfolioFileEntry(
        id: 'enc-proto-1',
        name: 'Locked Proto',
        localPath: '/tmp/locked.portfolio',
        format: PortfolioFileFormat.encryptedProtobuf,
        lastModifiedLocal: DateTime(2025),
      );
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        initialState: PortfolioState(
          isLoading: false,
          client: null,
          activeEntry: lockedEntry,
          entries: [lockedEntry],
        ),
        autoInit: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            portfolioProvider.overrideWith((_) => controller),
            biometricLockServiceProvider.overrideWithValue(_UnsupportedBiometricService()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const SettingsAndSyncScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Label must reflect Protobuf (NOT ZIP)
      final decryptFinder = find.text('Decrypt (standard Protobuf)');
      expect(decryptFinder, findsOneWidget);
      final decryptBtn = tester.widget<TextButton>(
        find.ancestor(of: decryptFinder, matching: find.byType(TextButton)),
      );
      // Must be disabled when pState.client == null
      expect(decryptBtn.onPressed, isNull);
    });

    testWidgets('non-biometric decrypt with null Keystore still prompts, accepts 1-3 char Desktop password & rejects wrong password',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final setup = await tester.runAsync(() async {
        final tempDir = await Directory.systemTemp.createTemp('pp_decrypt_auth_test_');
        final storage = PortfolioStorageRepository(
          baseDirOverride: tempDir,
          backupExclusionOverride: (_) async => true,
        );
        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(uuid: 'a1', name: 'Cash', currencyCode: 'EUR')],
        );
        // Encrypt with a 2-character Desktop password ("ab")!
        final encBytes = PortfolioXmlCodec.encodeBytes(
          client,
          format: PortfolioFileFormat.encryptedProtobuf,
          password: 'ab',
        );
        final (entry, loadedClient) = await storage.importBytes(
          displayName: 'ShortPwdProto',
          bytes: encBytes,
          password: 'ab',
        );
        return (tempDir: tempDir, storage: storage, entry: entry, client: loadedClient);
      });
      final tempDir = setup!.tempDir;
      addTearDown(() => tempDir.delete(recursive: true));
      final storage = setup.storage;
      final entry = setup.entry;
      final loadedClient = setup.client;

      final vault = SecureVaultService(storage: _NullReadSecureStorage());
      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        initialState: PortfolioState(
          isLoading: false,
          client: loadedClient,
          activeEntry: entry,
          entries: [entry],
        ),
        autoInit: false,
      );
      // Simulate in-memory password ALSO cleared (worst case: both vault & memory are null!)
      controller.setActivePassword(null);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            useIsolateAnalyticsProvider.overrideWithValue(false),
            storageRepositoryProvider.overrideWithValue(storage),
            secureVaultProvider.overrideWithValue(vault),
            portfolioProvider.overrideWith((_) => controller),
            biometricLockServiceProvider.overrideWithValue(_UnsupportedBiometricService()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const SettingsAndSyncScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Tap Decrypt -> must prompt for password even though Keystore returned null!
      await tester.tap(find.text('Decrypt (standard Protobuf)'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm current AES-256 password'), findsOneWidget);

      // 2. Enter WRONG short password "xy" -> accepted by dialog (3.8), rejected by disk crypto (3.7)!
      await tester.enterText(find.byType(TextField).first, 'xy');
      await tester.tap(find.text('Confirm'));
      for (int attempt = 0; attempt < 100; attempt++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('Incorrect password: encryption kept.').evaluate().isNotEmpty) break;
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      }
      expect(find.text('Incorrect password: encryption kept.'), findsOneWidget);
      expect(controller.currentState.activeEntry?.format, PortfolioFileFormat.encryptedProtobuf);
      // Clear first SnackBar before verifying second SnackBar
      ScaffoldMessenger.of(tester.element(find.byType(SettingsAndSyncScreen))).clearSnackBars();
      await tester.pumpAndSettle();

      // 3. Tap Decrypt again and enter CORRECT 2-char password "ab" -> succeeds with Protobuf snackbar!
      await tester.tap(find.text('Decrypt (standard Protobuf)'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'ab');
      await tester.tap(find.text('Confirm'));
      for (int attempt = 0; attempt < 200; attempt++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (find.byType(SnackBar).evaluate().isNotEmpty) {
          break;
        }
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      }

      final snackTexts = find
          .descendant(of: find.byType(SnackBar), matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .toList();
      expect(
        snackTexts,
        contains('File converted back to standard Protobuf (PPPBV1).'),
        reason: 'format=${controller.currentState.activeEntry?.format}, snacks=$snackTexts',
      );
      expect(controller.currentState.activeEntry?.format, PortfolioFileFormat.protobuf);
    });
  });

  group('3.9 Discreet Mode privacy fixes (chart PRU/tooltips & background alerts sync)', () {
    testWidgets('SecurityDetailScreen hides PRU line and masks Buy/Sell tooltips in discreet mode',
        (tester) async {
      SharedPreferences.setMockInitialValues({AppPrefKeys.discreetMode: true});
      final now = DateTime.now();
      final d0 = DateTime(now.year, now.month - 2, 1);
      final d1 = DateTime(now.year, now.month - 1, 1);
      final d2 = DateTime(now.year, now.month, 1);
      final sec = Security(
        uuid: 'sec-priv',
        name: 'Privacy ETF',
        tickerSymbol: 'PRIV',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: d0, price: 100.0),
          SecurityPrice.fromDouble(date: d1, price: 110.0),
          SecurityPrice.fromDouble(date: d2, price: 120.0),
        ],
      );
      final port = Portfolio(
        uuid: 'port-1',
        name: 'Main',
        transactions: [
          PortfolioTransaction(
            date: d1,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(777.0), // off-market execution price 77.70
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.buy,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final client = PortfolioClient(securities: [sec], portfolios: [port]);
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        initialState: PortfolioState(isLoading: false, client: client),
        autoInit: false,
      );

      final prefs = _InMemoryPrefs();
      await prefs.setBool(AppPrefKeys.discreetMode, true);
      final settingsNotifier = AppSettingsNotifier(preferences: prefs);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            useIsolateAnalyticsProvider.overrideWithValue(false),
            portfolioProvider.overrideWith((_) => controller),
            appSettingsProvider.overrideWith((_) => settingsNotifier),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: SecurityDetailScreen(securityUuid: sec.uuid),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final lineChart = tester.widget<LineChart>(find.byType(LineChart));
      // 1. Private PRU horizontal line must NOT be drawn in discreet mode!
      expect(lineChart.data.extraLinesData.horizontalLines, isEmpty);
      // 2. Private off-market execution price (77.70) must NOT pull minY down below market range (~100)!
      expect(lineChart.data.minY, greaterThan(90.0));
      // 3. Tooltip on Buy marker must mask execution price with discreet bullets!
      final buyBar = lineChart.data.lineBarsData[1];
      final tooltipItems = lineChart.data.lineTouchData.touchTooltipData.getTooltipItems([
        LineBarSpot(buyBar, 1, buyBar.spots.first),
      ]);
      expect(tooltipItems.single?.text, isNotNull);
      expect(tooltipItems.single!.text, contains('••••'));
      expect(tooltipItems.single!.text, isNot(contains('77')));
      expect(tooltipItems.single!.text, isNot(contains('110')));
    });

    testWidgets('Dashboard eye toggle and Shake-to-Discreet both sync background alerts',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final platform = _FakeAlertPlatformBridge();
      final prefs = _InMemoryPrefs();
      await prefs.setBool(AppPrefKeys.discreetMode, false);
      await prefs.setBool(AppPrefKeys.shakeDiscreet, true);
      final vault = SecureVaultService(storage: _NullReadSecureStorage());
      final homeWidget = HomeWidgetSyncService(
        platform: platform,
        preferences: prefs,
        vault: vault,
      );

      final sec = Security(
        uuid: 'sec-dca',
        name: 'DCA ETF',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 110.0),
        ],
      );
      final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
      final port = Portfolio(
        uuid: 'port-1',
        name: 'Main',
        referenceAccountUuid: acc.uuid,
      );
      final plan = InvestmentPlan(
        name: 'Monthly DCA',
        securityUuid: sec.uuid,
        portfolioUuid: port.uuid,
        accountUuid: acc.uuid,
        startDate: DateTime(2025, 1, 15),
        intervalMonths: 1,
        amountRaw: PpScale.doubleToAmount(500.0),
        autoGenerate: true,
      );
      final client = PortfolioClient(
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
        plans: [plan],
      );
      final controller = PortfolioController.withServices(
        storage: PortfolioStorageRepository(),
        vault: vault,
        preferences: prefs,
        homeWidget: homeWidget,
        initialState: PortfolioState(isLoading: false, client: client),
        autoInit: false,
      );
      final settingsNotifier = AppSettingsNotifier(
        preferences: prefs,
        platform: platform,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            useIsolateAnalyticsProvider.overrideWithValue(false),
            platformBridgeProvider.overrideWithValue(platform),
            homeWidgetSyncServiceProvider.overrideWithValue(homeWidget),
            portfolioProvider.overrideWith((_) => controller),
            appSettingsProvider.overrideWith((_) => settingsNotifier),
            biometricLockServiceProvider.overrideWithValue(_UnsupportedBiometricService()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const BiometricLockGate(child: DashboardScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      platform.scheduledAlerts.clear();

      // 1. Toggle Discreet Mode via Dashboard eye icon -> must sync background alerts with masked DCA!
      await tester.tap(find.byIcon(Icons.visibility_rounded));
      await tester.pumpAndSettle();
      expect(platform.scheduledAlerts, hasLength(1));
      expect(platform.scheduledAlerts.last.dcaJson, isNot(contains('500')));

      // 2. Toggle back via Shake-to-Discreet -> must sync background alerts again!
      expect(platform.shakeCallback, isNotNull);
      platform.shakeCallback!.call();
      await tester.pumpAndSettle();
      expect(platform.scheduledAlerts, hasLength(2));
      expect(platform.scheduledAlerts.last.dcaJson, contains('500'));
    });
  });
}
