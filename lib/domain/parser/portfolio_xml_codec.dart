import 'dart:convert';
import 'dart:io' as io show ZLibDecoder;
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import '../models/portfolio_models.dart';
import 'portfolio_crypto.dart';
import 'portfolio_protobuf_codec.dart';

class DecodedPortfolio {
  final PortfolioClient client;
  final PortfolioFileFormat format;
  final String? zipEntryName;

  DecodedPortfolio({
    required this.client,
    required this.format,
    this.zipEntryName,
  });
}

/// Lossless, XStream-compatible encoder/decoder for Portfolio Performance `.portfolio`
/// files (both plain XML and standard ZIP archives containing `data.xml`).
class PortfolioXmlCodec {
  static const String defaultZipEntryName = 'data.xml';
  static const String defaultProtobufEntryName = 'data.portfolio';

  /// Anti-Zip-Bomb security limits
  static const int maxZipEntries = 50;
  static const int maxDecompressedBytes = 100 * 1024 * 1024; // 100 MB

  static bool isEncrypted(Uint8List bytes) => PortfolioCrypto.isEncryptedBytes(bytes);

  /// Detects format (Encrypted AES-256/128, Protobuf ZIP, XML ZIP, or plain XML)
  /// with anti-Zip-Bomb enforcement and decodes into a [PortfolioClient].
  static DecodedPortfolio decodeBytes(Uint8List bytes, {String? password}) {
    if (PortfolioCrypto.isEncryptedBytes(bytes)) {
      if (password == null || password.isEmpty) {
        throw const IncorrectPortfolioPasswordException(
          'Ce fichier .portfolio est chiffré. Mot de passe requis.',
        );
      }
      final decrypted = PortfolioCrypto.decryptPortfolioBytes(
        encryptedBytes: bytes,
        password: password,
      );
      final inner = _decodeZipChecked(decrypted.zipBytes);
      return DecodedPortfolio(
        client: inner.client,
        format: inner.format == PortfolioFileFormat.protobuf
            ? PortfolioFileFormat.encryptedProtobuf
            : PortfolioFileFormat.encryptedXml,
        zipEntryName: inner.zipEntryName,
      );
    }

    if (_isZip(bytes)) {
      return _decodeZipChecked(bytes);
    }

    if (PortfolioProtobufCodec.isProtobufPayload(bytes)) {
      return DecodedPortfolio(
        client: PortfolioProtobufCodec.decode(bytes),
        format: PortfolioFileFormat.protobuf,
      );
    }

    if (bytes.length > maxDecompressedBytes) {
      throw const FormatException('XML file exceeds 100 MB security limit.');
    }
    final xmlContent = utf8.decode(bytes);
    return DecodedPortfolio(
      client: decodeXml(xmlContent),
      format: PortfolioFileFormat.xml,
    );
  }

  static DecodedPortfolio _decodeZipChecked(Uint8List zipBytes) {
    final zipDir = ZipDirectory()..read(InputMemoryStream(zipBytes));
    if (zipDir.fileHeaders.length > maxZipEntries) {
      throw const FormatException(
        'Security error: archive contains too many entries (possible Zip Bomb).',
      );
    }

    int totalDeclaredSize = 0;
    ZipFileHeader? xmlHeader;
    ZipFileHeader? protoHeader;

    for (final hdr in zipDir.fileHeaders) {
      if (hdr.filename.endsWith('/')) continue;
      if (hdr.uncompressedSize > maxDecompressedBytes) {
        throw const FormatException(
          'Security error: archive entry exceeds 100 MB limit (possible Zip Bomb).',
        );
      }
      totalDeclaredSize += hdr.uncompressedSize;
      if (totalDeclaredSize > maxDecompressedBytes) {
        throw const FormatException(
          'Security error: total decompressed size exceeds 100 MB limit.',
        );
      }
      final lower = hdr.filename.toLowerCase();
      if (lower == 'data.portfolio') {
        protoHeader = hdr;
      } else if (lower == 'data.xml' || lower == 'portfolio.xml') {
        xmlHeader = hdr;
      } else if (lower.endsWith('.xml') && xmlHeader == null) {
        xmlHeader = hdr;
      }
    }

    if (protoHeader != null) {
      final raw = _decompressZipHeaderBounded(zipBytes, protoHeader, maxDecompressedBytes);
      return DecodedPortfolio(
        client: PortfolioProtobufCodec.decode(raw),
        format: PortfolioFileFormat.protobuf,
        zipEntryName: protoHeader.filename,
      );
    }

    if (xmlHeader != null) {
      final raw = _decompressZipHeaderBounded(zipBytes, xmlHeader, maxDecompressedBytes);
      final xmlContent = utf8.decode(raw);
      return DecodedPortfolio(
        client: decodeXml(xmlContent),
        format: PortfolioFileFormat.zip,
        zipEntryName: xmlHeader.filename,
      );
    }

    throw const FormatException(
      'ZIP archive does not contain a Portfolio Performance entry (data.xml or data.portfolio).',
    );
  }

  /// Decompresses a ZIP entry directly from [zipBytes] with a strict hard output cap
  /// so a Zip Bomb with a spoofed header size is aborted mid-stream before exhausting RAM.
  static Uint8List _decompressZipHeaderBounded(
    Uint8List zipBytes,
    ZipFileHeader hdr,
    int maxBytes,
  ) {
    final lfh = hdr.localHeaderOffset;
    if (lfh < 0 || lfh + 30 > zipBytes.length) {
      throw const FormatException('Corrupted ZIP entry: invalid local file header offset.');
    }
    final bd = ByteData.sublistView(zipBytes);
    final fnLen = bd.getUint16(lfh + 26, Endian.little);
    final extraLen = bd.getUint16(lfh + 28, Endian.little);
    final dataStart = lfh + 30 + fnLen + extraLen;
    final dataEnd = dataStart + hdr.compressedSize;
    if (dataStart < 0 || dataEnd > zipBytes.length || dataEnd < dataStart) {
      throw const FormatException('Corrupted ZIP entry: compressed range out of bounds.');
    }
    final compressed = Uint8List.sublistView(zipBytes, dataStart, dataEnd);

    if (hdr.compressionMethod == 0) {
      // Stored (uncompressed)
      if (compressed.length > maxBytes) {
        throw const FormatException('Security error: payload exceeds 100 MB limit.');
      }
      return compressed;
    }
    if (hdr.compressionMethod == 8) {
      // Raw DEFLATE streamed through bounded sink (aborts immediately at maxBytes + 1)
      final sink = _BoundedByteSink(maxBytes);
      final conv = io.ZLibDecoder(raw: true).startChunkedConversion(sink);
      const chunkSize = 64 * 1024;
      for (int off = 0; off < compressed.length; off += chunkSize) {
        final end = (off + chunkSize < compressed.length) ? off + chunkSize : compressed.length;
        conv.add(Uint8List.sublistView(compressed, off, end));
      }
      conv.close();
      return sink.toBytes();
    }
    throw FormatException('Unsupported ZIP compression method: ${hdr.compressionMethod}');
  }

