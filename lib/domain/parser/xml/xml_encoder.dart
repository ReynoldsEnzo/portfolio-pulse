part of '../portfolio_xml_codec.dart';

class _XmlEncodeContext {
  final PortfolioClient client;
  final bool includeCachedQuotes;
  final Map<String, Security> securityByUuid;
  final Map<String, Account> accountByUuid;
  final Map<String, Portfolio> portfolioByUuid;
  final Map<String, AccountTransaction> accountTxByUuid;
  final Map<String, PortfolioTransaction> portfolioTxByUuid;
  final Map<String, Watchlist> watchlistById;
  final Map<String, InvestmentPlan> planById;
  final Map<String, Taxonomy> taxonomyById = {};
  final Map<String, ({String taxId, Classification cls, Classification? parent})>
      classificationByKey = {};
  final Map<Classification, Classification?> classificationParent =
      Map<Classification, Classification?>.identity();

  final Map<String, List<String>> emittedSecurityPath = {};
  final Map<String, List<String>> emittedAccountPath = {};
  final Map<String, List<String>> emittedPortfolioPath = {};
  final Map<String, List<String>> emittedAccountTxPath = {};
  final Map<String, List<String>> emittedPortfolioTxPath = {};
  final Map<String, List<String>> emittedCrossEntryPath = {};
  final Map<Taxonomy, List<String>> emittedTaxonomyPath =
      Map<Taxonomy, List<String>>.identity();
  final Map<Classification, List<String>> emittedClassificationPath =
      Map<Classification, List<String>>.identity();

  final Map<String, List<String>> refTargetPaths = {
    'client': const [],
  };
  final Map<String, List<String>> emittedAnchorPaths = {};
  final Map<String, XmlElement> anchorElements = {};

  _XmlEncodeContext(this.client, {required this.includeCachedQuotes})
      : securityByUuid = {for (final s in client.securities) s.uuid: s},
        accountByUuid = {for (final a in client.accounts) a.uuid: a},
        portfolioByUuid = {for (final p in client.portfolios) p.uuid: p},
        accountTxByUuid = {
          for (final a in client.accounts)
            for (final t in a.transactions) t.uuid: t,
        },
        portfolioTxByUuid = {
          for (final p in client.portfolios)
            for (final t in p.transactions) t.uuid: t,
        },
        watchlistById = {for (final w in client.watchlists) w.internalId: w},
        planById = {for (final p in client.plans) p.internalId: p} {
    for (final tax in client.taxonomies) {
      taxonomyById[tax.id] = tax;
      final visitedCls = Set<Classification>.identity();
      void indexCls(Classification cls, Classification? parent) {
        if (!visitedCls.add(cls)) return;
        classificationParent[cls] = parent;
        classificationByKey['${tax.id}:${cls.id}'] = (
          taxId: tax.id,
          cls: cls,
          parent: parent,
        );
        for (final child in cls.children) {
          indexCls(child, cls);
        }
      }

      indexCls(tax.root, null);
    }
  }
}

class _XmlEncoder {
  static String encodeXml(PortfolioClient client, {bool includeCachedQuotes = true}) {
    final ctx = _XmlEncodeContext(client, includeCachedQuotes: includeCachedQuotes);

    // Index all internal preserved anchors before emitting so forward references
    // between preserved fragments can be materialized safely on first use.
    _indexAllPreservedAnchors(
      client,
      ctx.anchorElements,
      includeCachedQuotes: includeCachedQuotes,
    );

    // Preserve original root section order (defaulting to Desktop's canonical field order
    // where <dashboards> precedes <properties> and <settings> follows <properties>).
    final sectionOrder = <String>[];
    final seenSections = <String>{};
    void addSection(String name) {
      if (name == 'exchangeRates') return; // FX cache stays outside <client> XML
      if (seenSections.add(name)) sectionOrder.add(name);
    }

    for (final s in client.xmlSectionOrder) {
      addSection(s);
    }
    for (final s in PortfolioClient.defaultXmlSectionOrder) {
      addSection(s);
    }
    for (final s in client.preservedSections.keys) {
      addSection(s);
    }

    final rootSiblingCounts = <String, int>{};

    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element('client', nest: () {
      for (final section in sectionOrder) {
        switch (section) {
          case 'version':
            rootSiblingCounts['version'] = (rootSiblingCounts['version'] ?? 0) + 1;
            _XmlCodecHelpers._elText(builder, 'version', client.version.toString());
          case 'baseCurrency':
            rootSiblingCounts['baseCurrency'] = (rootSiblingCounts['baseCurrency'] ?? 0) + 1;
            _XmlCodecHelpers._elText(builder, 'baseCurrency', client.baseCurrency);
          case 'securities':
            rootSiblingCounts['securities'] = (rootSiblingCounts['securities'] ?? 0) + 1;
            _writeSecuritiesOrRef(builder, 'securities', const ['securities'], ctx);
          case 'watchlists':
            rootSiblingCounts['watchlists'] = (rootSiblingCounts['watchlists'] ?? 0) + 1;
            _writeWatchlistsOrRef(builder, 'watchlists', const ['watchlists'], ctx);
          case 'accounts':
            rootSiblingCounts['accounts'] = (rootSiblingCounts['accounts'] ?? 0) + 1;
            _writeAccountsOrRef(builder, 'accounts', const ['accounts'], ctx);
          case 'portfolios':
            rootSiblingCounts['portfolios'] = (rootSiblingCounts['portfolios'] ?? 0) + 1;
            _writePortfoliosOrRef(builder, 'portfolios', const ['portfolios'], ctx);
          case 'plans':
            rootSiblingCounts['plans'] = (rootSiblingCounts['plans'] ?? 0) + 1;
            _writePlansOrRef(builder, 'plans', const ['plans'], ctx);
          case 'taxonomies':
            rootSiblingCounts['taxonomies'] = (rootSiblingCounts['taxonomies'] ?? 0) + 1;
            _writeTaxonomiesOrRef(builder, 'taxonomies', const ['taxonomies'], ctx);
          case 'properties':
            rootSiblingCounts['properties'] = (rootSiblingCounts['properties'] ?? 0) + 1;
            _writePropertiesOrRef(builder, 'properties', const ['properties'], ctx);
          default:
            final rawXml = client.preservedSections[section];
            if (rawXml != null) {
              _XmlCodecHelpers._appendRawXml(
                builder,
                rawXml,
                parentPath: const [],
                parentSiblingCounts: rootSiblingCounts,
                refTargetPaths: ctx.refTargetPaths,
                emittedAnchorPaths: ctx.emittedAnchorPaths,
                anchorElements: ctx.anchorElements,
                materializeDomainRef: (b, token, tag, curPath, attrs, onWillEmit) =>
                    _materializeDomainRef(b, token, tag, curPath, attrs, onWillEmit, ctx),
              );
            }
        }
      }
      // NOTE: Exchange rates are intentionally NOT written inside `<client>` XML
      // because Portfolio Performance Desktop's XStream Client schema does not have
      // an `<exchangeRates>` field. FX rates are persisted in a separate local cache.
    });

    return builder.buildDocument().toXmlString(
          pretty: true,
          indent: '  ',
          preserveWhitespace: _XmlCodecHelpers._preserveLeafWhitespace,
        );
  }

