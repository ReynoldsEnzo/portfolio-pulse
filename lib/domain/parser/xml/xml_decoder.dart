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

    // Hold raw preserved child XmlElements on all entities until ALL known
    // sections are mapped, so cross-section references resolve cleanly.
    final pendingPreserved = <(List<String>, List<XmlElement>)>[];

    // 1. Parse Securities (resolving references on <securities>, <security>, <latest>, and <events>)
    final rawSecuritiesEl = root.getElement('securities');
    final securitiesEl =
        rawSecuritiesEl != null ? _resolveXStreamRef(rawSecuritiesEl, idMap) : null;
    if (securitiesEl != null) {
      final seenSecurityEls = Set<XmlElement>.identity();
      elementToRefToken[securitiesEl] = 'section:securities';
      elementToRefToken[rawSecuritiesEl!] = 'section:securities';
      for (final rawSecEl in securitiesEl.childElements.where((e) => e.name.local == 'security')) {
        final secEl = _resolveXStreamRef(rawSecEl, idMap);
        if (secEl == null) {
          throw FormatException(
            'Unresolved XStream <security> reference '
            '"${rawSecEl.getAttribute('reference')}" in <securities>.',
          );
        }
        if (!seenSecurityEls.add(secEl)) {
          final existingUuid = securityElementToUuid[secEl];
          if (existingUuid != null) {
            securityElementToUuid[rawSecEl] = existingUuid;
            elementToRefToken[rawSecEl] = 'security:$existingUuid';
          }
          continue;
        }
        final sec = _parseSecurity(
          secEl,
          idMap,
          pendingPreserved,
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
    final rawWatchlistsEl = root.getElement('watchlists');
    final watchlistsEl =
        rawWatchlistsEl != null ? _resolveXStreamRef(rawWatchlistsEl, idMap) : null;
    if (watchlistsEl != null) {
      const knownWatchlistChildren = {'name', 'securities'};
      elementToRefToken[watchlistsEl] = 'section:watchlists';
      elementToRefToken[rawWatchlistsEl!] = 'section:watchlists';
      for (final rawWlEl in watchlistsEl.childElements.where((e) => e.name.local == 'watchlist')) {
        final wlEl = _resolveXStreamRef(rawWlEl, idMap);
        if (wlEl == null) continue;
        final name = _XmlCodecHelpers._childText(wlEl, 'name') ?? 'Watchlist';
        final secUuids = <String>[];
        final rawWlSecs = wlEl.getElement('securities');
        final wlSecs = rawWlSecs != null ? _resolveXStreamRef(rawWlSecs, idMap) : null;
        if (wlSecs != null) {
          for (final secRef in wlSecs.childElements.where((e) => e.name.local == 'security')) {
            final resolved = _resolveXStreamRef(secRef, idMap);
            final uuid = resolved != null ? securityElementToUuid[resolved] : null;
            if (uuid != null) secUuids.add(uuid);
          }
        }
        final wl = Watchlist(name: name, securityUuids: secUuids);
        _collectUnknownChildren(
          wlEl,
          knownWatchlistChildren,
          wl.preservedChildrenXml,
          pendingPreserved,
        );
        client.watchlists.add(wl);
        elementToRefToken[wlEl] = 'watchlist:${wl.internalId}';
        elementToRefToken[rawWlEl] = 'watchlist:${wl.internalId}';
      }
    }

    // 3. First pass on Accounts & Portfolios: ALWAYS resolve XStream references on
    // <account>, <account-transaction>, <portfolio>, and <portfolio-transaction>!
    // (In real PP Desktop XML, <accounts> comes before <portfolios>, so BuySell
    // crossEntries serialize <portfolio> inline inside <accounts> and <portfolios>
    // contains `<portfolio reference="../../accounts/.../crossEntry/portfolio"/>`!)
    final rawAccountsEl = root.getElement('accounts');
    final accountsEl = rawAccountsEl != null ? _resolveXStreamRef(rawAccountsEl, idMap) : null;
    final rawAccountTxs = <(XmlElement, AccountTransaction)>[];
    if (accountsEl != null) {
      const knownAccountChildren = {
        'uuid',
        'name',
        'currencyCode',
        'isRetired',
        'note',
        'transactions',
        'updatedAt',
      };
      elementToRefToken[accountsEl] = 'section:accounts';
      elementToRefToken[rawAccountsEl!] = 'section:accounts';
      final seenAccountEls = Set<XmlElement>.identity();
      for (final rawAccEl in accountsEl.childElements.where((e) => e.name.local == 'account')) {
        final accEl = _resolveXStreamRef(rawAccEl, idMap);
        if (accEl == null) {
          throw FormatException(
            'Unresolved XStream <account> reference '
            '"${rawAccEl.getAttribute('reference')}" in <accounts>.',
          );
        }
        if (!seenAccountEls.add(accEl)) {
          final existingUuid = accountElementToUuid[accEl];
          if (existingUuid != null) {
            accountElementToUuid[rawAccEl] = existingUuid;
            elementToRefToken[rawAccEl] = 'account:$existingUuid';
          }
          continue;
        }
        final acc = Account(
          uuid: _XmlCodecHelpers._childText(accEl, 'uuid'),
          name: _XmlCodecHelpers._childText(accEl, 'name') ?? 'Account',
          currencyCode: _XmlCodecHelpers._childText(accEl, 'currencyCode') ?? baseCurrency,
          isRetired: _XmlCodecHelpers._childText(accEl, 'isRetired') == 'true',
          note: _XmlCodecHelpers._childText(accEl, 'note'),
          updatedAt: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(accEl, 'updatedAt')),
        );
        _collectUnknownChildren(
          accEl,
          knownAccountChildren,
          acc.preservedChildrenXml,
          pendingPreserved,
        );
        client.accounts.add(acc);
        accountElementToUuid[accEl] = acc.uuid;
        accountElementToUuid[rawAccEl] = acc.uuid;
        elementToRefToken[accEl] = 'account:${acc.uuid}';
        elementToRefToken[rawAccEl] = 'account:${acc.uuid}';

        final rawTxsEl = accEl.getElement('transactions');
        final txsEl = rawTxsEl != null ? _resolveXStreamRef(rawTxsEl, idMap) : null;
        if (txsEl != null) {
          elementToRefToken[txsEl] = 'account-transactions:${acc.uuid}';
          elementToRefToken[rawTxsEl!] = 'account-transactions:${acc.uuid}';
          for (final rawTxEl
              in txsEl.childElements.where((e) => e.name.local == 'account-transaction')) {
            final txEl = _resolveXStreamRef(rawTxEl, idMap);
            if (txEl == null) {
              throw FormatException(
                'Unresolved XStream <account-transaction> reference '
                '"${rawTxEl.getAttribute('reference')}" in account "${acc.name}" (${acc.uuid}).',
              );
            }
            final tx = _parseAccountTransactionBase(
              txEl,
              baseCurrency,
              securityElementToUuid,
              idMap,
              pendingPreserved,
            );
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

    final rawPortfoliosEl = root.getElement('portfolios');
    final portfoliosEl =
        rawPortfoliosEl != null ? _resolveXStreamRef(rawPortfoliosEl, idMap) : null;
    final rawPortfolioTxs = <(XmlElement, PortfolioTransaction)>[];
    if (portfoliosEl != null) {
      const knownPortfolioChildren = {
        'uuid',
        'name',
        'referenceAccount',
        'isRetired',
        'note',
        'transactions',
        'updatedAt',
      };
      elementToRefToken[portfoliosEl] = 'section:portfolios';
      elementToRefToken[rawPortfoliosEl!] = 'section:portfolios';
      final seenPortfolioEls = Set<XmlElement>.identity();
      for (final rawPortEl
          in portfoliosEl.childElements.where((e) => e.name.local == 'portfolio')) {
        final portEl = _resolveXStreamRef(rawPortEl, idMap);
        if (portEl == null) {
          throw FormatException(
            'Unresolved XStream <portfolio> reference '
            '"${rawPortEl.getAttribute('reference')}" in <portfolios>.',
          );
        }
        if (!seenPortfolioEls.add(portEl)) {
          final existingUuid = portfolioElementToUuid[portEl];
          if (existingUuid != null) {
            portfolioElementToUuid[rawPortEl] = existingUuid;
            elementToRefToken[rawPortEl] = 'portfolio:$existingUuid';
          }
          continue;
        }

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
        _collectUnknownChildren(
          portEl,
          knownPortfolioChildren,
          port.preservedChildrenXml,
          pendingPreserved,
        );
        client.portfolios.add(port);
        portfolioElementToUuid[portEl] = port.uuid;
        portfolioElementToUuid[rawPortEl] = port.uuid;
        elementToRefToken[portEl] = 'portfolio:${port.uuid}';
        elementToRefToken[rawPortEl] = 'portfolio:${port.uuid}';

        final rawTxsEl = portEl.getElement('transactions');
        final txsEl = rawTxsEl != null ? _resolveXStreamRef(rawTxsEl, idMap) : null;
        if (txsEl != null) {
          elementToRefToken[txsEl] = 'portfolio-transactions:${port.uuid}';
          elementToRefToken[rawTxsEl!] = 'portfolio-transactions:${port.uuid}';
          for (final rawTxEl
              in txsEl.childElements.where((e) => e.name.local == 'portfolio-transaction')) {
            final txEl = _resolveXStreamRef(rawTxEl, idMap);
            if (txEl == null) {
              throw FormatException(
                'Unresolved XStream <portfolio-transaction> reference '
                '"${rawTxEl.getAttribute('reference')}" in portfolio "${port.name}" (${port.uuid}).',
              );
            }
            final tx = _parsePortfolioTransactionBase(
              txEl,
              baseCurrency,
              securityElementToUuid,
              idMap,
              pendingPreserved,
              portfolioName: port.name,
            );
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
          pendingPreserved,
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
          pendingPreserved,
        );
      }
    }

    // 5. Parse Investment Plans
    final rawPlansEl = root.getElement('plans');
    final plansEl = rawPlansEl != null ? _resolveXStreamRef(rawPlansEl, idMap) : null;
    if (plansEl != null) {
      const knownPlanChildren = {
        'name',
        'note',
        'security',
        'portfolio',
        'account',
        'autoGenerate',
        'date',
        'interval',
        'amount',
        'fees',
        'taxes',
        'transactions',
      };
      elementToRefToken[plansEl] = 'section:plans';
      elementToRefToken[rawPlansEl!] = 'section:plans';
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
        final rawTxsEl = planEl.getElement('transactions');
        final txsEl = rawTxsEl != null ? _resolveXStreamRef(rawTxsEl, idMap) : null;
        if (txsEl != null) {
          for (final refEl in txsEl.childElements) {
            final resolved = _resolveXStreamRef(refEl, idMap);
            if (resolved != null) {
              final id = portfolioTxElementToUuid[resolved] ?? accountTxElementToUuid[resolved];
              if (id != null) txUuids.add(id);
            }
          }
        }

        final rawPlanDate = _XmlCodecHelpers._childText(planEl, 'date');
        final parsedPlanDate = _XmlCodecHelpers._parseDateTime(rawPlanDate);
        if (rawPlanDate != null && rawPlanDate.trim().isNotEmpty && parsedPlanDate == null) {
          throw FormatException('Investment plan has unparseable <date> "$rawPlanDate".');
        }
        final plan = InvestmentPlan(
          name: _XmlCodecHelpers._childText(planEl, 'name') ?? 'Plan',
          note: _XmlCodecHelpers._childText(planEl, 'note'),
          securityUuid: secUuid,
          portfolioUuid: portUuid,
          accountUuid: accUuid,
          autoGenerate: _XmlCodecHelpers._childText(planEl, 'autoGenerate') == 'true',
          startDate: parsedPlanDate ?? DateTime.now(),
          intervalMonths: _parseXmlInt(
            _XmlCodecHelpers._childText(planEl, 'interval'),
            'Investment plan <interval>',
            defaultIfMissing: 1,
          ),
          amountRaw: _parseXmlInt(
            _XmlCodecHelpers._childText(planEl, 'amount'),
            'Investment plan <amount>',
          ),
          feesRaw: _parseXmlInt(
            _XmlCodecHelpers._childText(planEl, 'fees'),
            'Investment plan <fees>',
          ),
          taxesRaw: _parseXmlInt(
            _XmlCodecHelpers._childText(planEl, 'taxes'),
            'Investment plan <taxes>',
          ),
          transactionUuids: txUuids,
        );
        _collectUnknownChildren(
          planEl,
          knownPlanChildren,
          plan.preservedChildrenXml,
          pendingPreserved,
        );
        client.plans.add(plan);
        elementToRefToken[planEl] = 'plan:${plan.internalId}';
        elementToRefToken[rawPlanEl] = 'plan:${plan.internalId}';
      }
    }

    // 6. Parse Taxonomies
    final rawTaxonomiesEl = root.getElement('taxonomies');
    final taxonomiesEl =
        rawTaxonomiesEl != null ? _resolveXStreamRef(rawTaxonomiesEl, idMap) : null;
    if (taxonomiesEl != null) {
      const knownTaxonomyChildren = {'id', 'name', 'source', 'dimensions', 'root'};
      final remainingClassificationBudget = [_XmlCodecHelpers._maxClassificationNodes];
      elementToRefToken[taxonomiesEl] = 'section:taxonomies';
      elementToRefToken[rawTaxonomiesEl!] = 'section:taxonomies';
      for (final rawTaxEl in taxonomiesEl.childElements.where((e) => e.name.local == 'taxonomy')) {
        final taxEl = _resolveXStreamRef(rawTaxEl, idMap);
        if (taxEl == null) continue;
        final rawRootEl = taxEl.getElement('root');
        final rootEl = rawRootEl != null ? _resolveXStreamRef(rawRootEl, idMap) : null;
        if (rootEl == null) continue;
        final dims = <String>[];
        final rawDimsEl = taxEl.getElement('dimensions');
        final dimsEl = rawDimsEl != null ? _resolveXStreamRef(rawDimsEl, idMap) : null;
        if (dimsEl != null) {
          for (final rawS in dimsEl.childElements.where((e) => e.name.local == 'string')) {
            final s = _resolveXStreamRef(rawS, idMap);
            if (s != null) dims.add(s.innerText);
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
          pendingPreserved,
          <XmlElement>{},
          remainingClassificationBudget,
        );
        final taxonomy = Taxonomy(
          id: taxId,
          name: _XmlCodecHelpers._childText(taxEl, 'name') ?? 'Taxonomy',
          source: _XmlCodecHelpers._childText(taxEl, 'source'),
          dimensions: dims,
          root: parsedRoot,
        );
        _collectUnknownChildren(
          taxEl,
          knownTaxonomyChildren,
          taxonomy.preservedChildrenXml,
          pendingPreserved,
        );
        client.taxonomies.add(taxonomy);
        elementToRefToken[taxEl] = 'taxonomy:${taxonomy.id}';
        elementToRefToken[rawTaxEl] = 'taxonomy:${taxonomy.id}';
        elementToRefToken[rootEl] = 'classification:${taxonomy.id}:${parsedRoot.id}';
        if (rawRootEl != null) {
          elementToRefToken[rawRootEl] = 'classification:${taxonomy.id}:${parsedRoot.id}';
        }
        if (taxId == null) {
          _reindexClassificationTokens(
            rootEl,
            parsedRoot,
            taxonomy.id,
            elementToRefToken,
            idMap,
            <XmlElement>{},
          );
        }
      }
    }

    // 7. Parse Properties
    final rawPropsEl = root.getElement('properties');
    final propsEl = rawPropsEl != null ? _resolveXStreamRef(rawPropsEl, idMap) : null;
    if (propsEl != null) {
      elementToRefToken[propsEl] = 'section:properties';
      elementToRefToken[rawPropsEl!] = 'section:properties';
      for (final rawEntryEl in propsEl.childElements.where((e) => e.name.local == 'entry')) {
        final entryEl = _resolveXStreamRef(rawEntryEl, idMap);
        if (entryEl == null) continue;
        final strings = entryEl.childElements
            .where((e) => e.name.local == 'string')
            .map((s) => _resolveXStreamRef(s, idMap))
            .whereType<XmlElement>()
            .toList();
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
        if (map.isNotEmpty) client.setExchangeRateSeries(pair, map);
      }
    }

    // 9. Preserve unknown/desktop sections (<dashboards>, <settings>, etc.) and
    // entity unknown children with ALL XStream references (both ID_REFERENCES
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
    for (final (_, list) in pendingPreserved) {
      for (final el in list) {
        collectPreserved(el);
      }
    }

    // Pre-assign stable internal anchors to any preserved element that is targeted
    // by a `reference="..."` attribute anywhere in the preserved subtrees, and mark
    // any referenced non-domain target so it is materialized at most once (blocks
    // Billion Laughs / exponential DAG expansion attacks).
    final anchorMap = <XmlElement, String>{};
    final nonDomainAnchoredTargets = <XmlElement>{};
    int anchorCounter = 0;
    final scanQueue = <XmlElement>[...preservedNodes];
    final scannedForAnchors = <XmlElement>{...preservedNodes};
    for (int i = 0; i < scanQueue.length; i++) {
      final el = scanQueue[i];
      final ref = el.getAttribute('reference');
      if (ref == null || ref.isEmpty) continue;
      final target = _resolveXStreamRef(el, idMap);
      if (target == null) continue;
      if (!elementToRefToken.containsKey(target)) {
        if (preservedNodes.contains(target)) {
          anchorMap.putIfAbsent(target, () => 'a${++anchorCounter}');
        } else {
          nonDomainAnchoredTargets.add(target);
          if (scannedForAnchors.add(target)) {
            scanQueue.add(target);
          }
          for (final d in target.descendants.whereType<XmlElement>()) {
            if (scannedForAnchors.add(d)) {
              scanQueue.add(d);
            }
          }
        }
      }
    }

    final buildState = _PreservedBuildState(
      anchorCounter: anchorCounter,
      remainingNodes: _XmlCodecHelpers._maxPreservedNodes,
    );

    for (final el in preservedRootElements) {
      final serialized = _serializePreservedElement(
        el,
        idMap: idMap,
        isIdRefMode: isIdRefMode,
        elementToRefToken: elementToRefToken,
        anchorMap: anchorMap,
        nonDomainAnchoredTargets: nonDomainAnchoredTargets,
        buildState: buildState,
      );
      if (serialized != null) {
        client.preservedSections[el.name.local] = serialized;
      }
    }
    for (final (targetList, elements) in pendingPreserved) {
      for (final el in elements) {
        final serialized = _serializePreservedElement(
          el,
          idMap: idMap,
          isIdRefMode: isIdRefMode,
          elementToRefToken: elementToRefToken,
          anchorMap: anchorMap,
          nonDomainAnchoredTargets: nonDomainAnchoredTargets,
          buildState: buildState,
        );
        if (serialized != null) {
          targetList.add(serialized);
        }
      }
    }

    return client;
  }

  static void _collectUnknownChildren(
    XmlElement el,
    Set<String> knownChildren,
    List<String> target,
    List<(List<String>, List<XmlElement>)> pendingPreserved,
  ) {
    final unknown = <XmlElement>[
      for (final child in el.childElements)
        if (!knownChildren.contains(child.name.local)) child,
    ];
    if (unknown.isNotEmpty) {
      pendingPreserved.add((target, unknown));
    }
  }

  static int _parseXmlInt(
    String? raw,
    String fieldDescription, {
    int defaultIfMissing = 0,
    bool required = false,
  }) {
    if (raw == null || raw.trim().isEmpty) {
      if (required) {
        throw FormatException('$fieldDescription is missing required integer value.');
      }
      return defaultIfMissing;
    }
    final parsed = int.tryParse(raw.trim());
    if (parsed == null) {
      throw FormatException('$fieldDescription has unparseable integer value "$raw".');
    }
    return parsed;
  }

  static void _reindexClassificationTokens(
    XmlElement el,
    Classification cls,
    String taxonomyId,
    Map<XmlElement, String> elementToRefToken,
    Map<String, XmlElement> idMap, [
    Set<XmlElement>? visitedElements,
    int depth = 0,
  ]) {
    if (depth > _XmlCodecHelpers._maxXmlRecursionDepth) {
      throw const FormatException('Classification hierarchy exceeds maximum recursion depth.');
    }
    final seen = visitedElements ?? <XmlElement>{};
    if (!seen.add(el)) return;
    elementToRefToken[el] = 'classification:$taxonomyId:${cls.id}';
    final rawChildrenEl = el.getElement('children');
    final childrenEl = rawChildrenEl != null ? _resolveXStreamRef(rawChildrenEl, idMap) : null;
    if (childrenEl == null) return;
    int idx = 0;
    for (final rawCEl in childrenEl.childElements.where((e) => e.name.local == 'classification')) {
      final cEl = _resolveXStreamRef(rawCEl, idMap);
      if (cEl != null && !seen.contains(cEl) && idx < cls.children.length) {
        elementToRefToken[rawCEl] = 'classification:$taxonomyId:${cls.children[idx].id}';
        _reindexClassificationTokens(
          cEl,
          cls.children[idx],
          taxonomyId,
          elementToRefToken,
          idMap,
          seen,
          depth + 1,
        );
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
    required Set<XmlElement> nonDomainAnchoredTargets,
    required _PreservedBuildState buildState,
  }) {
    final builder = XmlBuilder();
    final emitted = _buildPreservedNode(
      builder,
      el,
      idMap: idMap,
      isIdRefMode: isIdRefMode,
      elementToRefToken: elementToRefToken,
      anchorMap: anchorMap,
      nonDomainAnchoredTargets: nonDomainAnchoredTargets,
      buildState: buildState,
      visited: <XmlElement>{},
    );
    if (!emitted) return null;
    return builder.buildDocument().rootElement.toXmlString(
          pretty: true,
          preserveWhitespace: _XmlCodecHelpers._preserveLeafWhitespace,
        );
  }

  static bool _buildPreservedNode(
    XmlBuilder builder,
    XmlNode node, {
    required Map<String, XmlElement> idMap,
    required bool isIdRefMode,
    required Map<XmlElement, String> elementToRefToken,
    required Map<XmlElement, String> anchorMap,
    required Set<XmlElement> nonDomainAnchoredTargets,
    required _PreservedBuildState buildState,
    required Set<XmlElement> visited,
    bool preserveWhitespaceOnlyText = false,
    int depth = 0,
  }) {
    if (depth > _XmlCodecHelpers._maxXmlRecursionDepth) {
      throw const FormatException('Preserved XML exceeds maximum recursion depth.');
    }
    if (node is XmlCDATA) {
      builder.cdata(node.value);
      return true;
    }
    if (node is XmlText) {
      if (node.value.isNotEmpty && (preserveWhitespaceOnlyText || node.value.trim().isNotEmpty)) {
        builder.text(node.value);
        return true;
      }
      return false;
    }
    if (node is! XmlElement) return false;
    if (--buildState.remainingNodes < 0) {
      throw const FormatException(
        'Preserved XML exceeds maximum node expansion limit (possible DoS / Billion Laughs).',
      );
    }

    final tag = node.name.qualified;
    final ref = node.getAttribute('reference');
    final nodeAnchor = anchorMap[node];

    if (ref != null && ref.isNotEmpty) {
      final target = _resolveXStreamRef(node, idMap);
      if (target == null) {
        throw FormatException(
          'Unresolved XStream <$tag> reference "$ref" in preserved XML.',
        );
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

      // If this non-domain target was already materialized once elsewhere in preserved XML,
      // emit a symbolic anchor reference instead of re-expanding its subtree (prevents
      // exponential DAG / Billion Laughs expansion).
      final existingNonDomainAnchor = buildState.emittedNonDomainAnchors[target];
      if (existingNonDomainAnchor != null) {
        final attrs = _preservedNodeAttrs(node, isIdRefMode: isIdRefMode, stripReference: true);
        attrs[_XmlCodecHelpers._internalRefAttr] = 'anchor:$existingNonDomainAnchor';
        if (nodeAnchor != null) attrs[_XmlCodecHelpers._internalAnchorAttr] = nodeAnchor;
        builder.element(tag, attributes: attrs);
        return true;
      }

      // Target lives in a known non-domain XML node (e.g. a shared <entry> or <price>):
      // materialize a clean inline copy with cycle protection and anchor-once deduplication.
      if (visited.contains(target)) return false;
      final nextVisited = {...visited, target};
      final mergedAttrs = <String, String>{
        ..._preservedNodeAttrs(target, isIdRefMode: isIdRefMode, stripReference: true),
        ..._preservedNodeAttrs(node, isIdRefMode: isIdRefMode, stripReference: true),
      };
      if (nonDomainAnchoredTargets.contains(target)) {
        final effectiveAnchor = nodeAnchor ?? 'a${++buildState.anchorCounter}';
        buildState.emittedNonDomainAnchors[target] = effectiveAnchor;
        mergedAttrs[_XmlCodecHelpers._internalAnchorAttr] = effectiveAnchor;
      } else if (nodeAnchor != null) {
        mergedAttrs[_XmlCodecHelpers._internalAnchorAttr] = nodeAnchor;
      }
      final isLeafTarget = target.childElements.isEmpty;
      builder.element(tag, attributes: mergedAttrs, nest: () {
        for (final child in target.children) {
          _buildPreservedNode(
            builder,
            child,
            idMap: idMap,
            isIdRefMode: isIdRefMode,
            elementToRefToken: elementToRefToken,
            anchorMap: anchorMap,
            nonDomainAnchoredTargets: nonDomainAnchoredTargets,
            buildState: buildState,
            visited: nextVisited,
            preserveWhitespaceOnlyText: isLeafTarget,
            depth: depth + 1,
          );
        }
      });
      return true;
    }

    // If a domain object was materialized inline inside a preserved section (e.g.
    // <dashboards> before <securities> in non-standard section order), replace it
    // with its symbolic `_pp_xstream_ref` so edits stay live and round-trips remain
    // idempotent without duplicating the domain object.
    final inlineDomainToken = elementToRefToken[node];
    if (inlineDomainToken != null) {
      final attrs = _preservedNodeAttrs(node, isIdRefMode: isIdRefMode, stripReference: true);
      attrs[_XmlCodecHelpers._internalRefAttr] = inlineDomainToken;
      if (nodeAnchor != null) attrs[_XmlCodecHelpers._internalAnchorAttr] = nodeAnchor;
      builder.element(tag, attributes: attrs);
      return true;
    }

    // Deduplicate non-domain elements that are both direct children and referenced targets
    // (defeats direct-child + 1-ref binary DAG Billion Laughs payloads).
    if (nonDomainAnchoredTargets.contains(node)) {
      final existingNonDomainAnchor = buildState.emittedNonDomainAnchors[node];
      if (existingNonDomainAnchor != null) {
        final attrs = _preservedNodeAttrs(node, isIdRefMode: isIdRefMode, stripReference: true);
        attrs[_XmlCodecHelpers._internalRefAttr] = 'anchor:$existingNonDomainAnchor';
        if (nodeAnchor != null) attrs[_XmlCodecHelpers._internalAnchorAttr] = nodeAnchor;
        builder.element(tag, attributes: attrs);
        return true;
      }
    }

    final attrs = _preservedNodeAttrs(node, isIdRefMode: isIdRefMode);
    if (nonDomainAnchoredTargets.contains(node)) {
      final effectiveAnchor = nodeAnchor ?? 'a${++buildState.anchorCounter}';
      buildState.emittedNonDomainAnchors[node] = effectiveAnchor;
      attrs[_XmlCodecHelpers._internalAnchorAttr] = effectiveAnchor;
    } else if (nodeAnchor != null) {
      attrs[_XmlCodecHelpers._internalAnchorAttr] = nodeAnchor;
    }
    final isLeaf = node.childElements.isEmpty;
    builder.element(tag, attributes: attrs, nest: () {
      for (final child in node.children) {
        _buildPreservedNode(
          builder,
          child,
          idMap: idMap,
          isIdRefMode: isIdRefMode,
          elementToRefToken: elementToRefToken,
          anchorMap: anchorMap,
          nonDomainAnchoredTargets: nonDomainAnchoredTargets,
          buildState: buildState,
          visited: visited,
          preserveWhitespaceOnlyText: isLeaf,
          depth: depth + 1,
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
    List<(List<String>, List<XmlElement>)> pendingPreserved,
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
      final deduped = Security.sortAndDeduplicatePrices(prices);
      prices
        ..clear()
        ..addAll(deduped);
    }

    LatestSecurityPrice? latest;
    final rawLatestEl = secEl.getElement('latest');
    final latestEl = rawLatestEl != null ? _resolveXStreamRef(rawLatestEl, idMap) : null;
    if (latestEl != null) {
      const knownLatestChildren = {'high', 'low', 'volume'};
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
        _collectUnknownChildren(
          latestEl,
          knownLatestChildren,
          latest.preservedChildrenXml,
          pendingPreserved,
        );
      }
    }

    // Parse <events> into Security.events (including <event> and XStream-aliased
    // <dividendEvent> / subclass tags) so splits, notes, and dividend events
    // work in XML AND survive XML round-trips losslessly.
    final events = <SecurityEvent>[];
    final rawEventsEl = secEl.getElement('events');
    final eventsEl = rawEventsEl != null ? _resolveXStreamRef(rawEventsEl, idMap) : null;
    if (eventsEl != null) {
      const knownEventChildren = {'date', 'type', 'details', 'source'};
      for (final rawEvEl in eventsEl.childElements) {
        final evEl = _resolveXStreamRef(rawEvEl, idMap);
        if (evEl == null) continue;
        final tagName = rawEvEl.name.local;
        final date = _XmlCodecHelpers._parseDate(_XmlCodecHelpers._childText(evEl, 'date')) ??
            _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(evEl, 'date'));
        if (date == null) continue;
        final defaultType = tagName == 'dividendEvent' ? 'DIVIDEND_PAYMENT' : 'NOTE';
        final ev = SecurityEvent(
          type: _XmlCodecHelpers._childText(evEl, 'type') ?? defaultType,
          date: date,
          details: _XmlCodecHelpers._childText(evEl, 'details'),
          source: _XmlCodecHelpers._childText(evEl, 'source'),
          xmlTagName: tagName,
          xmlClass: evEl.getAttribute('class') ?? rawEvEl.getAttribute('class'),
        );
        events.add(ev);
        _collectUnknownChildren(
          evEl,
          knownEventChildren,
          ev.preservedChildrenXml,
          pendingPreserved,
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
      'events',
      'updatedAt',
    };

    final sec = Security(
      uuid: _XmlCodecHelpers._childText(secEl, 'uuid'),
      onlineId: _XmlCodecHelpers._childText(secEl, 'onlineId'),
      name: _XmlCodecHelpers._childText(secEl, 'name') ?? 'Unnamed Security',
      currencyCode: _XmlCodecHelpers._childText(secEl, 'currencyCode') ?? '',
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
    _collectUnknownChildren(
      secEl,
      knownSecChildren,
      sec.preservedChildrenXml,
      pendingPreserved,
    );

    return sec;
  }

  static AccountTransaction _parseAccountTransactionBase(
    XmlElement txEl,
    String defaultCurrency,
    Map<XmlElement, String> securityElementToUuid,
    Map<String, XmlElement> idMap,
    List<(List<String>, List<XmlElement>)> pendingPreserved,
  ) {
    const knownAccountTxChildren = {
      'uuid',
      'date',
      'currencyCode',
      'amount',
      'security',
      'crossEntry',
      'shares',
      'note',
      'source',
      'units',
      'updatedAt',
      'type',
    };
    final txUuid = _XmlCodecHelpers._childText(txEl, 'uuid');
    String? secUuid;
    final secEl = txEl.getElement('security');
    if (secEl != null) {
      final resolved = _resolveXStreamRef(secEl, idMap);
      secUuid = resolved != null ? securityElementToUuid[resolved] : null;
      if (secUuid == null) {
        final refAttr = secEl.getAttribute('reference');
        throw FormatException(
          'Account transaction ${txUuid ?? '(missing uuid)'} references an unresolvable <security>'
          '${refAttr != null ? ' (reference="$refAttr")' : ''}.',
        );
      }
    }

    final rawTxDate = _XmlCodecHelpers._childText(txEl, 'date');
    final parsedTxDate = _XmlCodecHelpers._parseDateTime(rawTxDate);
    if (rawTxDate != null && rawTxDate.trim().isNotEmpty && parsedTxDate == null) {
      throw FormatException(
        'Account transaction ${txUuid ?? '(missing uuid)'} has unparseable <date> "$rawTxDate".',
      );
    }

    final rawType = _XmlCodecHelpers._childText(txEl, 'type');
    if (rawType == null || rawType.trim().isEmpty) {
      throw FormatException(
        'Account transaction ${txUuid ?? '(missing uuid)'} is missing required <type> element.',
      );
    }

    final tx = AccountTransaction(
      uuid: txUuid,
      date: parsedTxDate ?? DateTime.now(),
      currencyCode: _XmlCodecHelpers._childText(txEl, 'currencyCode') ?? defaultCurrency,
      amountRaw: _parseXmlInt(
        _XmlCodecHelpers._childText(txEl, 'amount'),
        'Account transaction ${txUuid ?? '(missing uuid)'} <amount>',
      ),
      sharesRaw: _parseXmlInt(
        _XmlCodecHelpers._childText(txEl, 'shares'),
        'Account transaction ${txUuid ?? '(missing uuid)'} <shares>',
      ),
      type: AccountTransactionTypeExt.fromXml(rawType),
      securityUuid: secUuid,
      note: _XmlCodecHelpers._childText(txEl, 'note'),
      source: _XmlCodecHelpers._childText(txEl, 'source'),
      units: _parseUnits(txEl.getElement('units'), idMap, pendingPreserved),
      updatedAt: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(txEl, 'updatedAt')),
    );
    _collectUnknownChildren(
      txEl,
      knownAccountTxChildren,
      tx.preservedChildrenXml,
      pendingPreserved,
    );
    return tx;
  }

  static PortfolioTransaction _parsePortfolioTransactionBase(
    XmlElement txEl,
    String defaultCurrency,
    Map<XmlElement, String> securityElementToUuid,
    Map<String, XmlElement> idMap,
    List<(List<String>, List<XmlElement>)> pendingPreserved, {
    String? portfolioName,
  }) {
    const knownPortfolioTxChildren = {
      'uuid',
      'date',
      'currencyCode',
      'amount',
      'security',
      'crossEntry',
      'shares',
      'note',
      'source',
      'units',
      'updatedAt',
      'type',
    };
    final txUuid = _XmlCodecHelpers._childText(txEl, 'uuid');
    final secEl = txEl.getElement('security');
    if (secEl == null) {
      throw FormatException(
        'Portfolio transaction ${txUuid ?? '(missing uuid)'}'
        '${portfolioName != null ? ' in portfolio "$portfolioName"' : ''}'
        ' is missing required <security> element.',
      );
    }
    final resolved = _resolveXStreamRef(secEl, idMap);
    final secUuid = resolved != null ? securityElementToUuid[resolved] : null;
    if (secUuid == null) {
      final refAttr = secEl.getAttribute('reference');
      throw FormatException(
        'Portfolio transaction ${txUuid ?? '(missing uuid)'}'
        '${portfolioName != null ? ' in portfolio "$portfolioName"' : ''}'
        ' references an unresolvable <security>'
        '${refAttr != null ? ' (reference="$refAttr")' : ''}.',
      );
    }

    final rawTxDate = _XmlCodecHelpers._childText(txEl, 'date');
    final parsedTxDate = _XmlCodecHelpers._parseDateTime(rawTxDate);
    if (rawTxDate != null && rawTxDate.trim().isNotEmpty && parsedTxDate == null) {
      throw FormatException(
        'Portfolio transaction ${txUuid ?? '(missing uuid)'}'
        '${portfolioName != null ? ' in portfolio "$portfolioName"' : ''}'
        ' has unparseable <date> "$rawTxDate".',
      );
    }

    final rawType = _XmlCodecHelpers._childText(txEl, 'type');
    if (rawType == null || rawType.trim().isEmpty) {
      throw FormatException(
        'Portfolio transaction ${txUuid ?? '(missing uuid)'}'
        '${portfolioName != null ? ' in portfolio "$portfolioName"' : ''}'
        ' is missing required <type> element.',
      );
    }

    final tx = PortfolioTransaction(
      uuid: txUuid,
      date: parsedTxDate ?? DateTime.now(),
      currencyCode: _XmlCodecHelpers._childText(txEl, 'currencyCode') ?? defaultCurrency,
      amountRaw: _parseXmlInt(
        _XmlCodecHelpers._childText(txEl, 'amount'),
        'Portfolio transaction ${txUuid ?? '(missing uuid)'} <amount>',
      ),
      sharesRaw: _parseXmlInt(
        _XmlCodecHelpers._childText(txEl, 'shares'),
        'Portfolio transaction ${txUuid ?? '(missing uuid)'} <shares>',
      ),
      type: PortfolioTransactionTypeExt.fromXml(rawType),
      securityUuid: secUuid,
      note: _XmlCodecHelpers._childText(txEl, 'note'),
      source: _XmlCodecHelpers._childText(txEl, 'source'),
      units: _parseUnits(txEl.getElement('units'), idMap, pendingPreserved),
      updatedAt: _XmlCodecHelpers._parseDateTime(_XmlCodecHelpers._childText(txEl, 'updatedAt')),
    );
    _collectUnknownChildren(
      txEl,
      knownPortfolioTxChildren,
      tx.preservedChildrenXml,
      pendingPreserved,
    );
    return tx;
  }

  static List<TransactionUnit> _parseUnits(
    XmlElement? rawUnitsEl,
    Map<String, XmlElement> idMap,
    List<(List<String>, List<XmlElement>)> pendingPreserved,
  ) {
    if (rawUnitsEl == null) return [];
    final unitsEl = _resolveXStreamRef(rawUnitsEl, idMap);
    if (unitsEl == null) return [];
    const knownUnitChildren = {'amount', 'forex', 'exchangeRate'};
    final result = <TransactionUnit>[];
    for (final rawUEl in unitsEl.childElements.where((e) => e.name.local == 'unit')) {
      final uEl = _resolveXStreamRef(rawUEl, idMap);
      if (uEl == null) continue;
      final rawUnitType = uEl.getAttribute('type');
      if (rawUnitType == null || rawUnitType.trim().isEmpty) {
        throw const FormatException('Transaction <unit> is missing required type attribute.');
      }
      final type = TransactionUnit.fromXmlType(rawUnitType);
      final rawAmountEl = uEl.getElement('amount');
      if (rawAmountEl == null) continue;
      final amountEl = _resolveXStreamRef(rawAmountEl, idMap);
      if (amountEl == null) {
        throw FormatException(
          'Unresolved XStream <amount> reference "${rawAmountEl.getAttribute('reference')}" in <unit>.',
        );
      }
      final currency = amountEl.getAttribute('currency') ?? 'EUR';
      final amountRaw = _parseXmlInt(
        amountEl.getAttribute('amount'),
        'Transaction <unit> <amount>',
        required: true,
      );

      final rawForexEl = uEl.getElement('forex');
      final forexEl = rawForexEl != null ? _resolveXStreamRef(rawForexEl, idMap) : null;
      if (rawForexEl != null && forexEl == null) {
        throw FormatException(
          'Unresolved XStream <forex> reference "${rawForexEl.getAttribute('reference')}" in <unit>.',
        );
      }
      final forexCurrency = forexEl?.getAttribute('currency');
      final forexAmountRaw = forexEl != null
          ? _parseXmlInt(
              forexEl.getAttribute('amount'),
              'Transaction <unit> <forex>',
              required: true,
            )
          : null;
      final rawExRateEl = uEl.getElement('exchangeRate');
      final exRateEl = rawExRateEl != null ? _resolveXStreamRef(rawExRateEl, idMap) : null;
      final rawExRateText = exRateEl?.innerText;
      double? exchangeRate;
      if (rawExRateText != null && rawExRateText.trim().isNotEmpty) {
        exchangeRate = double.tryParse(rawExRateText.trim());
        if (exchangeRate == null) {
          throw FormatException(
            'Transaction <unit> has unparseable <exchangeRate> "$rawExRateText".',
          );
        }
      }

      final unit = TransactionUnit(
        type: type,
        currencyCode: currency,
        amountRaw: amountRaw,
        forexCurrencyCode: forexCurrency,
        forexAmountRaw: forexAmountRaw,
        exchangeRate: exchangeRate,
      );
      _collectUnknownChildren(
        uEl,
        knownUnitChildren,
        unit.preservedChildrenXml,
        pendingPreserved,
      );
      result.add(unit);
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
    List<(List<String>, List<XmlElement>)> pendingPreserved,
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
      const knownBuySellChildren = {
        'portfolio',
        'portfolioTransaction',
        'account',
        'accountTransaction',
      };
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: lookup(resolved.getElement('portfolio'), portfolioMap),
        portfolioTransactionUuid:
            lookup(resolved.getElement('portfolioTransaction'), portfolioTxMap),
        accountUuid: lookup(resolved.getElement('account'), accountMap),
        accountTransactionUuid: lookup(resolved.getElement('accountTransaction'), accountTxMap),
      );
      _collectUnknownChildren(
        resolved,
        knownBuySellChildren,
        cross.preservedChildrenXml,
        pendingPreserved,
      );
      return cross;
    } else if (cls == 'account-transfer') {
      const knownAccTransferChildren = {
        'accountFrom',
        'transactionFrom',
        'accountTo',
        'transactionTo',
      };
      final cross = CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: lookup(resolved.getElement('accountFrom'), accountMap),
        accountFromTxUuid: lookup(resolved.getElement('transactionFrom'), accountTxMap),
        accountToUuid: lookup(resolved.getElement('accountTo'), accountMap),
        accountToTxUuid: lookup(resolved.getElement('transactionTo'), accountTxMap),
      );
      _collectUnknownChildren(
        resolved,
        knownAccTransferChildren,
        cross.preservedChildrenXml,
        pendingPreserved,
      );
      return cross;
    } else if (cls == 'portfolio-transfer') {
      const knownPortTransferChildren = {
        'portfolioFrom',
        'transactionFrom',
        'portfolioTo',
        'transactionTo',
      };
      final cross = CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: lookup(resolved.getElement('portfolioFrom'), portfolioMap),
        portfolioFromTxUuid: lookup(resolved.getElement('transactionFrom'), portfolioTxMap),
        portfolioToUuid: lookup(resolved.getElement('portfolioTo'), portfolioMap),
        portfolioToTxUuid: lookup(resolved.getElement('transactionTo'), portfolioTxMap),
      );
      _collectUnknownChildren(
        resolved,
        knownPortTransferChildren,
        cross.preservedChildrenXml,
        pendingPreserved,
      );
      return cross;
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
    List<(List<String>, List<XmlElement>)> pendingPreserved, [
    Set<XmlElement>? visitedElements,
    List<int>? remainingBudget,
    int depth = 0,
  ]) {
    if (depth > _XmlCodecHelpers._maxXmlRecursionDepth) {
      throw const FormatException('Classification hierarchy exceeds maximum recursion depth.');
    }
    if (remainingBudget != null && --remainingBudget[0] < 0) {
      throw const FormatException(
        'Taxonomy classification hierarchy exceeds maximum node limit (possible DAG DoS).',
      );
    }
    const knownClassificationChildren = {
      'id',
      'name',
      'color',
      'parent',
      'children',
      'assignments',
      'weight',
      'rank',
      'note',
    };
    const knownAssignmentChildren = {'investmentVehicle', 'weight', 'rank'};

    // Per-taxonomy visited set prevents both cycles and exponential DAG expansion
    // (a classification XML element can appear at most once within a taxonomy tree).
    final seen = visitedElements ?? <XmlElement>{};
    seen.add(el);
    final children = <Classification>[];
    final rawChildrenEl = el.getElement('children');
    final childrenEl = rawChildrenEl != null ? _resolveXStreamRef(rawChildrenEl, idMap) : null;
    if (childrenEl != null) {
      for (final rawCEl in childrenEl.childElements.where((e) => e.name.local == 'classification')) {
        final cEl = _resolveXStreamRef(rawCEl, idMap);
        if (cEl != null && !seen.contains(cEl)) {
          final parsedChild = _parseClassification(
            cEl,
            securityMap,
            accountMap,
            idMap,
            elementToRefToken,
            taxonomyId,
            pendingPreserved,
            seen,
            remainingBudget,
            depth + 1,
          );
          children.add(parsedChild);
          if (taxonomyId != null) {
            elementToRefToken[rawCEl] = 'classification:$taxonomyId:${parsedChild.id}';
          }
        }
      }
    }

    final assignments = <ClassificationAssignment>[];
    final rawAssignmentsEl = el.getElement('assignments');
    final assignmentsEl =
        rawAssignmentsEl != null ? _resolveXStreamRef(rawAssignmentsEl, idMap) : null;
    if (assignmentsEl != null) {
      for (final rawAEl in assignmentsEl.childElements.where((e) => e.name.local == 'assignment')) {
        final aEl = _resolveXStreamRef(rawAEl, idMap);
        if (aEl == null) continue;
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

        final assignment = ClassificationAssignment(
          vehicleType: vehicleType,
          vehicleUuid: uuid,
          weight: int.tryParse(_XmlCodecHelpers._childText(aEl, 'weight') ?? '') ?? PpScale.weightFactor,
          rank: int.tryParse(_XmlCodecHelpers._childText(aEl, 'rank') ?? '') ?? 0,
        );
        _collectUnknownChildren(
          aEl,
          knownAssignmentChildren,
          assignment.preservedChildrenXml,
          pendingPreserved,
        );
        assignments.add(assignment);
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
    _collectUnknownChildren(
      el,
      knownClassificationChildren,
      cls.preservedChildrenXml,
      pendingPreserved,
    );
    if (taxonomyId != null) {
      elementToRefToken[el] = 'classification:$taxonomyId:${cls.id}';
    }
    return cls;
  }

  static final RegExp _xpathSegmentRegex = RegExp(r'^([^\[]+)(?:\[(\d+)\])?$');
  static final Expando<Map<String, List<XmlElement>>> _childByTagIndex =
      Expando<Map<String, List<XmlElement>>>('pp_xml_children_by_tag');

  static List<XmlElement>? _childrenByLocalName(XmlElement parent, String tagName) {
    var byTag = _childByTagIndex[parent];
    if (byTag == null) {
      byTag = <String, List<XmlElement>>{};
      for (final child in parent.childElements) {
        (byTag[child.name.local] ??= <XmlElement>[]).add(child);
      }
      _childByTagIndex[parent] = byTag;
    }
    return byTag[tagName];
  }

  /// Resolves ALL XStream reference styles:
  /// - `ID_REFERENCES`: `reference="42"` -> looks up element with `id="42"`
  /// - `XPATH_RELATIVE_REFERENCES`: `reference="../../accounts/.../portfolio"`
  /// - `XPATH_ABSOLUTE_REFERENCES`: `reference="/client/securities/security[2]"`
  /// Follows chained references recursively with cycle protection.
  static XmlElement? _resolveXStreamRef(
    XmlElement node,
    Map<String, XmlElement> idMap, [
    int depth = 0,
    Set<XmlElement>? visited,
  ]) {
    if (depth > 32) return null;
    final ref = node.getAttribute('reference');
    if (ref == null || ref.isEmpty) return node;
    final seen = visited ?? <XmlElement>{};
    if (!seen.add(node)) return null;

    // 1. Direct ID_REFERENCES lookup
    if (idMap.containsKey(ref)) {
      final target = idMap[ref]!;
      return target.getAttribute('reference') != null
          ? _resolveXStreamRef(target, idMap, depth + 1, seen)
          : target;
    }

    // 2. XPath absolute or relative resolution
    XmlElement? current = node;
    var segments = ref.split('/');
    if (ref.startsWith('/')) {
      current = node.document?.rootElement;
      if (current == null) return null;
      segments = segments.where((s) => s.isNotEmpty).toList();
      if (segments.isNotEmpty) {
        final rootMatch = _xpathSegmentRegex.firstMatch(segments.first);
        if (rootMatch != null) {
          final rootTag = rootMatch.group(1)!;
          final rootIdx = rootMatch.group(2) != null ? int.tryParse(rootMatch.group(2)!) : 1;
          if (rootIdx == null || rootIdx < 1) return null;
          if (rootTag == current.name.local && rootIdx == 1) {
            segments = segments.sublist(1);
          }
        }
      }
    }

    for (final segment in segments) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        current = current?.parentElement;
        if (current == null) return null;
        continue;
      }

      final match = _xpathSegmentRegex.firstMatch(segment);
      if (match == null) return null;
      final tagName = match.group(1)!;
      final targetIndex = match.group(2) != null ? int.tryParse(match.group(2)!) : 1;
      if (targetIndex == null || targetIndex < 1) return null;

      final matches = _childrenByLocalName(current!, tagName);
      if (matches == null || targetIndex > matches.length) return null;
      current = matches[targetIndex - 1];
    }

    if (current != null && current.getAttribute('reference') != null) {
      return _resolveXStreamRef(current, idMap, depth + 1, seen);
    }
    return current;
  }
}

class _PreservedBuildState {
  int anchorCounter;
  int remainingNodes;
  final Map<XmlElement, String> emittedNonDomainAnchors = {};

  _PreservedBuildState({
    required this.anchorCounter,
    required this.remainingNodes,
  });
}
