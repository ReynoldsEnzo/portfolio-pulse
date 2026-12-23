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
      xmlSectionOrder: root.childElements.map((e) => e.name.local).toList(),
    );

    // XStream ID_REFERENCES mode emits numeric `id="..."` starting at `<client id="1">`.
    final isIdRefMode = root.getAttribute('id') != null;

    // Build global ID lookup map for XStream ID_REFERENCES mode (id="42" -> XmlElement)
    final idMap = <String, XmlElement>{};
    for (final node in doc.descendants.whereType<XmlElement>()) {
      final id = node.getAttribute('id');
      if (id != null && id.isNotEmpty) {
        idMap[id] = node;
      }
    }

    // Maps from resolved XmlElement identity -> domain UUIDs & canonical ref tokens
    final securityElementToUuid = <XmlElement, String>{};
    final accountElementToUuid = <XmlElement, String>{};
    final portfolioElementToUuid = <XmlElement, String>{};
    final accountTxElementToUuid = <XmlElement, String>{};
    final portfolioTxElementToUuid = <XmlElement, String>{};
    final elementToRefToken = <XmlElement, String>{root: 'client'};

    // Hold raw preserved child XmlElements on securities & events until ALL known
    // sections are mapped, so cross-section references resolve cleanly.
    final pendingSecPreserved = <(Security, List<XmlElement>)>[];
    final pendingEventPreserved = <(SecurityEvent, List<XmlElement>)>[];

    // 1. Parse Securities (resolving references on <security>, <latest>, and <events>)
    final securitiesEl = root.getElement('securities');
    if (securitiesEl != null) {
      elementToRefToken[securitiesEl] = 'section:securities';
      for (final rawSecEl in securitiesEl.childElements.where((e) => e.name.local == 'security')) {
        final secEl = _resolveXStreamRef(rawSecEl, idMap);
        if (secEl == null) continue;
        final sec = _parseSecurity(
          secEl,
          idMap,
          pendingSecPreserved,
          pendingEventPreserved,
          elementToRefToken,
        );
        client.securities.add(sec);
        securityElementToUuid[secEl] = sec.uuid;
        securityElementToUuid[rawSecEl] = sec.uuid;
        elementToRefToken[secEl] = 'security:${sec.uuid}';
        elementToRefToken[rawSecEl] = 'security:${sec.uuid}';
      }
    }

    // 2. Parse Watchlists
    final watchlistsEl = root.getElement('watchlists');
    if (watchlistsEl != null) {
      elementToRefToken[watchlistsEl] = 'section:watchlists';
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
        final wlIndex = client.watchlists.length;
        client.watchlists.add(Watchlist(name: name, securityUuids: secUuids));
        elementToRefToken[wlEl] = 'watchlist:$wlIndex';
        elementToRefToken[rawWlEl] = 'watchlist:$wlIndex';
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
      elementToRefToken[accountsEl] = 'section:accounts';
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
        elementToRefToken[accEl] = 'account:${acc.uuid}';
        elementToRefToken[rawAccEl] = 'account:${acc.uuid}';

        final txsEl = accEl.getElement('transactions');
        if (txsEl != null) {
          elementToRefToken[txsEl] = 'account-transactions:${acc.uuid}';
          for (final rawTxEl
              in txsEl.childElements.where((e) => e.name.local == 'account-transaction')) {
            final txEl = _resolveXStreamRef(rawTxEl, idMap);
            if (txEl == null) continue;
            final tx =
                _parseAccountTransactionBase(txEl, baseCurrency, securityElementToUuid, idMap);
            acc.transactions.add(tx);
            accountTxElementToUuid[txEl] = tx.uuid;
            accountTxElementToUuid[rawTxEl] = tx.uuid;
            elementToRefToken[txEl] = 'account-transaction:${tx.uuid}';
            elementToRefToken[rawTxEl] = 'account-transaction:${tx.uuid}';
            rawAccountTxs.add((txEl, tx));
          }
        }
      }
    }

    final portfoliosEl = root.getElement('portfolios');
    final rawPortfolioTxs = <(XmlElement, PortfolioTransaction)>[];
    if (portfoliosEl != null) {
      elementToRefToken[portfoliosEl] = 'section:portfolios';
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
        elementToRefToken[portEl] = 'portfolio:${port.uuid}';
        elementToRefToken[rawPortEl] = 'portfolio:${port.uuid}';

        final txsEl = portEl.getElement('transactions');
        if (txsEl != null) {
          elementToRefToken[txsEl] = 'portfolio-transactions:${port.uuid}';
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
              elementToRefToken[txEl] = 'portfolio-transaction:${tx.uuid}';
              elementToRefToken[rawTxEl] = 'portfolio-transaction:${tx.uuid}';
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
      elementToRefToken[plansEl] = 'section:plans';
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

        final planIndex = client.plans.length;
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
        elementToRefToken[planEl] = 'plan:$planIndex';
        elementToRefToken[rawPlanEl] = 'plan:$planIndex';
      }
    }

    // 6. Parse Taxonomies
    final taxonomiesEl = root.getElement('taxonomies');
    if (taxonomiesEl != null) {
      elementToRefToken[taxonomiesEl] = 'section:taxonomies';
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
        final taxId = _XmlCodecHelpers._childText(taxEl, 'id');
        final parsedRoot = _parseClassification(
          rootEl,
          securityElementToUuid,
          accountElementToUuid,
          idMap,
          elementToRefToken,
          taxId,
        );
        final taxonomy = Taxonomy(
          id: taxId,
          name: _XmlCodecHelpers._childText(taxEl, 'name') ?? 'Taxonomy',
          source: _XmlCodecHelpers._childText(taxEl, 'source'),
          dimensions: dims,
          root: parsedRoot,
        );
        client.taxonomies.add(taxonomy);
        elementToRefToken[taxEl] = 'taxonomy:${taxonomy.id}';
        elementToRefToken[rawTaxEl] = 'taxonomy:${taxonomy.id}';
        elementToRefToken[rootEl] = 'classification:${taxonomy.id}:${parsedRoot.id}';
        if (rawRootEl != null) {
          elementToRefToken[rawRootEl] = 'classification:${taxonomy.id}:${parsedRoot.id}';
        }
        if (taxId == null) {
          _reindexClassificationTokens(rootEl, parsedRoot, taxonomy.id, elementToRefToken, idMap);
        }
      }
    }

    // 7. Parse Properties
    final propsEl = root.getElement('properties');
    if (propsEl != null) {
      elementToRefToken[propsEl] = 'section:properties';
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

    // 9. Preserve unknown/desktop sections (<dashboards>, <settings>, etc.) and
    // security/event unknown children with ALL XStream references (both ID_REFERENCES
    // `reference="42"` and relative/absolute XPath references) resolved into stable
    // symbolic tokens so re-encoding never produces dangling references or stale IDs.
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
    final preservedRootElements = <XmlElement>[
      for (final child in root.childElements)
        if (!knownSections.contains(child.name.local)) child,
    ];

    final preservedNodes = <XmlElement>{};
    void collectPreserved(XmlElement el) {
      preservedNodes.add(el);
      for (final d in el.descendants.whereType<XmlElement>()) {
        preservedNodes.add(d);
      }
    }

    for (final el in preservedRootElements) {
      collectPreserved(el);
    }
    for (final (_, list) in pendingSecPreserved) {
      for (final el in list) {
        collectPreserved(el);
      }
    }
    for (final (_, list) in pendingEventPreserved) {
      for (final el in list) {
        collectPreserved(el);
      }
    }

    // Pre-assign stable internal anchors to any preserved element that is targeted
    // by a `reference="..."` attribute anywhere in the preserved subtrees.
    final anchorMap = <XmlElement, String>{};
    int anchorCounter = 0;
    for (final el in preservedNodes) {
      final ref = el.getAttribute('reference');
      if (ref == null || ref.isEmpty) continue;
      final target = _resolveXStreamRef(el, idMap);
      if (target != null &&
          !elementToRefToken.containsKey(target) &&
          preservedNodes.contains(target)) {
        anchorMap.putIfAbsent(target, () => 'a${++anchorCounter}');
      }
    }

    for (final el in preservedRootElements) {
      final serialized = _serializePreservedElement(
        el,
        idMap: idMap,
        isIdRefMode: isIdRefMode,
        elementToRefToken: elementToRefToken,
        anchorMap: anchorMap,
      );
      if (serialized != null) {
        client.preservedSections[el.name.local] = serialized;
      }
    }
    for (final (sec, list) in pendingSecPreserved) {
      for (final el in list) {
        final serialized = _serializePreservedElement(
          el,
          idMap: idMap,
          isIdRefMode: isIdRefMode,
          elementToRefToken: elementToRefToken,
          anchorMap: anchorMap,
        );
        if (serialized != null) {
          sec.preservedChildrenXml.add(serialized);
        }
      }
    }
    for (final (ev, list) in pendingEventPreserved) {
      for (final el in list) {
        final serialized = _serializePreservedElement(
          el,
          idMap: idMap,
          isIdRefMode: isIdRefMode,
          elementToRefToken: elementToRefToken,
          anchorMap: anchorMap,
        );
        if (serialized != null) {
          ev.preservedChildrenXml.add(serialized);
        }
      }
    }

    return client;
  }

  static void _reindexClassificationTokens(
    XmlElement el,
    Classification cls,
    String taxonomyId,
    Map<XmlElement, String> elementToRefToken,
    Map<String, XmlElement> idMap,
  ) {
    elementToRefToken[el] = 'classification:$taxonomyId:${cls.id}';
    final childrenEl = el.getElement('children');
    if (childrenEl == null) return;
    int idx = 0;
    for (final rawCEl in childrenEl.childElements.where((e) => e.name.local == 'classification')) {
      final cEl = _resolveXStreamRef(rawCEl, idMap);
      if (cEl != null && idx < cls.children.length) {
        elementToRefToken[rawCEl] = 'classification:$taxonomyId:${cls.children[idx].id}';
        _reindexClassificationTokens(cEl, cls.children[idx], taxonomyId, elementToRefToken, idMap);
        idx++;
      }
    }
  }

  static String? _serializePreservedElement(
    XmlElement el, {
    required Map<String, XmlElement> idMap,
    required bool isIdRefMode,
    required Map<XmlElement, String> elementToRefToken,
    required Map<XmlElement, String> anchorMap,
  }) {
    final builder = XmlBuilder();
    final emitted = _buildPreservedNode(
      builder,
      el,
      idMap: idMap,
      isIdRefMode: isIdRefMode,
      elementToRefToken: elementToRefToken,
      anchorMap: anchorMap,
      visited: <XmlElement>{},
    );
    if (!emitted) return null;
    return builder.buildDocument().rootElement.toXmlString(pretty: true);
  }

  static bool _buildPreservedNode(
    XmlBuilder builder,
    XmlNode node, {
    required Map<String, XmlElement> idMap,
    required bool isIdRefMode,
    required Map<XmlElement, String> elementToRefToken,
    required Map<XmlElement, String> anchorMap,
    required Set<XmlElement> visited,
  }) {
    if (node is XmlText) {
      if (node.value.trim().isNotEmpty) {
        builder.text(node.value);
        return true;
      }
      return false;
    }
    if (node is! XmlElement) return false;

    final tag = node.name.qualified;
    final ref = node.getAttribute('reference');
    final nodeAnchor = anchorMap[node];

    if (ref != null && ref.isNotEmpty) {
      final target = _resolveXStreamRef(node, idMap);
      if (target == null) {
        // Broken reference in source XML: drop cleanly rather than propagate.
        return false;
      }

      final domainToken = elementToRefToken[target];
      if (domainToken != null) {
        final attrs = _preservedNodeAttrs(node, isIdRefMode: isIdRefMode, stripReference: true);
        attrs[_XmlCodecHelpers._internalRefAttr] = domainToken;
        if (nodeAnchor != null) attrs[_XmlCodecHelpers._internalAnchorAttr] = nodeAnchor;
        builder.element(tag, attributes: attrs);
        return true;
      }

      final targetAnchor = anchorMap[target];
      if (targetAnchor != null) {
        final attrs = _preservedNodeAttrs(node, isIdRefMode: isIdRefMode, stripReference: true);
        attrs[_XmlCodecHelpers._internalRefAttr] = 'anchor:$targetAnchor';
        if (nodeAnchor != null) attrs[_XmlCodecHelpers._internalAnchorAttr] = nodeAnchor;
        builder.element(tag, attributes: attrs);
        return true;
      }

      // Target lives in a known non-domain XML node (e.g. a shared <entry> or <price>):
      // materialize a clean inline copy with cycle protection.
      if (visited.contains(target)) return false;
      final nextVisited = {...visited, target};
      final mergedAttrs = <String, String>{
        ..._preservedNodeAttrs(target, isIdRefMode: isIdRefMode, stripReference: true),
        ..._preservedNodeAttrs(node, isIdRefMode: isIdRefMode, stripReference: true),
      };
      if (nodeAnchor != null) mergedAttrs[_XmlCodecHelpers._internalAnchorAttr] = nodeAnchor;
      builder.element(tag, attributes: mergedAttrs, nest: () {
        for (final child in target.children) {
          _buildPreservedNode(
            builder,
            child,
            idMap: idMap,
            isIdRefMode: isIdRefMode,
            elementToRefToken: elementToRefToken,
            anchorMap: anchorMap,
            visited: nextVisited,
          );
        }
      });
      return true;
    }

    final attrs = _preservedNodeAttrs(node, isIdRefMode: isIdRefMode);
    if (nodeAnchor != null) attrs[_XmlCodecHelpers._internalAnchorAttr] = nodeAnchor;
    builder.element(tag, attributes: attrs, nest: () {
      for (final child in node.children) {
        _buildPreservedNode(
          builder,
          child,
          idMap: idMap,
          isIdRefMode: isIdRefMode,
          elementToRefToken: elementToRefToken,
          anchorMap: anchorMap,
          visited: visited,
        );
      }
    });
    return true;
  }

  static Map<String, String> _preservedNodeAttrs(
    XmlElement el, {
    required bool isIdRefMode,
    bool stripReference = false,
  }) {
    final attrs = <String, String>{};
    for (final a in el.attributes) {
      final name = a.name.qualified;
      if (stripReference && name == 'reference') continue;
      // Strip XStream's numeric ID_REFERENCES `id="42"` attributes when converting
      // to canonical XPATH_RELATIVE_REFERENCES output.
      if (isIdRefMode && name == 'id' && _XmlCodecHelpers._numericIdRegex.hasMatch(a.value)) {
        continue;
      }
      attrs[name] = a.value;
    }
    return attrs;
  }

  static Security _parseSecurity(
    XmlElement secEl,
    Map<String, XmlElement> idMap,
    List<(Security, List<XmlElement>)> pendingSecPreserved,
    List<(SecurityEvent, List<XmlElement>)> pendingEventPreserved,
    Map<XmlElement, String> elementToRefToken,
  ) {
    final prices = <SecurityPrice>[];
    final rawPricesEl = secEl.getElement('prices');
    final pricesEl = rawPricesEl != null ? _resolveXStreamRef(rawPricesEl, idMap) : null;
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

    // Parse <events> into Security.events so splits/notes work in XML AND survive XML <-> Protobuf.
    final events = <SecurityEvent>[];
    final rawEventsEl = secEl.getElement('events');
    final eventsEl = rawEventsEl != null ? _resolveXStreamRef(rawEventsEl, idMap) : null;
    if (eventsEl != null) {
      const knownEventChildren = {'date', 'type', 'details', 'source'};
      for (final rawEvEl in eventsEl.childElements.where((e) => e.name.local == 'event')) {
        final evEl = _resolveXStreamRef(rawEvEl, idMap);
        if (evEl == null) continue;
        final date = _XmlCodecHelpers._parseDate(_XmlCodecHelpers._childText(evEl, 'date')) ??
            _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(evEl, 'date'));
        if (date == null) continue;
        final evPreserved = <XmlElement>[
          for (final c in evEl.childElements)
            if (!knownEventChildren.contains(c.name.local)) c,
        ];
        final ev = SecurityEvent(
          type: _XmlCodecHelpers._childText(evEl, 'type') ?? 'NOTE',
          date: date,
          details: _XmlCodecHelpers._childText(evEl, 'details'),
          source: _XmlCodecHelpers._childText(evEl, 'source'),
          xmlClass: evEl.getAttribute('class') ?? rawEvEl.getAttribute('class'),
        );
        events.add(ev);
        if (evPreserved.isNotEmpty) {
          pendingEventPreserved.add((ev, evPreserved));
        }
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
      'events',
      'updatedAt',
    };
    final rawPreserved = <XmlElement>[
      for (final child in secEl.childElements)
        if (!knownSecChildren.contains(child.name.local)) child,
    ];

    final sec = Security(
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
      events: events,
      updatedAt: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(secEl, 'updatedAt')),
    );

    if (pricesEl != null) elementToRefToken[pricesEl] = 'security-prices:${sec.uuid}';
    if (rawPricesEl != null) elementToRefToken[rawPricesEl] = 'security-prices:${sec.uuid}';
    if (latestEl != null) elementToRefToken[latestEl] = 'security-latest:${sec.uuid}';
    if (rawLatestEl != null) elementToRefToken[rawLatestEl] = 'security-latest:${sec.uuid}';
    if (rawPreserved.isNotEmpty) {
      pendingSecPreserved.add((sec, rawPreserved));
    }

    return sec;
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
    Map<XmlElement, String> elementToRefToken,
    String? taxonomyId,
  ) {
    final children = <Classification>[];
    final childrenEl = el.getElement('children');
    if (childrenEl != null) {
      for (final rawCEl in childrenEl.childElements.where((e) => e.name.local == 'classification')) {
        final cEl = _resolveXStreamRef(rawCEl, idMap);
        if (cEl != null) {
          final parsedChild = _parseClassification(
            cEl,
            securityMap,
            accountMap,
            idMap,
            elementToRefToken,
            taxonomyId,
          );
          children.add(parsedChild);
          if (taxonomyId != null) {
            elementToRefToken[rawCEl] = 'classification:$taxonomyId:${parsedChild.id}';
          }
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

    final cls = Classification(
      id: _XmlCodecHelpers._childText(el, 'id'),
      name: _XmlCodecHelpers._childText(el, 'name') ?? 'Category',
      colorHex: _XmlCodecHelpers._childText(el, 'color'),
      weight: int.tryParse(_XmlCodecHelpers._childText(el, 'weight') ?? '') ?? 0,
      rank: int.tryParse(_XmlCodecHelpers._childText(el, 'rank') ?? '') ?? 0,
      note: _XmlCodecHelpers._childText(el, 'note'),
      children: children,
      assignments: assignments,
    );
    if (taxonomyId != null) {
      elementToRefToken[el] = 'classification:$taxonomyId:${cls.id}';
    }
    return cls;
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