  static void _indexAllPreservedAnchors(
    PortfolioClient client,
    Map<String, XmlElement> anchorElements, {
    bool includeCachedQuotes = true,
  }) {
    void indexList(List<String> list) {
      for (final rawXml in list) {
        _XmlCodecHelpers._indexPreservedAnchors(rawXml, anchorElements);
      }
    }

    final visitedCls = Set<Classification>.identity();
    void indexCls(Classification cls) {
      if (!visitedCls.add(cls)) return;
      indexList(cls.preservedChildrenXml);
      for (final a in cls.assignments) {
        indexList(a.preservedChildrenXml);
      }
      for (final c in cls.children) {
        indexCls(c);
      }
    }

    for (final rawXml in client.preservedSections.values) {
      _XmlCodecHelpers._indexPreservedAnchors(rawXml, anchorElements);
    }
    for (final sec in client.securities) {
      indexList(sec.preservedChildrenXml);
      final encLatest = sec.latestForEncoding(includeCached: includeCachedQuotes);
      if (encLatest != null) indexList(encLatest.preservedChildrenXml);
      for (final ev in sec.events) {
        indexList(ev.preservedChildrenXml);
      }
    }
    for (final wl in client.watchlists) {
      indexList(wl.preservedChildrenXml);
    }
    for (final acc in client.accounts) {
      indexList(acc.preservedChildrenXml);
      for (final tx in acc.transactions) {
        indexList(tx.preservedChildrenXml);
        if (tx.crossEntry != null) indexList(tx.crossEntry!.preservedChildrenXml);
        for (final u in tx.units) {
          indexList(u.preservedChildrenXml);
        }
      }
    }
    for (final port in client.portfolios) {
      indexList(port.preservedChildrenXml);
      for (final tx in port.transactions) {
        indexList(tx.preservedChildrenXml);
        if (tx.crossEntry != null) indexList(tx.crossEntry!.preservedChildrenXml);
        for (final u in tx.units) {
          indexList(u.preservedChildrenXml);
        }
      }
    }
    for (final plan in client.plans) {
      indexList(plan.preservedChildrenXml);
    }
    for (final tax in client.taxonomies) {
      indexList(tax.preservedChildrenXml);
      indexCls(tax.root);
    }
  }

  static void _writePreservedChildren(
    XmlBuilder builder,
    List<String> preservedChildrenXml, {
    required List<String> parentPath,
    required Map<String, int> parentSiblingCounts,
    required _XmlEncodeContext ctx,
  }) {
    for (final rawXml in preservedChildrenXml) {
      _XmlCodecHelpers._appendRawXml(
        builder,
        rawXml,
        parentPath: parentPath,
        parentSiblingCounts: parentSiblingCounts,
        refTargetPaths: ctx.refTargetPaths,
        emittedAnchorPaths: ctx.emittedAnchorPaths,
        anchorElements: ctx.anchorElements,
        materializeDomainRef: (b, token, tag, curPath, attrs, onWillEmit) =>
            _materializeDomainRef(b, token, tag, curPath, attrs, onWillEmit, ctx),
      );
    }
  }

  /// Materializes a domain object or section inline on first use when a preserved
  /// `_pp_xstream_ref` appears before the target's canonical section (e.g. non-standard
  /// `xmlSectionOrder` with `<dashboards>` before `<securities>`/`<accounts>`/`<portfolios>`).
  /// Returns `false` without invoking [onWillEmit] if the target was deleted.
  static bool _materializeDomainRef(
    XmlBuilder builder,
    String refToken,
    String tagName,
    List<String> curPath,
    Map<String, String> extraAttrs,
    void Function() onWillEmit,
    _XmlEncodeContext ctx,
  ) {
    if (refToken.startsWith('security:')) {
      final sec = ctx.securityByUuid[refToken.substring('security:'.length)];
      if (sec == null) return false;
      onWillEmit();
      _writeSecurityOrRef(builder, sec, tagName, curPath, ctx, extraAttrs: extraAttrs);
      return true;
    }
    if (refToken.startsWith('security-prices:')) {
      final sec = ctx.securityByUuid[refToken.substring('security-prices:'.length)];
      if (sec == null) return false;
      onWillEmit();
      _writeSecurityPricesOrRef(builder, sec, tagName, curPath, ctx, extraAttrs: extraAttrs);
      return true;
    }
    if (refToken.startsWith('security-latest:')) {
      final sec = ctx.securityByUuid[refToken.substring('security-latest:'.length)];
      final encLatest = sec?.latestForEncoding(includeCached: ctx.includeCachedQuotes);
      if (sec == null || encLatest == null) return false;
      onWillEmit();
      _writeSecurityLatestOrRef(
        builder,
        sec,
        encLatest,
        tagName,
        curPath,
        ctx,
        extraAttrs: extraAttrs,
      );
      return true;
    }
    if (refToken.startsWith('account:')) {
      final acc = ctx.accountByUuid[refToken.substring('account:'.length)];
      if (acc == null) return false;
      onWillEmit();
      _writeAccountOrRef(builder, acc, tagName, curPath, ctx, extraAttrs: extraAttrs);
      return true;
    }
    if (refToken.startsWith('account-transactions:')) {
      final acc = ctx.accountByUuid[refToken.substring('account-transactions:'.length)];
      if (acc == null) return false;
      onWillEmit();
      _writeAccountTransactionsOrRef(builder, acc, tagName, curPath, ctx, extraAttrs: extraAttrs);
      return true;
    }
    if (refToken.startsWith('account-transaction:')) {
      final tx = ctx.accountTxByUuid[refToken.substring('account-transaction:'.length)];
      if (tx == null) return false;
      onWillEmit();
      _writeAccountTxOrRef(builder, tx, tagName, curPath, ctx, extraAttrs: extraAttrs);
      return true;
    }
    if (refToken.startsWith('portfolio:')) {
      final port = ctx.portfolioByUuid[refToken.substring('portfolio:'.length)];
      if (port == null) return false;
      onWillEmit();
      _writePortfolioOrRef(builder, port, tagName, curPath, ctx, extraAttrs: extraAttrs);
      return true;
    }
    if (refToken.startsWith('portfolio-transactions:')) {
      final port = ctx.portfolioByUuid[refToken.substring('portfolio-transactions:'.length)];
      if (port == null) return false;
      onWillEmit();
      _writePortfolioTransactionsOrRef(
        builder,
        port,
        tagName,
        curPath,
        ctx,
        extraAttrs: extraAttrs,
      );
      return true;
    }
    if (refToken.startsWith('portfolio-transaction:')) {
      final tx = ctx.portfolioTxByUuid[refToken.substring('portfolio-transaction:'.length)];
      if (tx == null) return false;
      onWillEmit();
      _writePortfolioTxOrRef(builder, tx, tagName, curPath, ctx, extraAttrs: extraAttrs);
      return true;
    }
    if (refToken.startsWith('watchlist:')) {
      final wl = ctx.watchlistById[refToken.substring('watchlist:'.length)];
      if (wl == null) return false;
      onWillEmit();
      _writeWatchlistOrRef(
        builder,
        wl,
        tagName,
        curPath,
        ctx,
        extraAttrs: extraAttrs,
      );
      return true;
    }
    if (refToken.startsWith('plan:')) {
      final plan = ctx.planById[refToken.substring('plan:'.length)];
      if (plan == null) return false;
      onWillEmit();
      _writePlanOrRef(
        builder,
        plan,
        tagName,
        curPath,
        ctx,
        extraAttrs: extraAttrs,
      );
      return true;
    }
    if (refToken.startsWith('taxonomy:')) {
      final tax = ctx.taxonomyById[refToken.substring('taxonomy:'.length)];
      if (tax == null) return false;
      onWillEmit();
      _writeTaxonomyOrRef(builder, tax, tagName, curPath, ctx, extraAttrs: extraAttrs);
      return true;
    }
    if (refToken.startsWith('classification:')) {
      final entry = ctx.classificationByKey[refToken.substring('classification:'.length)];
      if (entry == null) return false;
      onWillEmit();
      _writeClassificationOrRef(
        builder,
        entry.taxId,
        entry.cls,
        tagName,
        curPath,
        entry.parent,
        ctx,
        extraAttrs: extraAttrs,
      );
      return true;
    }
    switch (refToken) {
      case 'section:securities':
        onWillEmit();
        _writeSecuritiesOrRef(builder, tagName, curPath, ctx, extraAttrs: extraAttrs);
        return true;
      case 'section:watchlists':
        onWillEmit();
        _writeWatchlistsOrRef(builder, tagName, curPath, ctx, extraAttrs: extraAttrs);
        return true;
      case 'section:accounts':
        onWillEmit();
        _writeAccountsOrRef(builder, tagName, curPath, ctx, extraAttrs: extraAttrs);
        return true;
      case 'section:portfolios':
        onWillEmit();
        _writePortfoliosOrRef(builder, tagName, curPath, ctx, extraAttrs: extraAttrs);
        return true;
      case 'section:plans':
        onWillEmit();
        _writePlansOrRef(builder, tagName, curPath, ctx, extraAttrs: extraAttrs);
        return true;
      case 'section:taxonomies':
        onWillEmit();
        _writeTaxonomiesOrRef(builder, tagName, curPath, ctx, extraAttrs: extraAttrs);
        return true;
      case 'section:properties':
        onWillEmit();
        _writePropertiesOrRef(builder, tagName, curPath, ctx, extraAttrs: extraAttrs);
        return true;
    }
    return false;
  }

