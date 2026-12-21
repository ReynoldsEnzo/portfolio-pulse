part of '../portfolio_xml_codec.dart';

class _XmlDecoder {
  static PortfolioClient decodeXml(String xmlString) {
    final doc = XmlDocument.parse(xmlString);
    final root = doc.rootElement;
    if (root.name.local != 'client') {
      throw FormatException('Expected <client> root element, found <${root.name.local}>');
    }

    final version = int.tryParse(_XmlCodecHelpers._childText(root, 'version') ?? '') ?? 66;
    final baseCurrency = _XmlCodecHelpers._childText(root, 'baseCurrency') ?? 'EUR';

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
        final name = _XmlCodecHelpers._childText(wlEl, 'name') ?? 'Watchlist';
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
          uuid: _XmlCodecHelpers._childText(accEl, 'uuid'),
          name: _XmlCodecHelpers._childText(accEl, 'name') ?? 'Account',
          currencyCode: _XmlCodecHelpers._childText(accEl, 'currencyCode') ?? baseCurrency,
          isRetired: _XmlCodecHelpers._childText(accEl, 'isRetired') == 'true',
          note: _XmlCodecHelpers._childText(accEl, 'note'),
          updatedAt: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(accEl, 'updatedAt')),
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
          uuid: _XmlCodecHelpers._childText(portEl, 'uuid'),
          name: _XmlCodecHelpers._childText(portEl, 'name') ?? 'Portfolio',
          referenceAccountUuid: refAccountUuid,
          isRetired: _XmlCodecHelpers._childText(portEl, 'isRetired') == 'true',
          note: _XmlCodecHelpers._childText(portEl, 'note'),
          updatedAt: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(portEl, 'updatedAt')),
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
            name: _XmlCodecHelpers._childText(planEl, 'name') ?? 'Plan',
            note: _XmlCodecHelpers._childText(planEl, 'note'),
            securityUuid: secUuid,
            portfolioUuid: portUuid,
            accountUuid: accUuid,
            autoGenerate: _XmlCodecHelpers._childText(planEl, 'autoGenerate') == 'true',
            startDate: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(planEl, 'date')) ?? DateTime.now(),
            intervalMonths: int.tryParse(_XmlCodecHelpers._childText(planEl, 'interval') ?? '') ?? 1,
            amountRaw: int.tryParse(_XmlCodecHelpers._childText(planEl, 'amount') ?? '') ?? 0,
            feesRaw: int.tryParse(_XmlCodecHelpers._childText(planEl, 'fees') ?? '') ?? 0,
            taxesRaw: int.tryParse(_XmlCodecHelpers._childText(planEl, 'taxes') ?? '') ?? 0,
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
            id: _XmlCodecHelpers._childText(taxEl, 'id'),
            name: _XmlCodecHelpers._childText(taxEl, 'name') ?? 'Taxonomy',
            source: _XmlCodecHelpers._childText(taxEl, 'source'),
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
          final d = _XmlCodecHelpers._parseDate(rEl.getAttribute('t'));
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
        final date = _XmlCodecHelpers._parseDate(pEl.getAttribute('t'));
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
      final date = _XmlCodecHelpers._parseDate(latestEl.getAttribute('t'));
      final val = int.tryParse(latestEl.getAttribute('v') ?? '');
      if (date != null && val != null) {
        latest = LatestSecurityPrice(
          date: date,
          valueRaw: val,
          highRaw: int.tryParse(_XmlCodecHelpers._childText(latestEl, 'high') ?? '') ?? -1,
          lowRaw: int.tryParse(_XmlCodecHelpers._childText(latestEl, 'low') ?? '') ?? -1,
          volume: int.tryParse(_XmlCodecHelpers._childText(latestEl, 'volume') ?? '') ?? -1,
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
      uuid: _XmlCodecHelpers._childText(secEl, 'uuid'),
      onlineId: _XmlCodecHelpers._childText(secEl, 'onlineId'),
      name: _XmlCodecHelpers._childText(secEl, 'name') ?? 'Unnamed Security',
      currencyCode: _XmlCodecHelpers._childText(secEl, 'currencyCode') ?? 'EUR',
      isin: _XmlCodecHelpers._childText(secEl, 'isin'),
      wkn: _XmlCodecHelpers._childText(secEl, 'wkn'),
      tickerSymbol: _XmlCodecHelpers._childText(secEl, 'tickerSymbol'),
      note: _XmlCodecHelpers._childText(secEl, 'note'),
      feed: _XmlCodecHelpers._childText(secEl, 'feed'),
      feedUrl: _XmlCodecHelpers._childText(secEl, 'feedURL'),
      latestFeed: _XmlCodecHelpers._childText(secEl, 'latestFeed'),
      latestFeedUrl: _XmlCodecHelpers._childText(secEl, 'latestFeedURL'),
      isRetired: _XmlCodecHelpers._childText(secEl, 'isRetired') == 'true',
      prices: prices,
      latest: latest,
      updatedAt: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(secEl, 'updatedAt')),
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
      uuid: _XmlCodecHelpers._childText(txEl, 'uuid'),
      date: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(txEl, 'date')) ?? DateTime.now(),
      currencyCode: _XmlCodecHelpers._childText(txEl, 'currencyCode') ?? defaultCurrency,
      amountRaw: int.tryParse(_XmlCodecHelpers._childText(txEl, 'amount') ?? '') ?? 0,
      sharesRaw: int.tryParse(_XmlCodecHelpers._childText(txEl, 'shares') ?? '') ?? 0,
      type: AccountTransactionTypeExt.fromXml(_XmlCodecHelpers._childText(txEl, 'type') ?? 'DEPOSIT'),
      securityUuid: secUuid,
      note: _XmlCodecHelpers._childText(txEl, 'note'),
      source: _XmlCodecHelpers._childText(txEl, 'source'),
      units: _parseUnits(txEl.getElement('units')),
      updatedAt: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(txEl, 'updatedAt')),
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
      uuid: _XmlCodecHelpers._childText(txEl, 'uuid'),
      date: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(txEl, 'date')) ?? DateTime.now(),
      currencyCode: _XmlCodecHelpers._childText(txEl, 'currencyCode') ?? defaultCurrency,
      amountRaw: int.tryParse(_XmlCodecHelpers._childText(txEl, 'amount') ?? '') ?? 0,
      sharesRaw: int.tryParse(_XmlCodecHelpers._childText(txEl, 'shares') ?? '') ?? 0,
      type: PortfolioTransactionTypeExt.fromXml(_XmlCodecHelpers._childText(txEl, 'type') ?? 'BUY'),
      securityUuid: secUuid,
      note: _XmlCodecHelpers._childText(txEl, 'note'),
      source: _XmlCodecHelpers._childText(txEl, 'source'),
      units: _parseUnits(txEl.getElement('units')),
      updatedAt: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(txEl, 'updatedAt')),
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
      final exchangeRate = double.tryParse(_XmlCodecHelpers._childText(uEl, 'exchangeRate') ?? '');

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
            weight: int.tryParse(_XmlCodecHelpers._childText(aEl, 'weight') ?? '') ?? PpScale.weightFactor,
            rank: int.tryParse(_XmlCodecHelpers._childText(aEl, 'rank') ?? '') ?? 0,
          ),
        );
      }
    }

    return Classification(
      id: _XmlCodecHelpers._childText(el, 'id'),
      name: _XmlCodecHelpers._childText(el, 'name') ?? 'Category',
      colorHex: _XmlCodecHelpers._childText(el, 'color'),
      weight: int.tryParse(_XmlCodecHelpers._childText(el, 'weight') ?? '') ?? 0,
      rank: int.tryParse(_XmlCodecHelpers._childText(el, 'rank') ?? '') ?? 0,
      note: _XmlCodecHelpers._childText(el, 'note'),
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

}