  /// Encodes a [PortfolioClient] back into bytes in the requested format
  /// (XML, ZIP, Protobuf, AES-256 Encrypted XML, or AES-256 Encrypted Protobuf).
  static Uint8List encodeBytes(
    PortfolioClient client, {
    PortfolioFileFormat format = PortfolioFileFormat.zip,
    String? password,
    String? zipEntryName,
  }) {
    if (format == PortfolioFileFormat.xml) {
      return Uint8List.fromList(utf8.encode(encodeXml(client)));
    }

    final isProto = format.isProtobuf;
    final entryName = zipEntryName ??
        (isProto ? defaultProtobufEntryName : defaultZipEntryName);
    final payloadBytes = isProto
        ? PortfolioProtobufCodec.encode(client)
        : Uint8List.fromList(utf8.encode(encodeXml(client)));

    final archive = Archive();
    archive.addFile(ArchiveFile(entryName, payloadBytes.length, payloadBytes));
    final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));

    if (format.isEncrypted) {
      if (password == null || password.isEmpty) {
        throw const IncorrectPortfolioPasswordException(
          'Un mot de passe est requis pour chiffrer ce portefeuille en AES-256.',
        );
      }
      return PortfolioCrypto.encryptZipPayload(
        zipBytes: zipBytes,
        password: password,
        contentType: isProto ? 2 : 1,
        version: client.version,
      );
    }

    return zipBytes;
  }

  static bool _isZip(Uint8List bytes) {
    return bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
  }

  /// Decodes a Portfolio Performance XML string into a [PortfolioClient].
  static PortfolioClient decodeXml(String xmlString) {
    final doc = XmlDocument.parse(xmlString);
    final root = doc.rootElement;
    if (root.name.local != 'client') {
      throw FormatException('Expected <client> root element, found <${root.name.local}>');
    }

    final version = int.tryParse(_childText(root, 'version') ?? '') ?? 66;
    final baseCurrency = _childText(root, 'baseCurrency') ?? 'EUR';

    final client = PortfolioClient(
      version: version,
      baseCurrency: baseCurrency,
    );

    // Build global ID lookup map for XStream ID_REFERENCES mode (id="42" -> XmlElement)
    final idMap = <String, XmlElement>{};
    for (final node in doc.descendants.whereType<XmlElement>()) {
      final id = node.getAttribute('id');
      if (id != null && id.isNotEmpty) {
        idMap[id] = node;
      }
    }

    // Maps from resolved XmlElement identity -> domain UUIDs
    final securityElementToUuid = <XmlElement, String>{};
    final accountElementToUuid = <XmlElement, String>{};
    final portfolioElementToUuid = <XmlElement, String>{};
    final accountTxElementToUuid = <XmlElement, String>{};
    final portfolioTxElementToUuid = <XmlElement, String>{};

    // 1. Parse Securities (resolving references on both <security> and <latest>)
    final securitiesEl = root.getElement('securities');
    if (securitiesEl != null) {
      for (final rawSecEl in securitiesEl.childElements.where((e) => e.name.local == 'security')) {
        final secEl = _resolveXStreamRef(rawSecEl, idMap);
        if (secEl == null) continue;
        final sec = _parseSecurity(secEl, idMap);
        client.securities.add(sec);
        securityElementToUuid[secEl] = sec.uuid;
        securityElementToUuid[rawSecEl] = sec.uuid;
      }
    }

    // 2. Parse Watchlists
    final watchlistsEl = root.getElement('watchlists');
    if (watchlistsEl != null) {
      for (final rawWlEl in watchlistsEl.childElements.where((e) => e.name.local == 'watchlist')) {
        final wlEl = _resolveXStreamRef(rawWlEl, idMap);
        if (wlEl == null) continue;
        final name = _childText(wlEl, 'name') ?? 'Watchlist';
        final secUuids = <String>[];
        final wlSecs = wlEl.getElement('securities');
        if (wlSecs != null) {
          for (final secRef in wlSecs.childElements.where((e) => e.name.local == 'security')) {
            final resolved = _resolveXStreamRef(secRef, idMap);
            final uuid = resolved != null ? securityElementToUuid[resolved] : null;
            if (uuid != null) secUuids.add(uuid);
          }
        }
        client.watchlists.add(Watchlist(name: name, securityUuids: secUuids));
      }
    }

    // 3. First pass on Accounts & Portfolios: ALWAYS resolve XStream references on
    // <account>, <account-transaction>, <portfolio>, and <portfolio-transaction>!
    // (In real PP Desktop XML, <accounts> comes before <portfolios>, so BuySell
    // crossEntries serialize <portfolio> inline inside <accounts> and <portfolios>
    // contains `<portfolio reference="../../accounts/.../crossEntry/portfolio"/>`!)
    final accountsEl = root.getElement('accounts');
    final rawAccountTxs = <(XmlElement, AccountTransaction)>[];
    if (accountsEl != null) {
      for (final rawAccEl in accountsEl.childElements.where((e) => e.name.local == 'account')) {
        final accEl = _resolveXStreamRef(rawAccEl, idMap);
        if (accEl == null) continue;
        final acc = Account(
          uuid: _childText(accEl, 'uuid'),
          name: _childText(accEl, 'name') ?? 'Account',
          currencyCode: _childText(accEl, 'currencyCode') ?? baseCurrency,
          isRetired: _childText(accEl, 'isRetired') == 'true',
          note: _childText(accEl, 'note'),
          updatedAt: _parseDateTime(_childText(accEl, 'updatedAt')),
        );
        client.accounts.add(acc);
        accountElementToUuid[accEl] = acc.uuid;
        accountElementToUuid[rawAccEl] = acc.uuid;

        final txsEl = accEl.getElement('transactions');
        if (txsEl != null) {
          for (final rawTxEl
              in txsEl.childElements.where((e) => e.name.local == 'account-transaction')) {
            final txEl = _resolveXStreamRef(rawTxEl, idMap);
            if (txEl == null) continue;
            final tx =
                _parseAccountTransactionBase(txEl, baseCurrency, securityElementToUuid, idMap);
            acc.transactions.add(tx);
            accountTxElementToUuid[txEl] = tx.uuid;
            accountTxElementToUuid[rawTxEl] = tx.uuid;
            rawAccountTxs.add((txEl, tx));
          }
        }
      }
    }

    final portfoliosEl = root.getElement('portfolios');
    final rawPortfolioTxs = <(XmlElement, PortfolioTransaction)>[];
    if (portfoliosEl != null) {
      for (final rawPortEl
          in portfoliosEl.childElements.where((e) => e.name.local == 'portfolio')) {
        final portEl = _resolveXStreamRef(rawPortEl, idMap);
        if (portEl == null) continue;

        String? refAccountUuid;
        final refAccEl = portEl.getElement('referenceAccount');
        if (refAccEl != null) {
          final resolved = _resolveXStreamRef(refAccEl, idMap);
          if (resolved != null) refAccountUuid = accountElementToUuid[resolved];
        }
        final port = Portfolio(
          uuid: _childText(portEl, 'uuid'),
          name: _childText(portEl, 'name') ?? 'Portfolio',
          referenceAccountUuid: refAccountUuid,
          isRetired: _childText(portEl, 'isRetired') == 'true',
          note: _childText(portEl, 'note'),
          updatedAt: _parseDateTime(_childText(portEl, 'updatedAt')),
        );
        client.portfolios.add(port);
        portfolioElementToUuid[portEl] = port.uuid;
        portfolioElementToUuid[rawPortEl] = port.uuid;

        final txsEl = portEl.getElement('transactions');
        if (txsEl != null) {
          for (final rawTxEl
              in txsEl.childElements.where((e) => e.name.local == 'portfolio-transaction')) {
            final txEl = _resolveXStreamRef(rawTxEl, idMap);
            if (txEl == null) continue;
            final tx =
                _parsePortfolioTransactionBase(txEl, baseCurrency, securityElementToUuid, idMap);
            if (tx != null) {
              port.transactions.add(tx);
              portfolioTxElementToUuid[txEl] = tx.uuid;
              portfolioTxElementToUuid[rawTxEl] = tx.uuid;
              rawPortfolioTxs.add((txEl, tx));
            }
          }
        }
      }
    }

    // 4. Second pass: resolve crossEntries on all Account & Portfolio transactions
    for (final (txEl, tx) in rawAccountTxs) {
      final crossEl = txEl.getElement('crossEntry');
      if (crossEl != null) {
        tx.crossEntry = _parseCrossEntry(
          crossEl,
          accountElementToUuid,
          portfolioElementToUuid,
          accountTxElementToUuid,
          portfolioTxElementToUuid,
          idMap,
        );
      }
    }
    for (final (txEl, tx) in rawPortfolioTxs) {
      final crossEl = txEl.getElement('crossEntry');
      if (crossEl != null) {
        tx.crossEntry = _parseCrossEntry(
          crossEl,
          accountElementToUuid,
          portfolioElementToUuid,
          accountTxElementToUuid,
          portfolioTxElementToUuid,
          idMap,
        );
      }
    }

    // 5. Parse Investment Plans
    final plansEl = root.getElement('plans');
    if (plansEl != null) {
      for (final rawPlanEl in plansEl.childElements.where((e) => e.name.local == 'plan')) {
        final planEl = _resolveXStreamRef(rawPlanEl, idMap);
        if (planEl == null) continue;
        String? secUuid;
        final secEl = planEl.getElement('security');
        if (secEl != null) {
          final resolved = _resolveXStreamRef(secEl, idMap);
          if (resolved != null) secUuid = securityElementToUuid[resolved];
        }
        String? portUuid;
        final portEl = planEl.getElement('portfolio');
        if (portEl != null) {
          final resolved = _resolveXStreamRef(portEl, idMap);
          if (resolved != null) portUuid = portfolioElementToUuid[resolved];
        }
        String? accUuid;
        final accEl = planEl.getElement('account');
        if (accEl != null) {
          final resolved = _resolveXStreamRef(accEl, idMap);
          if (resolved != null) accUuid = accountElementToUuid[resolved];
        }

        final txUuids = <String>[];
        final txsEl = planEl.getElement('transactions');
        if (txsEl != null) {
          for (final refEl in txsEl.childElements) {
            final resolved = _resolveXStreamRef(refEl, idMap);
            if (resolved != null) {
              final id = portfolioTxElementToUuid[resolved] ?? accountTxElementToUuid[resolved];
              if (id != null) txUuids.add(id);
            }
          }
        }

        client.plans.add(
          InvestmentPlan(
            name: _childText(planEl, 'name') ?? 'Plan',
            note: _childText(planEl, 'note'),
            securityUuid: secUuid,
            portfolioUuid: portUuid,
            accountUuid: accUuid,
            autoGenerate: _childText(planEl, 'autoGenerate') == 'true',
            startDate: _parseDateTime(_childText(planEl, 'date')) ?? DateTime.now(),
            intervalMonths: int.tryParse(_childText(planEl, 'interval') ?? '') ?? 1,
            amountRaw: int.tryParse(_childText(planEl, 'amount') ?? '') ?? 0,
            feesRaw: int.tryParse(_childText(planEl, 'fees') ?? '') ?? 0,
            taxesRaw: int.tryParse(_childText(planEl, 'taxes') ?? '') ?? 0,
            transactionUuids: txUuids,
          ),
        );
      }
    }

    // 6. Parse Taxonomies
    final taxonomiesEl = root.getElement('taxonomies');
    if (taxonomiesEl != null) {
      for (final rawTaxEl in taxonomiesEl.childElements.where((e) => e.name.local == 'taxonomy')) {
        final taxEl = _resolveXStreamRef(rawTaxEl, idMap);
        if (taxEl == null) continue;
        final rawRootEl = taxEl.getElement('root');
        final rootEl = rawRootEl != null ? _resolveXStreamRef(rawRootEl, idMap) : null;
        if (rootEl == null) continue;
        final dims = <String>[];
        final dimsEl = taxEl.getElement('dimensions');
        if (dimsEl != null) {
          for (final s in dimsEl.childElements.where((e) => e.name.local == 'string')) {
            dims.add(s.innerText);
          }
        }
        client.taxonomies.add(
          Taxonomy(
            id: _childText(taxEl, 'id'),
            name: _childText(taxEl, 'name') ?? 'Taxonomy',
            source: _childText(taxEl, 'source'),
            dimensions: dims,
            root: _parseClassification(
              rootEl,
              securityElementToUuid,
              accountElementToUuid,
              idMap,
            ),
          ),
        );
      }
    }

    // 7. Parse Properties
    final propsEl = root.getElement('properties');
    if (propsEl != null) {
      for (final entryEl in propsEl.childElements.where((e) => e.name.local == 'entry')) {
        final strings = entryEl.childElements.where((e) => e.name.local == 'string').toList();
        if (strings.length >= 2) {
          client.properties[strings[0].innerText] = strings[1].innerText;
        }
      }
    }

    // 8. Parse optional exchange rates (if stored in custom exchangeRates section or properties)
    final fxEl = root.getElement('exchangeRates');
    if (fxEl != null) {
      for (final seriesEl in fxEl.childElements.where((e) => e.name.local == 'series')) {
        final pair = seriesEl.getAttribute('pair');
        if (pair == null) continue;
        final map = <DateTime, double>{};
        for (final rEl in seriesEl.childElements.where((e) => e.name.local == 'rate')) {
          final d = _parseDate(rEl.getAttribute('t'));
          final v = double.tryParse(rEl.getAttribute('v') ?? '');
          if (d != null && v != null) map[d] = v;
        }
        if (map.isNotEmpty) client.exchangeRates[pair] = map;
      }
    }

    // 9. Preserve unknown/desktop sections verbatim (dashboards, settings, etc.)
    const knownSections = {
      'version',
      'baseCurrency',
      'securities',
      'watchlists',
      'accounts',
      'portfolios',
      'plans',
      'taxonomies',
      'properties',
      'exchangeRates',
    };
    for (final child in root.childElements) {
      if (!knownSections.contains(child.name.local)) {
        client.preservedSections[child.name.local] = child.toXmlString(pretty: true);
      }
    }

    return client;
  }

  static Security _parseSecurity(XmlElement secEl, Map<String, XmlElement> idMap) {
    final prices = <SecurityPrice>[];
    final pricesEl = secEl.getElement('prices');
    if (pricesEl != null) {
      for (final rawPEl in pricesEl.childElements.where((e) => e.name.local == 'price')) {
        final pEl = _resolveXStreamRef(rawPEl, idMap);
        if (pEl == null) continue;
        final date = _parseDate(pEl.getAttribute('t'));
        final val = int.tryParse(pEl.getAttribute('v') ?? '');
        if (date != null && val != null) {
          prices.add(SecurityPrice(date: date, valueRaw: val));
        }
      }
      prices.sort((a, b) => a.date.compareTo(b.date));
    }

    LatestSecurityPrice? latest;
    final rawLatestEl = secEl.getElement('latest');
    final latestEl = rawLatestEl != null ? _resolveXStreamRef(rawLatestEl, idMap) : null;
    if (latestEl != null) {
      final date = _parseDate(latestEl.getAttribute('t'));
      final val = int.tryParse(latestEl.getAttribute('v') ?? '');
      if (date != null && val != null) {
        latest = LatestSecurityPrice(
          date: date,
          valueRaw: val,
          highRaw: int.tryParse(_childText(latestEl, 'high') ?? '') ?? -1,
          lowRaw: int.tryParse(_childText(latestEl, 'low') ?? '') ?? -1,
          volume: int.tryParse(_childText(latestEl, 'volume') ?? '') ?? -1,
        );
      }
    }

    const knownSecChildren = {
      'uuid',
      'onlineId',
      'name',
      'currencyCode',
      'isin',
      'wkn',
      'tickerSymbol',
      'note',
      'feed',
      'feedURL',
      'latestFeed',
      'latestFeedURL',
      'isRetired',
      'prices',
      'latest',
      'updatedAt',
    };
    final preserved = <String>[];
    for (final child in secEl.childElements) {
      if (!knownSecChildren.contains(child.name.local)) {
        preserved.add(child.toXmlString(pretty: true));
      }
    }

    return Security(
      uuid: _childText(secEl, 'uuid'),
      onlineId: _childText(secEl, 'onlineId'),
      name: _childText(secEl, 'name') ?? 'Unnamed Security',
      currencyCode: _childText(secEl, 'currencyCode') ?? 'EUR',
      isin: _childText(secEl, 'isin'),
      wkn: _childText(secEl, 'wkn'),
      tickerSymbol: _childText(secEl, 'tickerSymbol'),
      note: _childText(secEl, 'note'),
      feed: _childText(secEl, 'feed'),
      feedUrl: _childText(secEl, 'feedURL'),
      latestFeed: _childText(secEl, 'latestFeed'),
      latestFeedUrl: _childText(secEl, 'latestFeedURL'),
      isRetired: _childText(secEl, 'isRetired') == 'true',
      prices: prices,
      latest: latest,
      updatedAt: _parseDateTime(_childText(secEl, 'updatedAt')),
      preservedChildrenXml: preserved,
    );
  }

  static AccountTransaction _parseAccountTransactionBase(
    XmlElement txEl,
    String defaultCurrency,
    Map<XmlElement, String> securityElementToUuid,
    Map<String, XmlElement> idMap,
  ) {
    String? secUuid;
    final secEl = txEl.getElement('security');
    if (secEl != null) {
      final resolved = _resolveXStreamRef(secEl, idMap);
      if (resolved != null) secUuid = securityElementToUuid[resolved];
    }

    return AccountTransaction(
      uuid: _childText(txEl, 'uuid'),
      date: _parseDateTime(_childText(txEl, 'date')) ?? DateTime.now(),
      currencyCode: _childText(txEl, 'currencyCode') ?? defaultCurrency,
      amountRaw: int.tryParse(_childText(txEl, 'amount') ?? '') ?? 0,
      sharesRaw: int.tryParse(_childText(txEl, 'shares') ?? '') ?? 0,
      type: AccountTransactionTypeExt.fromXml(_childText(txEl, 'type') ?? 'DEPOSIT'),
      securityUuid: secUuid,
      note: _childText(txEl, 'note'),
      source: _childText(txEl, 'source'),
      units: _parseUnits(txEl.getElement('units')),
      updatedAt: _parseDateTime(_childText(txEl, 'updatedAt')),
    );
  }

  static PortfolioTransaction? _parsePortfolioTransactionBase(
    XmlElement txEl,
    String defaultCurrency,
    Map<XmlElement, String> securityElementToUuid,
    Map<String, XmlElement> idMap,
  ) {
    String? secUuid;
    final secEl = txEl.getElement('security');
    if (secEl != null) {
      final resolved = _resolveXStreamRef(secEl, idMap);
      if (resolved != null) secUuid = securityElementToUuid[resolved];
    }
    if (secUuid == null) return null;

    return PortfolioTransaction(
      uuid: _childText(txEl, 'uuid'),
      date: _parseDateTime(_childText(txEl, 'date')) ?? DateTime.now(),
      currencyCode: _childText(txEl, 'currencyCode') ?? defaultCurrency,
      amountRaw: int.tryParse(_childText(txEl, 'amount') ?? '') ?? 0,
      sharesRaw: int.tryParse(_childText(txEl, 'shares') ?? '') ?? 0,
      type: PortfolioTransactionTypeExt.fromXml(_childText(txEl, 'type') ?? 'BUY'),
      securityUuid: secUuid,
      note: _childText(txEl, 'note'),
      source: _childText(txEl, 'source'),
      units: _parseUnits(txEl.getElement('units')),
      updatedAt: _parseDateTime(_childText(txEl, 'updatedAt')),
    );
  }

  static List<TransactionUnit> _parseUnits(XmlElement? unitsEl) {
    if (unitsEl == null) return [];
    final result = <TransactionUnit>[];
    for (final uEl in unitsEl.childElements.where((e) => e.name.local == 'unit')) {
      final type = TransactionUnit.fromXmlType(uEl.getAttribute('type') ?? 'FEE');
      final amountEl = uEl.getElement('amount');
      if (amountEl == null) continue;
      final currency = amountEl.getAttribute('currency') ?? 'EUR';
      final amountRaw = int.tryParse(amountEl.getAttribute('amount') ?? '') ?? 0;

      final forexEl = uEl.getElement('forex');
      final forexCurrency = forexEl?.getAttribute('currency');
      final forexAmountRaw =
          forexEl != null ? int.tryParse(forexEl.getAttribute('amount') ?? '') : null;
      final exchangeRate = double.tryParse(_childText(uEl, 'exchangeRate') ?? '');

      result.add(
        TransactionUnit(
          type: type,
          currencyCode: currency,
          amountRaw: amountRaw,
          forexCurrencyCode: forexCurrency,
          forexAmountRaw: forexAmountRaw,
          exchangeRate: exchangeRate,
        ),
      );
    }
    return result;
  }

  static CrossEntryRef? _parseCrossEntry(
    XmlElement crossEl,
    Map<XmlElement, String> accountMap,
    Map<XmlElement, String> portfolioMap,
    Map<XmlElement, String> accountTxMap,
    Map<XmlElement, String> portfolioTxMap,
    Map<String, XmlElement> idMap,
  ) {
    final resolved = _resolveXStreamRef(crossEl, idMap);
    if (resolved == null) return null;
    final cls = (resolved.getAttribute('class') ?? crossEl.getAttribute('class') ?? '').toLowerCase();

    String? lookup(XmlElement? el, Map<XmlElement, String> map) {
      if (el == null) return null;
      final r = _resolveXStreamRef(el, idMap);
      return r != null ? map[r] : null;
    }

    if (cls == 'buysell') {
      return CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: lookup(resolved.getElement('portfolio'), portfolioMap),
        portfolioTransactionUuid:
            lookup(resolved.getElement('portfolioTransaction'), portfolioTxMap),
        accountUuid: lookup(resolved.getElement('account'), accountMap),
        accountTransactionUuid: lookup(resolved.getElement('accountTransaction'), accountTxMap),
      );
    } else if (cls == 'account-transfer') {
      return CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: lookup(resolved.getElement('accountFrom'), accountMap),
        accountFromTxUuid: lookup(resolved.getElement('transactionFrom'), accountTxMap),
        accountToUuid: lookup(resolved.getElement('accountTo'), accountMap),
        accountToTxUuid: lookup(resolved.getElement('transactionTo'), accountTxMap),
      );
    } else if (cls == 'portfolio-transfer') {
      return CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: lookup(resolved.getElement('portfolioFrom'), portfolioMap),
        portfolioFromTxUuid: lookup(resolved.getElement('transactionFrom'), portfolioTxMap),
        portfolioToUuid: lookup(resolved.getElement('portfolioTo'), portfolioMap),
        portfolioToTxUuid: lookup(resolved.getElement('transactionTo'), portfolioTxMap),
      );
    }
    return null;
  }

  static Classification _parseClassification(
    XmlElement el,
    Map<XmlElement, String> securityMap,
    Map<XmlElement, String> accountMap,
    Map<String, XmlElement> idMap,
  ) {
    final children = <Classification>[];
    final childrenEl = el.getElement('children');
    if (childrenEl != null) {
      for (final rawCEl in childrenEl.childElements.where((e) => e.name.local == 'classification')) {
        final cEl = _resolveXStreamRef(rawCEl, idMap);
        if (cEl != null) {
          children.add(_parseClassification(cEl, securityMap, accountMap, idMap));
        }
      }
    }

    final assignments = <ClassificationAssignment>[];
    final assignmentsEl = el.getElement('assignments');
    if (assignmentsEl != null) {
      for (final aEl in assignmentsEl.childElements.where((e) => e.name.local == 'assignment')) {
        final ivEl = aEl.getElement('investmentVehicle');
        if (ivEl == null) continue;
        final cls = (ivEl.getAttribute('class') ?? 'security').toLowerCase();
        final resolved = _resolveXStreamRef(ivEl, idMap);
        if (resolved == null) continue;

        final vehicleType =
            cls == 'account' ? InvestmentVehicleType.account : InvestmentVehicleType.security;
        final uuid =
            vehicleType == InvestmentVehicleType.account ? accountMap[resolved] : securityMap[resolved];
        if (uuid == null) continue;

        assignments.add(
          ClassificationAssignment(
            vehicleType: vehicleType,
            vehicleUuid: uuid,
            weight: int.tryParse(_childText(aEl, 'weight') ?? '') ?? PpScale.weightFactor,
            rank: int.tryParse(_childText(aEl, 'rank') ?? '') ?? 0,
          ),
        );
      }
    }

    return Classification(
      id: _childText(el, 'id'),
      name: _childText(el, 'name') ?? 'Category',
      colorHex: _childText(el, 'color'),
      weight: int.tryParse(_childText(el, 'weight') ?? '') ?? 0,
      rank: int.tryParse(_childText(el, 'rank') ?? '') ?? 0,
      note: _childText(el, 'note'),
      children: children,
      assignments: assignments,
    );
  }

  /// Resolves ALL XStream reference styles:
  /// - `ID_REFERENCES`: `reference="42"` -> looks up element with `id="42"`
  /// - `XPATH_RELATIVE_REFERENCES`: `reference="../../accounts/.../portfolio"`
  /// - `XPATH_ABSOLUTE_REFERENCES`: `reference="/client/securities/security[2]"`
  /// Follows chained references recursively.
  static XmlElement? _resolveXStreamRef(
    XmlElement node,
    Map<String, XmlElement> idMap, [
    int depth = 0,
  ]) {
    if (depth > 12) return null;
    final ref = node.getAttribute('reference');
    if (ref == null || ref.isEmpty) return node;

    // 1. Direct ID_REFERENCES lookup
    if (idMap.containsKey(ref)) {
      final target = idMap[ref]!;
      return target.getAttribute('reference') != null
          ? _resolveXStreamRef(target, idMap, depth + 1)
          : target;
    }

    // 2. XPath absolute or relative resolution
    XmlElement? current = node;
    var segments = ref.split('/');
    if (ref.startsWith('/')) {
      current = node.document?.rootElement;
      segments = segments.where((s) => s.isNotEmpty).toList();
      if (segments.isNotEmpty && current != null && segments.first == current.name.local) {
        segments = segments.sublist(1);
      }
    }

    for (final segment in segments) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        current = current?.parentElement;
        if (current == null) return null;
        continue;
      }

      final match = RegExp(r'^([^\[]+)(?:\[(\d+)\])?$').firstMatch(segment);
      if (match == null) return null;
      final tagName = match.group(1)!;
      final targetIndex = match.group(2) != null ? int.parse(match.group(2)!) : 1;

      int count = 0;
      XmlElement? found;
      for (final child in current!.childElements) {
        if (child.name.local == tagName) {
          count++;
          if (count == targetIndex) {
            found = child;
            break;
          }
        }
      }
      if (found == null) return null;
      current = found;
    }

    if (current != null && current.getAttribute('reference') != null) {
      return _resolveXStreamRef(current, idMap, depth + 1);
    }
    return current;
  }

  // ===========================================================================
  // ENCODER (XStream XML generation with exact relative XPath references)
  // ===========================================================================

  static String encodeXml(PortfolioClient client) {
    // Precompute canonical XStream paths for all referencable objects
    final secPath = <String, List<String>>{};
    for (int i = 0; i < client.securities.length; i++) {
      secPath[client.securities[i].uuid] = ['securities', _xpathSeg('security', i)];
    }

    final accPath = <String, List<String>>{};
    final accTxPath = <String, List<String>>{};
    for (int i = 0; i < client.accounts.length; i++) {
      final aSeg = _xpathSeg('account', i);
      accPath[client.accounts[i].uuid] = ['accounts', aSeg];
      for (int j = 0; j < client.accounts[i].transactions.length; j++) {
        accTxPath[client.accounts[i].transactions[j].uuid] = [
          'accounts',
          aSeg,
          'transactions',
          _xpathSeg('account-transaction', j),
        ];
      }
    }

    final portPath = <String, List<String>>{};
    final portTxPath = <String, List<String>>{};
    for (int i = 0; i < client.portfolios.length; i++) {
      final pSeg = _xpathSeg('portfolio', i);
      portPath[client.portfolios[i].uuid] = ['portfolios', pSeg];
      for (int j = 0; j < client.portfolios[i].transactions.length; j++) {
        portTxPath[client.portfolios[i].transactions[j].uuid] = [
          'portfolios',
          pSeg,
          'transactions',
          _xpathSeg('portfolio-transaction', j),
        ];
      }
    }

    // Track first emitted crossEntry path so paired transaction references it cleanly
    final emittedCrossEntryPath = <String, List<String>>{};

    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element('client', nest: () {
      _elText(builder, 'version', client.version.toString());
      _elText(builder, 'baseCurrency', client.baseCurrency);

      // 1. Securities
      builder.element('securities', nest: () {
        for (final sec in client.securities) {
          builder.element('security', nest: () {
            _elText(builder, 'uuid', sec.uuid);
            if (sec.onlineId != null) _elText(builder, 'onlineId', sec.onlineId!);
            _elText(builder, 'name', sec.name);
            _elText(builder, 'currencyCode', sec.currencyCode);
            if (sec.isin != null && sec.isin!.isNotEmpty) _elText(builder, 'isin', sec.isin!);
            if (sec.wkn != null && sec.wkn!.isNotEmpty) _elText(builder, 'wkn', sec.wkn!);
            if (sec.tickerSymbol != null && sec.tickerSymbol!.isNotEmpty) {
              _elText(builder, 'tickerSymbol', sec.tickerSymbol!);
            }
            if (sec.note != null && sec.note!.isNotEmpty) _elText(builder, 'note', sec.note!);
            if (sec.feed != null && sec.feed!.isNotEmpty) _elText(builder, 'feed', sec.feed!);
            if (sec.feedUrl != null && sec.feedUrl!.isNotEmpty) {
              _elText(builder, 'feedURL', sec.feedUrl!);
            }
            if (sec.latestFeed != null && sec.latestFeed!.isNotEmpty) {
              _elText(builder, 'latestFeed', sec.latestFeed!);
            }
            if (sec.latestFeedUrl != null && sec.latestFeedUrl!.isNotEmpty) {
              _elText(builder, 'latestFeedURL', sec.latestFeedUrl!);
            }
            builder.element('prices', nest: () {
              for (final p in sec.prices) {
                builder.element('price', attributes: {
                  't': _formatIsoDate(p.date),
                  'v': p.valueRaw.toString(),
                });
              }
            });
            if (sec.latest != null) {
              builder.element('latest', attributes: {
                't': _formatIsoDate(sec.latest!.date),
                'v': sec.latest!.valueRaw.toString(),
              }, nest: () {
                _elText(builder, 'high', sec.latest!.highRaw.toString());
                _elText(builder, 'low', sec.latest!.lowRaw.toString());
                _elText(builder, 'volume', sec.latest!.volume.toString());
              });
            }
            _elText(builder, 'isRetired', sec.isRetired.toString());
            if (sec.updatedAt != null) {
              _elText(builder, 'updatedAt', _formatIsoDateTimeUtc(sec.updatedAt!));
            }
            for (final rawXml in sec.preservedChildrenXml) {
              _appendRawXml(builder, rawXml);
            }
          });
        }
      });

      // 2. Watchlists
      builder.element('watchlists', nest: () {
        for (int i = 0; i < client.watchlists.length; i++) {
          final wl = client.watchlists[i];
          final wlPath = ['watchlists', _xpathSeg('watchlist', i), 'securities'];
          builder.element('watchlist', nest: () {
            _elText(builder, 'name', wl.name);
            builder.element('securities', nest: () {
              int idx = 0;
              for (final sUuid in wl.securityUuids) {
                final target = secPath[sUuid];
                if (target == null) continue;
                final cur = [...wlPath, _xpathSeg('security', idx++)];
                builder.element('security', attributes: {
                  'reference': _relPath(cur, target),
                });
              }
            });
          });
        }
      });

      // 3. Accounts
      builder.element('accounts', nest: () {
        for (int i = 0; i < client.accounts.length; i++) {
          final acc = client.accounts[i];
          final aSeg = _xpathSeg('account', i);
          builder.element('account', nest: () {
            _elText(builder, 'uuid', acc.uuid);
            _elText(builder, 'name', acc.name);
            _elText(builder, 'currencyCode', acc.currencyCode);
            _elText(builder, 'isRetired', acc.isRetired.toString());
            if (acc.note != null && acc.note!.isNotEmpty) _elText(builder, 'note', acc.note!);
            builder.element('transactions', nest: () {
              for (int j = 0; j < acc.transactions.length; j++) {
                final tx = acc.transactions[j];
                final txPath = ['accounts', aSeg, 'transactions', _xpathSeg('account-transaction', j)];
                builder.element('account-transaction', nest: () {
                  _elText(builder, 'uuid', tx.uuid);
                  _elText(builder, 'date', _formatTxDate(tx.date));
                  _elText(builder, 'currencyCode', tx.currencyCode);
                  _elText(builder, 'amount', tx.amountRaw.toString());
                  if (tx.securityUuid != null && secPath.containsKey(tx.securityUuid)) {
                    builder.element('security', attributes: {
                      'reference': _relPath([...txPath, 'security'], secPath[tx.securityUuid!]!),
                    });
                  }
                  if (tx.crossEntry != null) {
                    _writeCrossEntry(
                      builder,
                      tx.crossEntry!,
                      [...txPath, 'crossEntry'],
                      accPath,
                      portPath,
                      accTxPath,
                      portTxPath,
                      emittedCrossEntryPath,
                    );
                  }
                  _elText(builder, 'shares', tx.sharesRaw.toString());
                  if (tx.note != null && tx.note!.isNotEmpty) _elText(builder, 'note', tx.note!);
                  if (tx.source != null && tx.source!.isNotEmpty) {
                    _elText(builder, 'source', tx.source!);
                  }
                  _writeUnits(builder, tx.units);
                  if (tx.updatedAt != null) {
                    _elText(builder, 'updatedAt', _formatIsoDateTimeUtc(tx.updatedAt!));
                  }
                  _elText(builder, 'type', tx.type.xmlName);
                });
              }
            });
            if (acc.updatedAt != null) {
              _elText(builder, 'updatedAt', _formatIsoDateTimeUtc(acc.updatedAt!));
            }
          });
        }
      });

      // 4. Portfolios
      builder.element('portfolios', nest: () {
        for (int i = 0; i < client.portfolios.length; i++) {
          final port = client.portfolios[i];
          final pSeg = _xpathSeg('portfolio', i);
          builder.element('portfolio', nest: () {
            _elText(builder, 'uuid', port.uuid);
            _elText(builder, 'name', port.name);
            _elText(builder, 'isRetired', port.isRetired.toString());
            if (port.note != null && port.note!.isNotEmpty) _elText(builder, 'note', port.note!);
            if (port.referenceAccountUuid != null &&
                accPath.containsKey(port.referenceAccountUuid)) {
              builder.element('referenceAccount', attributes: {
                'reference': _relPath(
                  ['portfolios', pSeg, 'referenceAccount'],
                  accPath[port.referenceAccountUuid!]!,
                ),
              });
            }
            builder.element('transactions', nest: () {
              for (int j = 0; j < port.transactions.length; j++) {
                final tx = port.transactions[j];
                final txPath = [
                  'portfolios',
                  pSeg,
                  'transactions',
                  _xpathSeg('portfolio-transaction', j),
                ];
                builder.element('portfolio-transaction', nest: () {
                  _elText(builder, 'uuid', tx.uuid);
                  _elText(builder, 'date', _formatTxDate(tx.date));
                  _elText(builder, 'currencyCode', tx.currencyCode);
                  _elText(builder, 'amount', tx.amountRaw.toString());
                  if (secPath.containsKey(tx.securityUuid)) {
                    builder.element('security', attributes: {
                      'reference': _relPath([...txPath, 'security'], secPath[tx.securityUuid]!),
                    });
                  }
                  if (tx.crossEntry != null) {
                    _writeCrossEntry(
                      builder,
                      tx.crossEntry!,
                      [...txPath, 'crossEntry'],
                      accPath,
                      portPath,
                      accTxPath,
                      portTxPath,
                      emittedCrossEntryPath,
                    );
                  }
                  _elText(builder, 'shares', tx.sharesRaw.toString());
                  if (tx.note != null && tx.note!.isNotEmpty) _elText(builder, 'note', tx.note!);
                  if (tx.source != null && tx.source!.isNotEmpty) {
                    _elText(builder, 'source', tx.source!);
                  }
                  _writeUnits(builder, tx.units);
                  if (tx.updatedAt != null) {
                    _elText(builder, 'updatedAt', _formatIsoDateTimeUtc(tx.updatedAt!));
                  }
                  _elText(builder, 'type', tx.type.xmlName);
                });
              }
            });
            if (port.updatedAt != null) {
              _elText(builder, 'updatedAt', _formatIsoDateTimeUtc(port.updatedAt!));
            }
          });
        }
      });

      // 5. Investment Plans
      builder.element('plans', nest: () {
        for (int i = 0; i < client.plans.length; i++) {
          final plan = client.plans[i];
          final pPath = ['plans', _xpathSeg('plan', i)];
          builder.element('plan', nest: () {
            _elText(builder, 'name', plan.name);
            if (plan.note != null && plan.note!.isNotEmpty) _elText(builder, 'note', plan.note!);
            if (plan.securityUuid != null && secPath.containsKey(plan.securityUuid)) {
              builder.element('security', attributes: {
                'reference': _relPath([...pPath, 'security'], secPath[plan.securityUuid!]!),
              });
            }
            if (plan.portfolioUuid != null && portPath.containsKey(plan.portfolioUuid)) {
              builder.element('portfolio', attributes: {
                'reference': _relPath([...pPath, 'portfolio'], portPath[plan.portfolioUuid!]!),
              });
            }
            if (plan.accountUuid != null && accPath.containsKey(plan.accountUuid)) {
              builder.element('account', attributes: {
                'reference': _relPath([...pPath, 'account'], accPath[plan.accountUuid!]!),
              });
            }
            _elText(builder, 'autoGenerate', plan.autoGenerate.toString());
            _elText(builder, 'date', _formatIsoDate(plan.startDate));
            _elText(builder, 'interval', plan.intervalMonths.toString());
            _elText(builder, 'amount', plan.amountRaw.toString());
            _elText(builder, 'fees', plan.feesRaw.toString());
            _elText(builder, 'taxes', plan.taxesRaw.toString());
            builder.element('transactions', nest: () {
              int idx = 0;
              for (final txId in plan.transactionUuids) {
                final target = portTxPath[txId] ?? accTxPath[txId];
                if (target == null) continue;
                final tag =
                    portTxPath.containsKey(txId) ? 'portfolio-transaction' : 'account-transaction';
                final cur = [...pPath, 'transactions', _xpathSeg(tag, idx++)];
                builder.element(tag, attributes: {'reference': _relPath(cur, target)});
              }
            });
          });
        }
      });

      // 6. Taxonomies
      builder.element('taxonomies', nest: () {
        for (int i = 0; i < client.taxonomies.length; i++) {
          final tax = client.taxonomies[i];
          final tPath = ['taxonomies', _xpathSeg('taxonomy', i)];
          builder.element('taxonomy', nest: () {
            _elText(builder, 'id', tax.id);
            _elText(builder, 'name', tax.name);
            if (tax.source != null && tax.source!.isNotEmpty) _elText(builder, 'source', tax.source!);
            builder.element('dimensions', nest: () {
              for (final d in tax.dimensions) {
                _elText(builder, 'string', d);
              }
            });
            _writeClassification(
              builder,
              tax.root,
              'root',
              [...tPath, 'root'],
              null,
              secPath,
              accPath,
            );
          });
        }
      });

      // 7. Preserved desktop sections (dashboards, settings, etc.)
      for (final rawXml in client.preservedSections.values) {
        _appendRawXml(builder, rawXml);
      }

      // 8. Properties
      builder.element('properties', nest: () {
        for (final entry in client.properties.entries) {
          builder.element('entry', nest: () {
            _elText(builder, 'string', entry.key);
            _elText(builder, 'string', entry.value);
          });
        }
      });
      // NOTE: Exchange rates are intentionally NOT written inside `<client>` XML
      // because Portfolio Performance Desktop's XStream Client schema does not have
      // an `<exchangeRates>` field. FX rates are persisted in a separate local cache.
    });

    return builder.buildDocument().toXmlString(pretty: true, indent: '  ');
  }

  static void _writeUnits(XmlBuilder builder, List<TransactionUnit> units) {
    if (units.isEmpty) return;
    builder.element('units', nest: () {
      for (final u in units) {
        builder.element('unit', attributes: {'type': u.xmlType}, nest: () {
          builder.element('amount', attributes: {
            'currency': u.currencyCode,
            'amount': u.amountRaw.toString(),
          });
          if (u.forexCurrencyCode != null && u.forexAmountRaw != null) {
            builder.element('forex', attributes: {
              'currency': u.forexCurrencyCode!,
              'amount': u.forexAmountRaw!.toString(),
            });
          }
          if (u.exchangeRate != null) {
            _elText(builder, 'exchangeRate', u.exchangeRate.toString());
          }
        });
      }
    });
  }

  static void _writeCrossEntry(
    XmlBuilder builder,
    CrossEntryRef cross,
    List<String> curPath,
    Map<String, List<String>> accPath,
    Map<String, List<String>> portPath,
    Map<String, List<String>> accTxPath,
    Map<String, List<String>> portTxPath,
    Map<String, List<String>> emittedCrossEntryPath,
  ) {
    final key = _crossEntryKey(cross);
    final cls = switch (cross.type) {
      CrossEntryType.buySell => 'buysell',
      CrossEntryType.accountTransfer => 'account-transfer',
      CrossEntryType.portfolioTransfer => 'portfolio-transfer',
    };

    if (emittedCrossEntryPath.containsKey(key)) {
      builder.element('crossEntry', attributes: {
        'class': cls,
        'reference': _relPath(curPath, emittedCrossEntryPath[key]!),
      });
      return;
    }

    emittedCrossEntryPath[key] = curPath;
    builder.element('crossEntry', attributes: {'class': cls}, nest: () {
      if (cross.type == CrossEntryType.buySell) {
        if (cross.portfolioUuid != null && portPath.containsKey(cross.portfolioUuid)) {
          builder.element('portfolio', attributes: {
            'reference': _relPath([...curPath, 'portfolio'], portPath[cross.portfolioUuid!]!),
          });
        }
        if (cross.portfolioTransactionUuid != null &&
            portTxPath.containsKey(cross.portfolioTransactionUuid)) {
          builder.element('portfolioTransaction', attributes: {
            'reference': _relPath(
              [...curPath, 'portfolioTransaction'],
              portTxPath[cross.portfolioTransactionUuid!]!,
            ),
          });
        }
        if (cross.accountUuid != null && accPath.containsKey(cross.accountUuid)) {
          builder.element('account', attributes: {
            'reference': _relPath([...curPath, 'account'], accPath[cross.accountUuid!]!),
          });
        }
        if (cross.accountTransactionUuid != null &&
            accTxPath.containsKey(cross.accountTransactionUuid)) {
          builder.element('accountTransaction', attributes: {
            'reference': _relPath(
              [...curPath, 'accountTransaction'],
              accTxPath[cross.accountTransactionUuid!]!,
            ),
          });
        }
      } else if (cross.type == CrossEntryType.accountTransfer) {
        if (cross.accountFromUuid != null && accPath.containsKey(cross.accountFromUuid)) {
          builder.element('accountFrom', attributes: {
            'reference': _relPath([...curPath, 'accountFrom'], accPath[cross.accountFromUuid!]!),
          });
        }
        if (cross.accountFromTxUuid != null && accTxPath.containsKey(cross.accountFromTxUuid)) {
          builder.element('transactionFrom', attributes: {
            'reference':
                _relPath([...curPath, 'transactionFrom'], accTxPath[cross.accountFromTxUuid!]!),
          });
        }
        if (cross.accountToUuid != null && accPath.containsKey(cross.accountToUuid)) {
          builder.element('accountTo', attributes: {
            'reference': _relPath([...curPath, 'accountTo'], accPath[cross.accountToUuid!]!),
          });
        }
        if (cross.accountToTxUuid != null && accTxPath.containsKey(cross.accountToTxUuid)) {
          builder.element('transactionTo', attributes: {
            'reference':
                _relPath([...curPath, 'transactionTo'], accTxPath[cross.accountToTxUuid!]!),
          });
        }
      } else if (cross.type == CrossEntryType.portfolioTransfer) {
        if (cross.portfolioFromUuid != null && portPath.containsKey(cross.portfolioFromUuid)) {
          builder.element('portfolioFrom', attributes: {
            'reference':
                _relPath([...curPath, 'portfolioFrom'], portPath[cross.portfolioFromUuid!]!),
          });
        }
        if (cross.portfolioFromTxUuid != null &&
            portTxPath.containsKey(cross.portfolioFromTxUuid)) {
          builder.element('transactionFrom', attributes: {
            'reference':
                _relPath([...curPath, 'transactionFrom'], portTxPath[cross.portfolioFromTxUuid!]!),
          });
        }
        if (cross.portfolioToUuid != null && portPath.containsKey(cross.portfolioToUuid)) {
          builder.element('portfolioTo', attributes: {
            'reference': _relPath([...curPath, 'portfolioTo'], portPath[cross.portfolioToUuid!]!),
          });
        }
        if (cross.portfolioToTxUuid != null && portTxPath.containsKey(cross.portfolioToTxUuid)) {
          builder.element('transactionTo', attributes: {
            'reference':
                _relPath([...curPath, 'transactionTo'], portTxPath[cross.portfolioToTxUuid!]!),
          });
        }
      }
    });
  }

  static String _crossEntryKey(CrossEntryRef c) {
    return '${c.type.name}|${c.portfolioTransactionUuid ?? ''}|${c.accountTransactionUuid ?? ''}'
        '|${c.accountFromTxUuid ?? ''}|${c.accountToTxUuid ?? ''}'
        '|${c.portfolioFromTxUuid ?? ''}|${c.portfolioToTxUuid ?? ''}';
  }

  static void _writeClassification(
    XmlBuilder builder,
    Classification cls,
    String tagName,
    List<String> curPath,
    List<String>? parentPath,
    Map<String, List<String>> secPath,
    Map<String, List<String>> accPath,
  ) {
    builder.element(tagName, nest: () {
      _elText(builder, 'id', cls.id);
      _elText(builder, 'name', cls.name);
      if (cls.colorHex != null && cls.colorHex!.isNotEmpty) {
        _elText(builder, 'color', cls.colorHex!);
      }
      if (parentPath != null) {
        builder.element('parent', attributes: {
          'reference': _relPath([...curPath, 'parent'], parentPath),
        });
      }
      builder.element('children', nest: () {
        for (int i = 0; i < cls.children.length; i++) {
          final cPath = [...curPath, 'children', _xpathSeg('classification', i)];
          _writeClassification(
            builder,
            cls.children[i],
            'classification',
            cPath,
            curPath,
            secPath,
            accPath,
          );
        }
      });
      builder.element('assignments', nest: () {
        for (int i = 0; i < cls.assignments.length; i++) {
          final a = cls.assignments[i];
          final target = a.vehicleType == InvestmentVehicleType.account
              ? accPath[a.vehicleUuid]
              : secPath[a.vehicleUuid];
          if (target == null) continue;
          final aPath = [...curPath, 'assignments', _xpathSeg('assignment', i)];
          builder.element('assignment', nest: () {
            builder.element('investmentVehicle', attributes: {
              'class': a.vehicleType == InvestmentVehicleType.account ? 'account' : 'security',
              'reference': _relPath([...aPath, 'investmentVehicle'], target),
            });
            _elText(builder, 'weight', a.weight.toString());
            _elText(builder, 'rank', a.rank.toString());
          });
        }
      });
      _elText(builder, 'weight', cls.weight.toString());
      _elText(builder, 'rank', cls.rank.toString());
      if (cls.note != null && cls.note!.isNotEmpty) _elText(builder, 'note', cls.note!);
    });
  }

  static void _appendRawXml(XmlBuilder builder, String rawXml) {
    try {
      final fragment = XmlDocumentFragment.parse(rawXml);
      for (final node in fragment.children) {
        _copyXmlNode(builder, node);
      }
    } catch (_) {
      // Ignore malformed preserved fragment
    }
  }

  static void _copyXmlNode(XmlBuilder builder, XmlNode node) {
    if (node is XmlElement) {
      final attrs = <String, String>{};
      for (final a in node.attributes) {
        attrs[a.name.qualified] = a.value;
      }
      builder.element(node.name.qualified, attributes: attrs, nest: () {
        for (final child in node.children) {
          _copyXmlNode(builder, child);
        }
      });
    } else if (node is XmlText) {
      if (node.value.trim().isNotEmpty) {
        builder.text(node.value);
      }
    }
  }

  static String _xpathSeg(String tag, int zeroBasedIndex) {
    return zeroBasedIndex == 0 ? tag : '$tag[${zeroBasedIndex + 1}]';
  }

  static String _relPath(List<String> fromPath, List<String> toPath) {
    int common = 0;
    while (common < fromPath.length &&
        common < toPath.length &&
        fromPath[common] == toPath[common]) {
      common++;
    }
    final upCount = fromPath.length - common;
    final parts = <String>[
      for (int i = 0; i < upCount; i++) '..',
      ...toPath.sublist(common),
    ];
    return parts.join('/');
  }

  static void _elText(XmlBuilder builder, String name, String value) {
    builder.element(name, nest: value);
  }

  static String? _childText(XmlElement parent, String tag) {
    final el = parent.getElement(tag);
    return el?.innerText;
  }

  static DateTime? _parseDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  static DateTime? _parseDateTime(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return DateTime.parse(raw);
    } catch (_) {
      return _parseDate(raw.split('T').first);
    }
  }

  static String _formatIsoDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String _formatTxDate(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '${_formatIsoDate(dt)}T$h:$min';
  }

  static String _formatIsoDateTimeUtc(DateTime dt) {
    return dt.toUtc().toIso8601String();
  }
}

/// Bounded sink that aborts decompression immediately if output exceeds [maxBytes].
class _BoundedByteSink implements Sink<List<int>> {
  final int maxBytes;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  int _total = 0;

  _BoundedByteSink(this.maxBytes);

  @override
  void add(List<int> data) {
    _total += data.length;
    if (_total > maxBytes) {
      throw const FormatException(
        'Security error: decompressed ZIP payload exceeded 100 MB limit (Zip Bomb blocked).',
      );
    }
    _builder.add(data);
  }

  @override
  void close() {}

  Uint8List toBytes() => _builder.toBytes();
}