  static void _writeSecuritiesOrRef(
    XmlBuilder builder,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.refTargetPaths['section:securities'];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths['section:securities'] = curPath;
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      for (int i = 0; i < ctx.client.securities.length; i++) {
        final sec = ctx.client.securities[i];
        final curSecPath = [...curPath, _XmlCodecHelpers._xpathSeg('security', i)];
        _writeSecurityOrRef(builder, sec, 'security', curSecPath, ctx);
      }
    });
  }

  static void _writeSecurityOrRef(
    XmlBuilder builder,
    Security sec,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.emittedSecurityPath[sec.uuid];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }

    ctx.emittedSecurityPath[sec.uuid] = curPath;
    ctx.refTargetPaths['security:${sec.uuid}'] = curPath;

    final encLatest = sec.latestForEncoding(includeCached: ctx.includeCachedQuotes);
    final encUpdatedAt = sec.updatedAtForEncoding(includeCached: ctx.includeCachedQuotes);

    final secSiblingCounts = <String, int>{};
    void countTag(String t) => secSiblingCounts[t] = (secSiblingCounts[t] ?? 0) + 1;

    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      countTag('uuid');
      _XmlCodecHelpers._elText(builder, 'uuid', sec.uuid);
      if (sec.onlineId != null) {
        countTag('onlineId');
        _XmlCodecHelpers._elText(builder, 'onlineId', sec.onlineId!);
      }
      countTag('name');
      _XmlCodecHelpers._elText(builder, 'name', sec.name);
      if (sec.currencyCode.isNotEmpty) {
        countTag('currencyCode');
        _XmlCodecHelpers._elText(builder, 'currencyCode', sec.currencyCode);
      }
      if (sec.isin != null && sec.isin!.isNotEmpty) {
        countTag('isin');
        _XmlCodecHelpers._elText(builder, 'isin', sec.isin!);
      }
      if (sec.wkn != null && sec.wkn!.isNotEmpty) {
        countTag('wkn');
        _XmlCodecHelpers._elText(builder, 'wkn', sec.wkn!);
      }
      if (sec.tickerSymbol != null && sec.tickerSymbol!.isNotEmpty) {
        countTag('tickerSymbol');
        _XmlCodecHelpers._elText(builder, 'tickerSymbol', sec.tickerSymbol!);
      }
      if (sec.note != null && sec.note!.isNotEmpty) {
        countTag('note');
        _XmlCodecHelpers._elText(builder, 'note', sec.note!);
      }
      if (sec.feed != null && sec.feed!.isNotEmpty) {
        countTag('feed');
        _XmlCodecHelpers._elText(builder, 'feed', sec.feed!);
      }
      if (sec.feedUrl != null && sec.feedUrl!.isNotEmpty) {
        countTag('feedURL');
        _XmlCodecHelpers._elText(builder, 'feedURL', sec.feedUrl!);
      }
      if (sec.latestFeed != null && sec.latestFeed!.isNotEmpty) {
        countTag('latestFeed');
        _XmlCodecHelpers._elText(builder, 'latestFeed', sec.latestFeed!);
      }
      if (sec.latestFeedUrl != null && sec.latestFeedUrl!.isNotEmpty) {
        countTag('latestFeedURL');
        _XmlCodecHelpers._elText(builder, 'latestFeedURL', sec.latestFeedUrl!);
      }
      countTag('prices');
      _writeSecurityPricesOrRef(builder, sec, 'prices', [...curPath, 'prices'], ctx);
      if (encLatest != null) {
        countTag('latest');
        _writeSecurityLatestOrRef(
          builder,
          sec,
          encLatest,
          'latest',
          [...curPath, 'latest'],
          ctx,
        );
      }
      if (sec.events.isNotEmpty) {
        countTag('events');
        final eventsPath = [...curPath, 'events'];
        builder.element('events', nest: () {
          final eventTagCounts = <String, int>{};
          for (final ev in sec.events) {
            final tagName = ev.xmlTagName.isNotEmpty ? ev.xmlTagName : 'event';
            final tagIdx = eventTagCounts[tagName] ?? 0;
            eventTagCounts[tagName] = tagIdx + 1;
            final evPath = [...eventsPath, _XmlCodecHelpers._xpathSeg(tagName, tagIdx)];
            final evSiblingCounts = <String, int>{};
            final evAttrs = <String, String>{
              if (ev.xmlClass != null && ev.xmlClass!.isNotEmpty) 'class': ev.xmlClass!,
            };
            builder.element(tagName, attributes: evAttrs, nest: () {
              evSiblingCounts['date'] = 1;
              _XmlCodecHelpers._elText(builder, 'date', _XmlCodecHelpers._formatIsoDate(ev.date));
              evSiblingCounts['type'] = 1;
              _XmlCodecHelpers._elText(builder, 'type', ev.type);
              if (ev.details != null && ev.details!.isNotEmpty) {
                evSiblingCounts['details'] = 1;
                _XmlCodecHelpers._elText(builder, 'details', ev.details!);
              }
              if (ev.source != null && ev.source!.isNotEmpty) {
                evSiblingCounts['source'] = 1;
                _XmlCodecHelpers._elText(builder, 'source', ev.source!);
              }
              _writePreservedChildren(
                builder,
                ev.preservedChildrenXml,
                parentPath: evPath,
                parentSiblingCounts: evSiblingCounts,
                ctx: ctx,
              );
            });
          }
        });
      }
      countTag('isRetired');
      _XmlCodecHelpers._elText(builder, 'isRetired', sec.isRetired.toString());
      if (encUpdatedAt != null) {
        countTag('updatedAt');
        _XmlCodecHelpers._elText(
          builder,
          'updatedAt',
          _XmlCodecHelpers._formatIsoDateTimeUtc(encUpdatedAt),
        );
      }
      _writePreservedChildren(
        builder,
        sec.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: secSiblingCounts,
        ctx: ctx,
      );
    });
  }

  static void _writeSecurityPricesOrRef(
    XmlBuilder builder,
    Security sec,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final key = 'security-prices:${sec.uuid}';
    final existing = ctx.refTargetPaths[key];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths[key] = curPath;
    final encPrices = sec.pricesForEncoding(includeCached: ctx.includeCachedQuotes);
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      for (final p in encPrices) {
        builder.element('price', attributes: {
          't': _XmlCodecHelpers._formatIsoDate(p.date),
          'v': p.valueRaw.toString(),
        });
      }
    });
  }

  static void _writeSecurityLatestOrRef(
    XmlBuilder builder,
    Security sec,
    LatestSecurityPrice encLatest,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final key = 'security-latest:${sec.uuid}';
    final existing = ctx.refTargetPaths[key];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths[key] = curPath;
    final latestSiblingCounts = <String, int>{'high': 1, 'low': 1, 'volume': 1};
    builder.element(tagName, attributes: {
      ...?extraAttrs,
      't': _XmlCodecHelpers._formatIsoDate(encLatest.date),
      'v': encLatest.valueRaw.toString(),
    }, nest: () {
      _XmlCodecHelpers._elText(builder, 'high', encLatest.highRaw.toString());
      _XmlCodecHelpers._elText(builder, 'low', encLatest.lowRaw.toString());
      _XmlCodecHelpers._elText(builder, 'volume', encLatest.volume.toString());
      _writePreservedChildren(
        builder,
        encLatest.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: latestSiblingCounts,
        ctx: ctx,
      );
    });
  }

  static void _writeWatchlistsOrRef(
    XmlBuilder builder,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.refTargetPaths['section:watchlists'];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths['section:watchlists'] = curPath;
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      for (int i = 0; i < ctx.client.watchlists.length; i++) {
        final wl = ctx.client.watchlists[i];
        final curWlPath = [...curPath, _XmlCodecHelpers._xpathSeg('watchlist', i)];
        _writeWatchlistOrRef(builder, wl, 'watchlist', curWlPath, ctx);
      }
    });
  }

  static void _writeWatchlistOrRef(
    XmlBuilder builder,
    Watchlist wl,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final key = 'watchlist:${wl.internalId}';
    final existing = ctx.refTargetPaths[key];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths[key] = curPath;
    final wlSecsPath = [...curPath, 'securities'];
    final wlSiblingCounts = <String, int>{'name': 1, 'securities': 1};
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      _XmlCodecHelpers._elText(builder, 'name', wl.name);
      builder.element('securities', nest: () {
        int idx = 0;
        for (final sUuid in wl.securityUuids) {
          final sec = ctx.securityByUuid[sUuid];
          if (sec == null) continue;
          final cur = [...wlSecsPath, _XmlCodecHelpers._xpathSeg('security', idx++)];
          _writeSecurityOrRef(builder, sec, 'security', cur, ctx);
        }
      });
      _writePreservedChildren(
        builder,
        wl.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: wlSiblingCounts,
        ctx: ctx,
      );
    });
  }

  static void _writeAccountsOrRef(
    XmlBuilder builder,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.refTargetPaths['section:accounts'];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths['section:accounts'] = curPath;
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      for (int i = 0; i < ctx.client.accounts.length; i++) {
        final acc = ctx.client.accounts[i];
        final curAccPath = [...curPath, _XmlCodecHelpers._xpathSeg('account', i)];
        _writeAccountOrRef(builder, acc, 'account', curAccPath, ctx);
      }
    });
  }

  static void _writeAccountOrRef(
    XmlBuilder builder,
    Account acc,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.emittedAccountPath[acc.uuid];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }

    ctx.emittedAccountPath[acc.uuid] = curPath;
    ctx.refTargetPaths['account:${acc.uuid}'] = curPath;

    final accSiblingCounts = <String, int>{};
    void countAccTag(String t) => accSiblingCounts[t] = (accSiblingCounts[t] ?? 0) + 1;

    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      countAccTag('uuid');
      _XmlCodecHelpers._elText(builder, 'uuid', acc.uuid);
      countAccTag('name');
      _XmlCodecHelpers._elText(builder, 'name', acc.name);
      countAccTag('currencyCode');
      _XmlCodecHelpers._elText(builder, 'currencyCode', acc.currencyCode);
      countAccTag('isRetired');
      _XmlCodecHelpers._elText(builder, 'isRetired', acc.isRetired.toString());
      if (acc.note != null && acc.note!.isNotEmpty) {
        countAccTag('note');
        _XmlCodecHelpers._elText(builder, 'note', acc.note!);
      }
      countAccTag('transactions');
      _writeAccountTransactionsOrRef(builder, acc, 'transactions', [...curPath, 'transactions'], ctx);
      if (acc.updatedAt != null) {
        countAccTag('updatedAt');
        _XmlCodecHelpers._elText(
          builder,
          'updatedAt',
          _XmlCodecHelpers._formatIsoDateTimeUtc(acc.updatedAt!),
        );
      }
      _writePreservedChildren(
        builder,
        acc.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: accSiblingCounts,
        ctx: ctx,
      );
    });
  }

  static void _writeAccountTransactionsOrRef(
    XmlBuilder builder,
    Account acc,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final key = 'account-transactions:${acc.uuid}';
    final existing = ctx.refTargetPaths[key];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths[key] = curPath;
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      for (int j = 0; j < acc.transactions.length; j++) {
        final tx = acc.transactions[j];
        final txPath = [
          ...curPath,
          _XmlCodecHelpers._xpathSeg('account-transaction', j),
        ];
        _writeAccountTxOrRef(builder, tx, 'account-transaction', txPath, ctx);
      }
    });
  }

  static void _writeAccountTxOrRef(
    XmlBuilder builder,
    AccountTransaction tx,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.emittedAccountTxPath[tx.uuid];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }

    ctx.emittedAccountTxPath[tx.uuid] = curPath;
    ctx.refTargetPaths['account-transaction:${tx.uuid}'] = curPath;

    final txSiblingCounts = <String, int>{};
    void countTxTag(String t) => txSiblingCounts[t] = (txSiblingCounts[t] ?? 0) + 1;

    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      countTxTag('uuid');
      _XmlCodecHelpers._elText(builder, 'uuid', tx.uuid);
      countTxTag('date');
      _XmlCodecHelpers._elText(builder, 'date', _XmlCodecHelpers._formatTxDate(tx.date));
      countTxTag('currencyCode');
      _XmlCodecHelpers._elText(builder, 'currencyCode', tx.currencyCode);
      countTxTag('amount');
      _XmlCodecHelpers._elText(builder, 'amount', tx.amountRaw.toString());
      if (tx.securityUuid != null && ctx.securityByUuid.containsKey(tx.securityUuid)) {
        countTxTag('security');
        _writeSecurityOrRef(
          builder,
          ctx.securityByUuid[tx.securityUuid!]!,
          'security',
          [...curPath, 'security'],
          ctx,
        );
      }
      if (tx.crossEntry != null) {
        countTxTag('crossEntry');
        _writeCrossEntry(builder, tx.crossEntry!, [...curPath, 'crossEntry'], ctx);
      }
      countTxTag('shares');
      _XmlCodecHelpers._elText(builder, 'shares', tx.sharesRaw.toString());
      if (tx.note != null && tx.note!.isNotEmpty) {
        countTxTag('note');
        _XmlCodecHelpers._elText(builder, 'note', tx.note!);
      }
      if (tx.source != null && tx.source!.isNotEmpty) {
        countTxTag('source');
        _XmlCodecHelpers._elText(builder, 'source', tx.source!);
      }
      if (tx.units.isNotEmpty) {
        countTxTag('units');
        _writeUnits(builder, tx.units, [...curPath, 'units'], ctx);
      }
      if (tx.updatedAt != null) {
        countTxTag('updatedAt');
        _XmlCodecHelpers._elText(
          builder,
          'updatedAt',
          _XmlCodecHelpers._formatIsoDateTimeUtc(tx.updatedAt!),
        );
      }
      countTxTag('type');
      _XmlCodecHelpers._elText(builder, 'type', tx.type.xmlName);
      _writePreservedChildren(
        builder,
        tx.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: txSiblingCounts,
        ctx: ctx,
      );
    });
  }

  static void _writePortfoliosOrRef(
    XmlBuilder builder,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.refTargetPaths['section:portfolios'];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths['section:portfolios'] = curPath;
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      for (int i = 0; i < ctx.client.portfolios.length; i++) {
        final port = ctx.client.portfolios[i];
        final curPortPath = [...curPath, _XmlCodecHelpers._xpathSeg('portfolio', i)];
        _writePortfolioOrRef(builder, port, 'portfolio', curPortPath, ctx);
      }
    });
  }

  static void _writePortfolioOrRef(
    XmlBuilder builder,
    Portfolio port,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.emittedPortfolioPath[port.uuid];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }

    ctx.emittedPortfolioPath[port.uuid] = curPath;
    ctx.refTargetPaths['portfolio:${port.uuid}'] = curPath;

    final portSiblingCounts = <String, int>{};
    void countPortTag(String t) => portSiblingCounts[t] = (portSiblingCounts[t] ?? 0) + 1;

    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      countPortTag('uuid');
      _XmlCodecHelpers._elText(builder, 'uuid', port.uuid);
      countPortTag('name');
      _XmlCodecHelpers._elText(builder, 'name', port.name);
      countPortTag('isRetired');
      _XmlCodecHelpers._elText(builder, 'isRetired', port.isRetired.toString());
      if (port.note != null && port.note!.isNotEmpty) {
        countPortTag('note');
        _XmlCodecHelpers._elText(builder, 'note', port.note!);
      }
      if (port.referenceAccountUuid != null &&
          ctx.accountByUuid.containsKey(port.referenceAccountUuid)) {
        countPortTag('referenceAccount');
        _writeAccountOrRef(
          builder,
          ctx.accountByUuid[port.referenceAccountUuid!]!,
          'referenceAccount',
          [...curPath, 'referenceAccount'],
          ctx,
        );
      }
      countPortTag('transactions');
      _writePortfolioTransactionsOrRef(
        builder,
        port,
        'transactions',
        [...curPath, 'transactions'],
        ctx,
      );
      if (port.updatedAt != null) {
        countPortTag('updatedAt');
        _XmlCodecHelpers._elText(
          builder,
          'updatedAt',
          _XmlCodecHelpers._formatIsoDateTimeUtc(port.updatedAt!),
        );
      }
      _writePreservedChildren(
        builder,
        port.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: portSiblingCounts,
        ctx: ctx,
      );
    });
  }

  static void _writePortfolioTransactionsOrRef(
    XmlBuilder builder,
    Portfolio port,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final key = 'portfolio-transactions:${port.uuid}';
    final existing = ctx.refTargetPaths[key];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths[key] = curPath;
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      for (int j = 0; j < port.transactions.length; j++) {
        final tx = port.transactions[j];
        final txPath = [
          ...curPath,
          _XmlCodecHelpers._xpathSeg('portfolio-transaction', j),
        ];
        _writePortfolioTxOrRef(builder, tx, 'portfolio-transaction', txPath, ctx);
      }
    });
  }

  static void _writePortfolioTxOrRef(
    XmlBuilder builder,
    PortfolioTransaction tx,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.emittedPortfolioTxPath[tx.uuid];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }

    ctx.emittedPortfolioTxPath[tx.uuid] = curPath;
    ctx.refTargetPaths['portfolio-transaction:${tx.uuid}'] = curPath;

    final txSiblingCounts = <String, int>{};
    void countTxTag(String t) => txSiblingCounts[t] = (txSiblingCounts[t] ?? 0) + 1;

    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      countTxTag('uuid');
      _XmlCodecHelpers._elText(builder, 'uuid', tx.uuid);
      countTxTag('date');
      _XmlCodecHelpers._elText(builder, 'date', _XmlCodecHelpers._formatTxDate(tx.date));
      countTxTag('currencyCode');
      _XmlCodecHelpers._elText(builder, 'currencyCode', tx.currencyCode);
      countTxTag('amount');
      _XmlCodecHelpers._elText(builder, 'amount', tx.amountRaw.toString());
      if (ctx.securityByUuid.containsKey(tx.securityUuid)) {
        countTxTag('security');
        _writeSecurityOrRef(
          builder,
          ctx.securityByUuid[tx.securityUuid]!,
          'security',
          [...curPath, 'security'],
          ctx,
        );
      }
      if (tx.crossEntry != null) {
        countTxTag('crossEntry');
        _writeCrossEntry(builder, tx.crossEntry!, [...curPath, 'crossEntry'], ctx);
      }
      countTxTag('shares');
      _XmlCodecHelpers._elText(builder, 'shares', tx.sharesRaw.toString());
      if (tx.note != null && tx.note!.isNotEmpty) {
        countTxTag('note');
        _XmlCodecHelpers._elText(builder, 'note', tx.note!);
      }
      if (tx.source != null && tx.source!.isNotEmpty) {
        countTxTag('source');
        _XmlCodecHelpers._elText(builder, 'source', tx.source!);
      }
      if (tx.units.isNotEmpty) {
        countTxTag('units');
        _writeUnits(builder, tx.units, [...curPath, 'units'], ctx);
      }
      if (tx.updatedAt != null) {
        countTxTag('updatedAt');
        _XmlCodecHelpers._elText(
          builder,
          'updatedAt',
          _XmlCodecHelpers._formatIsoDateTimeUtc(tx.updatedAt!),
        );
      }
      countTxTag('type');
      _XmlCodecHelpers._elText(builder, 'type', tx.type.xmlName);
      _writePreservedChildren(
        builder,
        tx.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: txSiblingCounts,
        ctx: ctx,
      );
    });
  }

  static void _writePlansOrRef(
    XmlBuilder builder,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.refTargetPaths['section:plans'];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths['section:plans'] = curPath;
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      for (int i = 0; i < ctx.client.plans.length; i++) {
        final plan = ctx.client.plans[i];
        final pPath = [...curPath, _XmlCodecHelpers._xpathSeg('plan', i)];
        _writePlanOrRef(builder, plan, 'plan', pPath, ctx);
      }
    });
  }

  static void _writePlanOrRef(
    XmlBuilder builder,
    InvestmentPlan plan,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final key = 'plan:${plan.internalId}';
    final existing = ctx.refTargetPaths[key];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths[key] = curPath;
    final planSiblingCounts = <String, int>{};
    void countPlanTag(String t) => planSiblingCounts[t] = (planSiblingCounts[t] ?? 0) + 1;

    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      countPlanTag('name');
      _XmlCodecHelpers._elText(builder, 'name', plan.name);
      if (plan.note != null && plan.note!.isNotEmpty) {
        countPlanTag('note');
        _XmlCodecHelpers._elText(builder, 'note', plan.note!);
      }
      if (plan.securityUuid != null && ctx.securityByUuid.containsKey(plan.securityUuid)) {
        countPlanTag('security');
        _writeSecurityOrRef(
          builder,
          ctx.securityByUuid[plan.securityUuid!]!,
          'security',
          [...curPath, 'security'],
          ctx,
        );
      }
      if (plan.portfolioUuid != null && ctx.portfolioByUuid.containsKey(plan.portfolioUuid)) {
        countPlanTag('portfolio');
        _writePortfolioOrRef(
          builder,
          ctx.portfolioByUuid[plan.portfolioUuid!]!,
          'portfolio',
          [...curPath, 'portfolio'],
          ctx,
        );
      }
      if (plan.accountUuid != null && ctx.accountByUuid.containsKey(plan.accountUuid)) {
        countPlanTag('account');
        _writeAccountOrRef(
          builder,
          ctx.accountByUuid[plan.accountUuid!]!,
          'account',
          [...curPath, 'account'],
          ctx,
        );
      }
      countPlanTag('autoGenerate');
      _XmlCodecHelpers._elText(builder, 'autoGenerate', plan.autoGenerate.toString());
      countPlanTag('date');
      _XmlCodecHelpers._elText(builder, 'date', _XmlCodecHelpers._formatIsoDate(plan.startDate));
      countPlanTag('interval');
      _XmlCodecHelpers._elText(builder, 'interval', plan.intervalMonths.toString());
      countPlanTag('amount');
      _XmlCodecHelpers._elText(builder, 'amount', plan.amountRaw.toString());
      countPlanTag('fees');
      _XmlCodecHelpers._elText(builder, 'fees', plan.feesRaw.toString());
      countPlanTag('taxes');
      _XmlCodecHelpers._elText(builder, 'taxes', plan.taxesRaw.toString());
      countPlanTag('transactions');
      builder.element('transactions', nest: () {
        final tagCounts = <String, int>{};
        for (final txId in plan.transactionUuids) {
          final portTx = ctx.portfolioTxByUuid[txId];
          if (portTx != null) {
            const tag = 'portfolio-transaction';
            final tagIdx = tagCounts[tag] ?? 0;
            tagCounts[tag] = tagIdx + 1;
            final cur = [...curPath, 'transactions', _XmlCodecHelpers._xpathSeg(tag, tagIdx)];
            _writePortfolioTxOrRef(builder, portTx, tag, cur, ctx);
            continue;
          }
          final accTx = ctx.accountTxByUuid[txId];
          if (accTx != null) {
            const tag = 'account-transaction';
            final tagIdx = tagCounts[tag] ?? 0;
            tagCounts[tag] = tagIdx + 1;
            final cur = [...curPath, 'transactions', _XmlCodecHelpers._xpathSeg(tag, tagIdx)];
            _writeAccountTxOrRef(builder, accTx, tag, cur, ctx);
          }
        }
      });
      _writePreservedChildren(
        builder,
        plan.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: planSiblingCounts,
        ctx: ctx,
      );
    });
  }

  static void _writeTaxonomiesOrRef(
    XmlBuilder builder,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.refTargetPaths['section:taxonomies'];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths['section:taxonomies'] = curPath;
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      for (int i = 0; i < ctx.client.taxonomies.length; i++) {
        final tax = ctx.client.taxonomies[i];
        final tPath = [...curPath, _XmlCodecHelpers._xpathSeg('taxonomy', i)];
        _writeTaxonomyOrRef(builder, tax, 'taxonomy', tPath, ctx);
      }
    });
  }

  static void _writeTaxonomyOrRef(
    XmlBuilder builder,
    Taxonomy tax,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.emittedTaxonomyPath[tax];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.emittedTaxonomyPath[tax] = curPath;
    ctx.refTargetPaths['taxonomy:${tax.id}'] = curPath;
    final taxSiblingCounts = <String, int>{};
    void countTaxTag(String t) => taxSiblingCounts[t] = (taxSiblingCounts[t] ?? 0) + 1;

    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      countTaxTag('id');
      _XmlCodecHelpers._elText(builder, 'id', tax.id);
      countTaxTag('name');
      _XmlCodecHelpers._elText(builder, 'name', tax.name);
      if (tax.source != null && tax.source!.isNotEmpty) {
        countTaxTag('source');
        _XmlCodecHelpers._elText(builder, 'source', tax.source!);
      }
      if (tax.dimensions.isNotEmpty) {
        countTaxTag('dimensions');
        builder.element('dimensions', nest: () {
          for (final d in tax.dimensions) {
            _XmlCodecHelpers._elText(builder, 'string', d);
          }
        });
      }
      countTaxTag('root');
      _writeClassificationOrRef(
        builder,
        tax.id,
        tax.root,
        'root',
        [...curPath, 'root'],
        null,
        ctx,
      );
      _writePreservedChildren(
        builder,
        tax.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: taxSiblingCounts,
        ctx: ctx,
      );
    });
  }

  static void _writePropertiesOrRef(
    XmlBuilder builder,
    String tagName,
    List<String> curPath,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.refTargetPaths['section:properties'];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }
    ctx.refTargetPaths['section:properties'] = curPath;
    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      for (final entry in ctx.client.properties.entries) {
        builder.element('entry', nest: () {
          _XmlCodecHelpers._elText(builder, 'string', entry.key);
          _XmlCodecHelpers._elText(builder, 'string', entry.value);
        });
      }
    });
  }

  static void _writeUnits(
    XmlBuilder builder,
    List<TransactionUnit> units,
    List<String> unitsPath,
    _XmlEncodeContext ctx,
  ) {
    if (units.isEmpty) return;
    builder.element('units', nest: () {
      for (int k = 0; k < units.length; k++) {
        final u = units[k];
        final unitPath = [...unitsPath, _XmlCodecHelpers._xpathSeg('unit', k)];
        final unitSiblingCounts = <String, int>{'amount': 1};
        builder.element('unit', attributes: {'type': u.xmlType}, nest: () {
          builder.element('amount', attributes: {
            'currency': u.currencyCode,
            'amount': u.amountRaw.toString(),
          });
          if (u.forexCurrencyCode != null && u.forexAmountRaw != null) {
            unitSiblingCounts['forex'] = 1;
            builder.element('forex', attributes: {
              'currency': u.forexCurrencyCode!,
              'amount': u.forexAmountRaw!.toString(),
            });
          }
          if (u.exchangeRate != null) {
            unitSiblingCounts['exchangeRate'] = 1;
            _XmlCodecHelpers._elText(builder, 'exchangeRate', u.exchangeRate.toString());
          }
          _writePreservedChildren(
            builder,
            u.preservedChildrenXml,
            parentPath: unitPath,
            parentSiblingCounts: unitSiblingCounts,
            ctx: ctx,
          );
        });
      }
    });
  }

  static void _writeCrossEntry(
    XmlBuilder builder,
    CrossEntryRef cross,
    List<String> curPath,
    _XmlEncodeContext ctx,
  ) {
    final key = _crossEntryKey(cross);
    final cls = switch (cross.type) {
      CrossEntryType.buySell => 'buysell',
      CrossEntryType.accountTransfer => 'account-transfer',
      CrossEntryType.portfolioTransfer => 'portfolio-transfer',
    };

    if (ctx.emittedCrossEntryPath.containsKey(key)) {
      builder.element('crossEntry', attributes: {
        'class': cls,
        'reference': _XmlCodecHelpers._relPath(curPath, ctx.emittedCrossEntryPath[key]!),
      });
      return;
    }

    ctx.emittedCrossEntryPath[key] = curPath;
    final crossSiblingCounts = <String, int>{};
    void countCrossTag(String t) => crossSiblingCounts[t] = (crossSiblingCounts[t] ?? 0) + 1;

    builder.element('crossEntry', attributes: {'class': cls}, nest: () {
      if (cross.type == CrossEntryType.buySell) {
        final port = cross.portfolioUuid != null ? ctx.portfolioByUuid[cross.portfolioUuid!] : null;
        if (port != null) {
          countCrossTag('portfolio');
          _writePortfolioOrRef(builder, port, 'portfolio', [...curPath, 'portfolio'], ctx);
        }
        final portTx = cross.portfolioTransactionUuid != null
            ? ctx.portfolioTxByUuid[cross.portfolioTransactionUuid!]
            : null;
        if (portTx != null) {
          countCrossTag('portfolioTransaction');
          _writePortfolioTxOrRef(
            builder,
            portTx,
            'portfolioTransaction',
            [...curPath, 'portfolioTransaction'],
            ctx,
          );
        }
        final acc = cross.accountUuid != null ? ctx.accountByUuid[cross.accountUuid!] : null;
        if (acc != null) {
          countCrossTag('account');
          _writeAccountOrRef(builder, acc, 'account', [...curPath, 'account'], ctx);
        }
        final accTx = cross.accountTransactionUuid != null
            ? ctx.accountTxByUuid[cross.accountTransactionUuid!]
            : null;
        if (accTx != null) {
          countCrossTag('accountTransaction');
          _writeAccountTxOrRef(
            builder,
            accTx,
            'accountTransaction',
            [...curPath, 'accountTransaction'],
            ctx,
          );
        }
      } else if (cross.type == CrossEntryType.accountTransfer) {
        final accFrom =
            cross.accountFromUuid != null ? ctx.accountByUuid[cross.accountFromUuid!] : null;
        if (accFrom != null) {
          countCrossTag('accountFrom');
          _writeAccountOrRef(builder, accFrom, 'accountFrom', [...curPath, 'accountFrom'], ctx);
        }
        final txFrom =
            cross.accountFromTxUuid != null ? ctx.accountTxByUuid[cross.accountFromTxUuid!] : null;
        if (txFrom != null) {
          countCrossTag('transactionFrom');
          _writeAccountTxOrRef(
            builder,
            txFrom,
            'transactionFrom',
            [...curPath, 'transactionFrom'],
            ctx,
          );
        }
        final accTo = cross.accountToUuid != null ? ctx.accountByUuid[cross.accountToUuid!] : null;
        if (accTo != null) {
          countCrossTag('accountTo');
          _writeAccountOrRef(builder, accTo, 'accountTo', [...curPath, 'accountTo'], ctx);
        }
        final txTo =
            cross.accountToTxUuid != null ? ctx.accountTxByUuid[cross.accountToTxUuid!] : null;
        if (txTo != null) {
          countCrossTag('transactionTo');
          _writeAccountTxOrRef(
            builder,
            txTo,
            'transactionTo',
            [...curPath, 'transactionTo'],
            ctx,
          );
        }
      } else if (cross.type == CrossEntryType.portfolioTransfer) {
        final portFrom =
            cross.portfolioFromUuid != null ? ctx.portfolioByUuid[cross.portfolioFromUuid!] : null;
        if (portFrom != null) {
          countCrossTag('portfolioFrom');
          _writePortfolioOrRef(
            builder,
            portFrom,
            'portfolioFrom',
            [...curPath, 'portfolioFrom'],
            ctx,
          );
        }
        final txFrom = cross.portfolioFromTxUuid != null
            ? ctx.portfolioTxByUuid[cross.portfolioFromTxUuid!]
            : null;
        if (txFrom != null) {
          countCrossTag('transactionFrom');
          _writePortfolioTxOrRef(
            builder,
            txFrom,
            'transactionFrom',
            [...curPath, 'transactionFrom'],
            ctx,
          );
        }
        final portTo =
            cross.portfolioToUuid != null ? ctx.portfolioByUuid[cross.portfolioToUuid!] : null;
        if (portTo != null) {
          countCrossTag('portfolioTo');
          _writePortfolioOrRef(builder, portTo, 'portfolioTo', [...curPath, 'portfolioTo'], ctx);
        }
        final txTo = cross.portfolioToTxUuid != null
            ? ctx.portfolioTxByUuid[cross.portfolioToTxUuid!]
            : null;
        if (txTo != null) {
          countCrossTag('transactionTo');
          _writePortfolioTxOrRef(
            builder,
            txTo,
            'transactionTo',
            [...curPath, 'transactionTo'],
            ctx,
          );
        }
      }
      _writePreservedChildren(
        builder,
        cross.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: crossSiblingCounts,
        ctx: ctx,
      );
    });
  }

  static String _crossEntryKey(CrossEntryRef c) {
    return '${c.type.name}|${c.portfolioTransactionUuid ?? ''}|${c.accountTransactionUuid ?? ''}'
        '|${c.accountFromTxUuid ?? ''}|${c.accountToTxUuid ?? ''}'
        '|${c.portfolioFromTxUuid ?? ''}|${c.portfolioToTxUuid ?? ''}';
  }

  static void _writeClassificationOrRef(
    XmlBuilder builder,
    String taxId,
    Classification cls,
    String tagName,
    List<String> curPath,
    Classification? parentCls,
    _XmlEncodeContext ctx, {
    Map<String, String>? extraAttrs,
  }) {
    final existing = ctx.emittedClassificationPath[cls];
    if (existing != null) {
      builder.element(tagName, attributes: {
        ...?extraAttrs,
        'reference': _XmlCodecHelpers._relPath(curPath, existing),
      });
      return;
    }

    ctx.emittedClassificationPath[cls] = curPath;
    ctx.refTargetPaths['classification:$taxId:${cls.id}'] = curPath;
    final clsSiblingCounts = <String, int>{};
    void countClsTag(String t) => clsSiblingCounts[t] = (clsSiblingCounts[t] ?? 0) + 1;

    builder.element(tagName, attributes: extraAttrs ?? const {}, nest: () {
      countClsTag('id');
      _XmlCodecHelpers._elText(builder, 'id', cls.id);
      countClsTag('name');
      _XmlCodecHelpers._elText(builder, 'name', cls.name);
      if (cls.colorHex != null && cls.colorHex!.isNotEmpty) {
        countClsTag('color');
        _XmlCodecHelpers._elText(builder, 'color', cls.colorHex!);
      }
      if (parentCls != null) {
        countClsTag('parent');
        final grandParent = ctx.classificationParent[parentCls];
        _writeClassificationOrRef(
          builder,
          taxId,
          parentCls,
          'parent',
          [...curPath, 'parent'],
          grandParent,
          ctx,
        );
      }
      countClsTag('children');
      builder.element('children', nest: () {
        for (int i = 0; i < cls.children.length; i++) {
          final cPath = [...curPath, 'children', _XmlCodecHelpers._xpathSeg('classification', i)];
          _writeClassificationOrRef(
            builder,
            taxId,
            cls.children[i],
            'classification',
            cPath,
            cls,
            ctx,
          );
        }
      });
      countClsTag('assignments');
      builder.element('assignments', nest: () {
        int emittedIdx = 0;
        for (int i = 0; i < cls.assignments.length; i++) {
          final a = cls.assignments[i];
          final isAccount = a.vehicleType == InvestmentVehicleType.account;
          final acc = isAccount ? ctx.accountByUuid[a.vehicleUuid] : null;
          final sec = isAccount ? null : ctx.securityByUuid[a.vehicleUuid];
          if (acc == null && sec == null) continue;
          final aPath = [
            ...curPath,
            'assignments',
            _XmlCodecHelpers._xpathSeg('assignment', emittedIdx++),
          ];
          final assignSiblingCounts = <String, int>{
            'investmentVehicle': 1,
            'weight': 1,
            'rank': 1,
          };
          builder.element('assignment', nest: () {
            final ivPath = [...aPath, 'investmentVehicle'];
            if (acc != null) {
              _writeAccountOrRef(
                builder,
                acc,
                'investmentVehicle',
                ivPath,
                ctx,
                extraAttrs: const {'class': 'account'},
              );
            } else {
              _writeSecurityOrRef(
                builder,
                sec!,
                'investmentVehicle',
                ivPath,
                ctx,
                extraAttrs: const {'class': 'security'},
              );
            }
            _XmlCodecHelpers._elText(builder, 'weight', a.weight.toString());
            _XmlCodecHelpers._elText(builder, 'rank', a.rank.toString());
            _writePreservedChildren(
              builder,
              a.preservedChildrenXml,
              parentPath: aPath,
              parentSiblingCounts: assignSiblingCounts,
              ctx: ctx,
            );
          });
        }
      });
      countClsTag('weight');
      _XmlCodecHelpers._elText(builder, 'weight', cls.weight.toString());
      countClsTag('rank');
      _XmlCodecHelpers._elText(builder, 'rank', cls.rank.toString());
      if (cls.note != null && cls.note!.isNotEmpty) {
        countClsTag('note');
        _XmlCodecHelpers._elText(builder, 'note', cls.note!);
      }
      _writePreservedChildren(
        builder,
        cls.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: clsSiblingCounts,
        ctx: ctx,
      );
    });
  }
}
