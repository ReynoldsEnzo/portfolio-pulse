part of '../portfolio_xml_codec.dart';

class _XmlEncoder {
  static String encodeXml(PortfolioClient client, {bool includeCachedQuotes = true}) {
    // Precompute canonical XStream paths for all referencable domain objects
    final refTargetPaths = <String, List<String>>{
      'client': const [],
      'section:securities': const ['securities'],
      'section:watchlists': const ['watchlists'],
      'section:accounts': const ['accounts'],
      'section:portfolios': const ['portfolios'],
      'section:plans': const ['plans'],
      'section:taxonomies': const ['taxonomies'],
      'section:properties': const ['properties'],
    };

    final secPath = <String, List<String>>{};
    for (int i = 0; i < client.securities.length; i++) {
      final sec = client.securities[i];
      final path = ['securities', _XmlCodecHelpers._xpathSeg('security', i)];
      secPath[sec.uuid] = path;
      refTargetPaths['security:${sec.uuid}'] = path;
      refTargetPaths['security-prices:${sec.uuid}'] = [...path, 'prices'];
      if (sec.latestForEncoding(includeCached: includeCachedQuotes) != null) {
        refTargetPaths['security-latest:${sec.uuid}'] = [...path, 'latest'];
      }
    }

    for (int i = 0; i < client.watchlists.length; i++) {
      refTargetPaths['watchlist:$i'] = ['watchlists', _XmlCodecHelpers._xpathSeg('watchlist', i)];
    }

    final accPath = <String, List<String>>{};
    final accTxPath = <String, List<String>>{};
    for (int i = 0; i < client.accounts.length; i++) {
      final acc = client.accounts[i];
      final aSeg = _XmlCodecHelpers._xpathSeg('account', i);
      final aPath = ['accounts', aSeg];
      accPath[acc.uuid] = aPath;
      refTargetPaths['account:${acc.uuid}'] = aPath;
      refTargetPaths['account-transactions:${acc.uuid}'] = [...aPath, 'transactions'];
      for (int j = 0; j < acc.transactions.length; j++) {
        final tPath = [
          'accounts',
          aSeg,
          'transactions',
          _XmlCodecHelpers._xpathSeg('account-transaction', j),
        ];
        accTxPath[acc.transactions[j].uuid] = tPath;
        refTargetPaths['account-transaction:${acc.transactions[j].uuid}'] = tPath;
      }
    }

    final portPath = <String, List<String>>{};
    final portTxPath = <String, List<String>>{};
    for (int i = 0; i < client.portfolios.length; i++) {
      final port = client.portfolios[i];
      final pSeg = _XmlCodecHelpers._xpathSeg('portfolio', i);
      final pPath = ['portfolios', pSeg];
      portPath[port.uuid] = pPath;
      refTargetPaths['portfolio:${port.uuid}'] = pPath;
      refTargetPaths['portfolio-transactions:${port.uuid}'] = [...pPath, 'transactions'];
      for (int j = 0; j < port.transactions.length; j++) {
        final tPath = [
          'portfolios',
          pSeg,
          'transactions',
          _XmlCodecHelpers._xpathSeg('portfolio-transaction', j),
        ];
        portTxPath[port.transactions[j].uuid] = tPath;
        refTargetPaths['portfolio-transaction:${port.transactions[j].uuid}'] = tPath;
      }
    }

    for (int i = 0; i < client.plans.length; i++) {
      refTargetPaths['plan:$i'] = ['plans', _XmlCodecHelpers._xpathSeg('plan', i)];
    }

    void indexClassification(String taxId, Classification cls, List<String> path) {
      refTargetPaths['classification:$taxId:${cls.id}'] = path;
      for (int i = 0; i < cls.children.length; i++) {
        indexClassification(
          taxId,
          cls.children[i],
          [...path, 'children', _XmlCodecHelpers._xpathSeg('classification', i)],
        );
      }
    }

    for (int i = 0; i < client.taxonomies.length; i++) {
      final tax = client.taxonomies[i];
      final tPath = ['taxonomies', _XmlCodecHelpers._xpathSeg('taxonomy', i)];
      refTargetPaths['taxonomy:${tax.id}'] = tPath;
      indexClassification(tax.id, tax.root, [...tPath, 'root']);
    }

    // Index all internal preserved anchors before emitting so forward references
    // between preserved fragments can be materialized safely on first use.
    final anchorElements = <String, XmlElement>{};
    _indexAllPreservedAnchors(
      client,
      anchorElements,
      includeCachedQuotes: includeCachedQuotes,
    );
    final emittedAnchorPaths = <String, List<String>>{};

    // Track first emitted crossEntry path so paired transaction references it cleanly
    final emittedCrossEntryPath = <String, List<String>>{};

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
            _writeSecurities(
              builder,
              client,
              secPath,
              refTargetPaths,
              emittedAnchorPaths,
              anchorElements,
              includeCachedQuotes: includeCachedQuotes,
            );
          case 'watchlists':
            rootSiblingCounts['watchlists'] = (rootSiblingCounts['watchlists'] ?? 0) + 1;
            _writeWatchlists(
              builder,
              client,
              secPath,
              refTargetPaths,
              emittedAnchorPaths,
              anchorElements,
            );
          case 'accounts':
            rootSiblingCounts['accounts'] = (rootSiblingCounts['accounts'] ?? 0) + 1;
            _writeAccounts(
              builder,
              client,
              secPath,
              accPath,
              portPath,
              accTxPath,
              portTxPath,
              emittedCrossEntryPath,
              refTargetPaths,
              emittedAnchorPaths,
              anchorElements,
            );
          case 'portfolios':
            rootSiblingCounts['portfolios'] = (rootSiblingCounts['portfolios'] ?? 0) + 1;
            _writePortfolios(
              builder,
              client,
              secPath,
              accPath,
              portPath,
              accTxPath,
              portTxPath,
              emittedCrossEntryPath,
              refTargetPaths,
              emittedAnchorPaths,
              anchorElements,
            );
          case 'plans':
            rootSiblingCounts['plans'] = (rootSiblingCounts['plans'] ?? 0) + 1;
            _writePlans(
              builder,
              client,
              secPath,
              portPath,
              accPath,
              portTxPath,
              accTxPath,
              refTargetPaths,
              emittedAnchorPaths,
              anchorElements,
            );
          case 'taxonomies':
            rootSiblingCounts['taxonomies'] = (rootSiblingCounts['taxonomies'] ?? 0) + 1;
            _writeTaxonomies(
              builder,
              client,
              secPath,
              accPath,
              refTargetPaths,
              emittedAnchorPaths,
              anchorElements,
            );
          case 'properties':
            rootSiblingCounts['properties'] = (rootSiblingCounts['properties'] ?? 0) + 1;
            _writeProperties(builder, client);
          default:
            final rawXml = client.preservedSections[section];
            if (rawXml != null) {
              _XmlCodecHelpers._appendRawXml(
                builder,
                rawXml,
                parentPath: const [],
                parentSiblingCounts: rootSiblingCounts,
                refTargetPaths: refTargetPaths,
                emittedAnchorPaths: emittedAnchorPaths,
                anchorElements: anchorElements,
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

    void indexCls(Classification cls) {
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
    required Map<String, List<String>> refTargetPaths,
    required Map<String, List<String>> emittedAnchorPaths,
    required Map<String, XmlElement> anchorElements,
  }) {
    for (final rawXml in preservedChildrenXml) {
      _XmlCodecHelpers._appendRawXml(
        builder,
        rawXml,
        parentPath: parentPath,
        parentSiblingCounts: parentSiblingCounts,
        refTargetPaths: refTargetPaths,
        emittedAnchorPaths: emittedAnchorPaths,
        anchorElements: anchorElements,
      );
    }
  }

  static void _writeSecurities(
    XmlBuilder builder,
    PortfolioClient client,
    Map<String, List<String>> secPath,
    Map<String, List<String>> refTargetPaths,
    Map<String, List<String>> emittedAnchorPaths,
    Map<String, XmlElement> anchorElements, {
    bool includeCachedQuotes = true,
  }) {
    builder.element('securities', nest: () {
      for (final sec in client.securities) {
        final curSecPath = secPath[sec.uuid]!;
        final secSiblingCounts = <String, int>{};
        void countTag(String t) => secSiblingCounts[t] = (secSiblingCounts[t] ?? 0) + 1;

        builder.element('security', nest: () {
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
          final encPrices = sec.pricesForEncoding(includeCached: includeCachedQuotes);
          final encLatest = sec.latestForEncoding(includeCached: includeCachedQuotes);
          final encUpdatedAt = sec.updatedAtForEncoding(includeCached: includeCachedQuotes);
          countTag('prices');
          builder.element('prices', nest: () {
            for (final p in encPrices) {
              builder.element('price', attributes: {
                't': _XmlCodecHelpers._formatIsoDate(p.date),
                'v': p.valueRaw.toString(),
              });
            }
          });
          if (encLatest != null) {
            countTag('latest');
            final latestPath = [...curSecPath, 'latest'];
            final latestSiblingCounts = <String, int>{'high': 1, 'low': 1, 'volume': 1};
            builder.element('latest', attributes: {
              't': _XmlCodecHelpers._formatIsoDate(encLatest.date),
              'v': encLatest.valueRaw.toString(),
            }, nest: () {
              _XmlCodecHelpers._elText(builder, 'high', encLatest.highRaw.toString());
              _XmlCodecHelpers._elText(builder, 'low', encLatest.lowRaw.toString());
              _XmlCodecHelpers._elText(builder, 'volume', encLatest.volume.toString());
              _writePreservedChildren(
                builder,
                encLatest.preservedChildrenXml,
                parentPath: latestPath,
                parentSiblingCounts: latestSiblingCounts,
                refTargetPaths: refTargetPaths,
                emittedAnchorPaths: emittedAnchorPaths,
                anchorElements: anchorElements,
              );
            });
          }
          if (sec.events.isNotEmpty) {
            countTag('events');
            final eventsPath = [...curSecPath, 'events'];
            builder.element('events', nest: () {
              for (int k = 0; k < sec.events.length; k++) {
                final ev = sec.events[k];
                final evPath = [...eventsPath, _XmlCodecHelpers._xpathSeg('event', k)];
                final evSiblingCounts = <String, int>{};
                final evAttrs = <String, String>{
                  if (ev.xmlClass != null && ev.xmlClass!.isNotEmpty) 'class': ev.xmlClass!,
                };
                builder.element('event', attributes: evAttrs, nest: () {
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
                    refTargetPaths: refTargetPaths,
                    emittedAnchorPaths: emittedAnchorPaths,
                    anchorElements: anchorElements,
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
            parentPath: curSecPath,
            parentSiblingCounts: secSiblingCounts,
            refTargetPaths: refTargetPaths,
            emittedAnchorPaths: emittedAnchorPaths,
            anchorElements: anchorElements,
          );
        });
      }
    });
  }

  static void _writeWatchlists(
    XmlBuilder builder,
    PortfolioClient client,
    Map<String, List<String>> secPath,
    Map<String, List<String>> refTargetPaths,
    Map<String, List<String>> emittedAnchorPaths,
    Map<String, XmlElement> anchorElements,
  ) {
    builder.element('watchlists', nest: () {
      for (int i = 0; i < client.watchlists.length; i++) {
        final wl = client.watchlists[i];
        final curWlPath = ['watchlists', _XmlCodecHelpers._xpathSeg('watchlist', i)];
        final wlSecsPath = [...curWlPath, 'securities'];
        final wlSiblingCounts = <String, int>{'name': 1, 'securities': 1};
        builder.element('watchlist', nest: () {
          _XmlCodecHelpers._elText(builder, 'name', wl.name);
          builder.element('securities', nest: () {
            int idx = 0;
            for (final sUuid in wl.securityUuids) {
              final target = secPath[sUuid];
              if (target == null) continue;
              final cur = [...wlSecsPath, _XmlCodecHelpers._xpathSeg('security', idx++)];
              builder.element('security', attributes: {
                'reference': _XmlCodecHelpers._relPath(cur, target),
              });
            }
          });
          _writePreservedChildren(
            builder,
            wl.preservedChildrenXml,
            parentPath: curWlPath,
            parentSiblingCounts: wlSiblingCounts,
            refTargetPaths: refTargetPaths,
            emittedAnchorPaths: emittedAnchorPaths,
            anchorElements: anchorElements,
          );
        });
      }
    });
  }

  static void _writeAccounts(
    XmlBuilder builder,
    PortfolioClient client,
    Map<String, List<String>> secPath,
    Map<String, List<String>> accPath,
    Map<String, List<String>> portPath,
    Map<String, List<String>> accTxPath,
    Map<String, List<String>> portTxPath,
    Map<String, List<String>> emittedCrossEntryPath,
    Map<String, List<String>> refTargetPaths,
    Map<String, List<String>> emittedAnchorPaths,
    Map<String, XmlElement> anchorElements,
  ) {
    builder.element('accounts', nest: () {
      for (int i = 0; i < client.accounts.length; i++) {
        final acc = client.accounts[i];
        final aSeg = _XmlCodecHelpers._xpathSeg('account', i);
        final curAccPath = ['accounts', aSeg];
        final accSiblingCounts = <String, int>{};
        void countAccTag(String t) => accSiblingCounts[t] = (accSiblingCounts[t] ?? 0) + 1;

        builder.element('account', nest: () {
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
          builder.element('transactions', nest: () {
            for (int j = 0; j < acc.transactions.length; j++) {
              final tx = acc.transactions[j];
              final txPath = ['accounts', aSeg, 'transactions', _XmlCodecHelpers._xpathSeg('account-transaction', j)];
              final txSiblingCounts = <String, int>{};
              void countTxTag(String t) => txSiblingCounts[t] = (txSiblingCounts[t] ?? 0) + 1;

              builder.element('account-transaction', nest: () {
                countTxTag('uuid');
                _XmlCodecHelpers._elText(builder, 'uuid', tx.uuid);
                countTxTag('date');
                _XmlCodecHelpers._elText(builder, 'date', _XmlCodecHelpers._formatTxDate(tx.date));
                countTxTag('currencyCode');
                _XmlCodecHelpers._elText(builder, 'currencyCode', tx.currencyCode);
                countTxTag('amount');
                _XmlCodecHelpers._elText(builder, 'amount', tx.amountRaw.toString());
                if (tx.securityUuid != null && secPath.containsKey(tx.securityUuid)) {
                  countTxTag('security');
                  builder.element('security', attributes: {
                    'reference': _XmlCodecHelpers._relPath([...txPath, 'security'], secPath[tx.securityUuid!]!),
                  });
                }
                if (tx.crossEntry != null) {
                  countTxTag('crossEntry');
                  _writeCrossEntry(
                    builder,
                    tx.crossEntry!,
                    [...txPath, 'crossEntry'],
                    accPath,
                    portPath,
                    accTxPath,
                    portTxPath,
                    emittedCrossEntryPath,
                    refTargetPaths,
                    emittedAnchorPaths,
                    anchorElements,
                  );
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
                  _writeUnits(
                    builder,
                    tx.units,
                    [...txPath, 'units'],
                    refTargetPaths,
                    emittedAnchorPaths,
                    anchorElements,
                  );
                }
                if (tx.updatedAt != null) {
                  countTxTag('updatedAt');
                  _XmlCodecHelpers._elText(builder, 'updatedAt', _XmlCodecHelpers._formatIsoDateTimeUtc(tx.updatedAt!));
                }
                countTxTag('type');
                _XmlCodecHelpers._elText(builder, 'type', tx.type.xmlName);
                _writePreservedChildren(
                  builder,
                  tx.preservedChildrenXml,
                  parentPath: txPath,
                  parentSiblingCounts: txSiblingCounts,
                  refTargetPaths: refTargetPaths,
                  emittedAnchorPaths: emittedAnchorPaths,
                  anchorElements: anchorElements,
                );
              });
            }
          });
          if (acc.updatedAt != null) {
            countAccTag('updatedAt');
            _XmlCodecHelpers._elText(builder, 'updatedAt', _XmlCodecHelpers._formatIsoDateTimeUtc(acc.updatedAt!));
          }
          _writePreservedChildren(
            builder,
            acc.preservedChildrenXml,
            parentPath: curAccPath,
            parentSiblingCounts: accSiblingCounts,
            refTargetPaths: refTargetPaths,
            emittedAnchorPaths: emittedAnchorPaths,
            anchorElements: anchorElements,
          );
        });
      }
    });
  }

  static void _writePortfolios(
    XmlBuilder builder,
    PortfolioClient client,
    Map<String, List<String>> secPath,
    Map<String, List<String>> accPath,
    Map<String, List<String>> portPath,
    Map<String, List<String>> accTxPath,
    Map<String, List<String>> portTxPath,
    Map<String, List<String>> emittedCrossEntryPath,
    Map<String, List<String>> refTargetPaths,
    Map<String, List<String>> emittedAnchorPaths,
    Map<String, XmlElement> anchorElements,
  ) {
    builder.element('portfolios', nest: () {
      for (int i = 0; i < client.portfolios.length; i++) {
        final port = client.portfolios[i];
        final pSeg = _XmlCodecHelpers._xpathSeg('portfolio', i);
        final curPortPath = ['portfolios', pSeg];
        final portSiblingCounts = <String, int>{};
        void countPortTag(String t) => portSiblingCounts[t] = (portSiblingCounts[t] ?? 0) + 1;

        builder.element('portfolio', nest: () {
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
              accPath.containsKey(port.referenceAccountUuid)) {
            countPortTag('referenceAccount');
            builder.element('referenceAccount', attributes: {
              'reference': _XmlCodecHelpers._relPath(
                ['portfolios', pSeg, 'referenceAccount'],
                accPath[port.referenceAccountUuid!]!,
              ),
            });
          }
          countPortTag('transactions');
          builder.element('transactions', nest: () {
            for (int j = 0; j < port.transactions.length; j++) {
              final tx = port.transactions[j];
              final txPath = [
                'portfolios',
                pSeg,
                'transactions',
                _XmlCodecHelpers._xpathSeg('portfolio-transaction', j),
              ];
              final txSiblingCounts = <String, int>{};
              void countTxTag(String t) => txSiblingCounts[t] = (txSiblingCounts[t] ?? 0) + 1;

              builder.element('portfolio-transaction', nest: () {
                countTxTag('uuid');
                _XmlCodecHelpers._elText(builder, 'uuid', tx.uuid);
                countTxTag('date');
                _XmlCodecHelpers._elText(builder, 'date', _XmlCodecHelpers._formatTxDate(tx.date));
                countTxTag('currencyCode');
                _XmlCodecHelpers._elText(builder, 'currencyCode', tx.currencyCode);
                countTxTag('amount');
                _XmlCodecHelpers._elText(builder, 'amount', tx.amountRaw.toString());
                if (secPath.containsKey(tx.securityUuid)) {
                  countTxTag('security');
                  builder.element('security', attributes: {
                    'reference': _XmlCodecHelpers._relPath([...txPath, 'security'], secPath[tx.securityUuid]!),
                  });
                }
                if (tx.crossEntry != null) {
                  countTxTag('crossEntry');
                  _writeCrossEntry(
                    builder,
                    tx.crossEntry!,
                    [...txPath, 'crossEntry'],
                    accPath,
                    portPath,
                    accTxPath,
                    portTxPath,
                    emittedCrossEntryPath,
                    refTargetPaths,
                    emittedAnchorPaths,
                    anchorElements,
                  );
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
                  _writeUnits(
                    builder,
                    tx.units,
                    [...txPath, 'units'],
                    refTargetPaths,
                    emittedAnchorPaths,
                    anchorElements,
                  );
                }
                if (tx.updatedAt != null) {
                  countTxTag('updatedAt');
                  _XmlCodecHelpers._elText(builder, 'updatedAt', _XmlCodecHelpers._formatIsoDateTimeUtc(tx.updatedAt!));
                }
                countTxTag('type');
                _XmlCodecHelpers._elText(builder, 'type', tx.type.xmlName);
                _writePreservedChildren(
                  builder,
                  tx.preservedChildrenXml,
                  parentPath: txPath,
                  parentSiblingCounts: txSiblingCounts,
                  refTargetPaths: refTargetPaths,
                  emittedAnchorPaths: emittedAnchorPaths,
                  anchorElements: anchorElements,
                );
              });
            }
          });
          if (port.updatedAt != null) {
            countPortTag('updatedAt');
            _XmlCodecHelpers._elText(builder, 'updatedAt', _XmlCodecHelpers._formatIsoDateTimeUtc(port.updatedAt!));
          }
          _writePreservedChildren(
            builder,
            port.preservedChildrenXml,
            parentPath: curPortPath,
            parentSiblingCounts: portSiblingCounts,
            refTargetPaths: refTargetPaths,
            emittedAnchorPaths: emittedAnchorPaths,
            anchorElements: anchorElements,
          );
        });
      }
    });
  }

  static void _writePlans(
    XmlBuilder builder,
    PortfolioClient client,
    Map<String, List<String>> secPath,
    Map<String, List<String>> portPath,
    Map<String, List<String>> accPath,
    Map<String, List<String>> portTxPath,
    Map<String, List<String>> accTxPath,
    Map<String, List<String>> refTargetPaths,
    Map<String, List<String>> emittedAnchorPaths,
    Map<String, XmlElement> anchorElements,
  ) {
    builder.element('plans', nest: () {
      for (int i = 0; i < client.plans.length; i++) {
        final plan = client.plans[i];
        final pPath = ['plans', _XmlCodecHelpers._xpathSeg('plan', i)];
        final planSiblingCounts = <String, int>{};
        void countPlanTag(String t) => planSiblingCounts[t] = (planSiblingCounts[t] ?? 0) + 1;

        builder.element('plan', nest: () {
          countPlanTag('name');
          _XmlCodecHelpers._elText(builder, 'name', plan.name);
          if (plan.note != null && plan.note!.isNotEmpty) {
            countPlanTag('note');
            _XmlCodecHelpers._elText(builder, 'note', plan.note!);
          }
          if (plan.securityUuid != null && secPath.containsKey(plan.securityUuid)) {
            countPlanTag('security');
            builder.element('security', attributes: {
              'reference': _XmlCodecHelpers._relPath([...pPath, 'security'], secPath[plan.securityUuid!]!),
            });
          }
          if (plan.portfolioUuid != null && portPath.containsKey(plan.portfolioUuid)) {
            countPlanTag('portfolio');
            builder.element('portfolio', attributes: {
              'reference': _XmlCodecHelpers._relPath([...pPath, 'portfolio'], portPath[plan.portfolioUuid!]!),
            });
          }
          if (plan.accountUuid != null && accPath.containsKey(plan.accountUuid)) {
            countPlanTag('account');
            builder.element('account', attributes: {
              'reference': _XmlCodecHelpers._relPath([...pPath, 'account'], accPath[plan.accountUuid!]!),
            });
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
              final target = portTxPath[txId] ?? accTxPath[txId];
              if (target == null) continue;
              final tag =
                  portTxPath.containsKey(txId) ? 'portfolio-transaction' : 'account-transaction';
              final tagIdx = tagCounts[tag] ?? 0;
              tagCounts[tag] = tagIdx + 1;
              final cur = [...pPath, 'transactions', _XmlCodecHelpers._xpathSeg(tag, tagIdx)];
              builder.element(tag, attributes: {'reference': _XmlCodecHelpers._relPath(cur, target)});
            }
          });
          _writePreservedChildren(
            builder,
            plan.preservedChildrenXml,
            parentPath: pPath,
            parentSiblingCounts: planSiblingCounts,
            refTargetPaths: refTargetPaths,
            emittedAnchorPaths: emittedAnchorPaths,
            anchorElements: anchorElements,
          );
        });
      }
    });
  }

  static void _writeTaxonomies(
    XmlBuilder builder,
    PortfolioClient client,
    Map<String, List<String>> secPath,
    Map<String, List<String>> accPath,
    Map<String, List<String>> refTargetPaths,
    Map<String, List<String>> emittedAnchorPaths,
    Map<String, XmlElement> anchorElements,
  ) {
    builder.element('taxonomies', nest: () {
      for (int i = 0; i < client.taxonomies.length; i++) {
        final tax = client.taxonomies[i];
        final tPath = ['taxonomies', _XmlCodecHelpers._xpathSeg('taxonomy', i)];
        final taxSiblingCounts = <String, int>{};
        void countTaxTag(String t) => taxSiblingCounts[t] = (taxSiblingCounts[t] ?? 0) + 1;

        builder.element('taxonomy', nest: () {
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
          _writeClassification(
            builder,
            tax.root,
            'root',
            [...tPath, 'root'],
            null,
            secPath,
            accPath,
            refTargetPaths,
            emittedAnchorPaths,
            anchorElements,
          );
          _writePreservedChildren(
            builder,
            tax.preservedChildrenXml,
            parentPath: tPath,
            parentSiblingCounts: taxSiblingCounts,
            refTargetPaths: refTargetPaths,
            emittedAnchorPaths: emittedAnchorPaths,
            anchorElements: anchorElements,
          );
        });
      }
    });
  }

  static void _writeProperties(XmlBuilder builder, PortfolioClient client) {
    builder.element('properties', nest: () {
      for (final entry in client.properties.entries) {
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
    Map<String, List<String>> refTargetPaths,
    Map<String, List<String>> emittedAnchorPaths,
    Map<String, XmlElement> anchorElements,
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
            refTargetPaths: refTargetPaths,
            emittedAnchorPaths: emittedAnchorPaths,
            anchorElements: anchorElements,
          );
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
    Map<String, List<String>> refTargetPaths,
    Map<String, List<String>> emittedAnchorPaths,
    Map<String, XmlElement> anchorElements,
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
        'reference': _XmlCodecHelpers._relPath(curPath, emittedCrossEntryPath[key]!),
      });
      return;
    }

    emittedCrossEntryPath[key] = curPath;
    final crossSiblingCounts = <String, int>{};
    void countCrossTag(String t) => crossSiblingCounts[t] = (crossSiblingCounts[t] ?? 0) + 1;

    builder.element('crossEntry', attributes: {'class': cls}, nest: () {
      if (cross.type == CrossEntryType.buySell) {
        if (cross.portfolioUuid != null && portPath.containsKey(cross.portfolioUuid)) {
          countCrossTag('portfolio');
          builder.element('portfolio', attributes: {
            'reference': _XmlCodecHelpers._relPath([...curPath, 'portfolio'], portPath[cross.portfolioUuid!]!),
          });
        }
        if (cross.portfolioTransactionUuid != null &&
            portTxPath.containsKey(cross.portfolioTransactionUuid)) {
          countCrossTag('portfolioTransaction');
          builder.element('portfolioTransaction', attributes: {
            'reference': _XmlCodecHelpers._relPath(
              [...curPath, 'portfolioTransaction'],
              portTxPath[cross.portfolioTransactionUuid!]!,
            ),
          });
        }
        if (cross.accountUuid != null && accPath.containsKey(cross.accountUuid)) {
          countCrossTag('account');
          builder.element('account', attributes: {
            'reference': _XmlCodecHelpers._relPath([...curPath, 'account'], accPath[cross.accountUuid!]!),
          });
        }
        if (cross.accountTransactionUuid != null &&
            accTxPath.containsKey(cross.accountTransactionUuid)) {
          countCrossTag('accountTransaction');
          builder.element('accountTransaction', attributes: {
            'reference': _XmlCodecHelpers._relPath(
              [...curPath, 'accountTransaction'],
              accTxPath[cross.accountTransactionUuid!]!,
            ),
          });
        }
      } else if (cross.type == CrossEntryType.accountTransfer) {
        if (cross.accountFromUuid != null && accPath.containsKey(cross.accountFromUuid)) {
          countCrossTag('accountFrom');
          builder.element('accountFrom', attributes: {
            'reference': _XmlCodecHelpers._relPath([...curPath, 'accountFrom'], accPath[cross.accountFromUuid!]!),
          });
        }
        if (cross.accountFromTxUuid != null && accTxPath.containsKey(cross.accountFromTxUuid)) {
          countCrossTag('transactionFrom');
          builder.element('transactionFrom', attributes: {
            'reference':
                _XmlCodecHelpers._relPath([...curPath, 'transactionFrom'], accTxPath[cross.accountFromTxUuid!]!),
          });
        }
        if (cross.accountToUuid != null && accPath.containsKey(cross.accountToUuid)) {
          countCrossTag('accountTo');
          builder.element('accountTo', attributes: {
            'reference': _XmlCodecHelpers._relPath([...curPath, 'accountTo'], accPath[cross.accountToUuid!]!),
          });
        }
        if (cross.accountToTxUuid != null && accTxPath.containsKey(cross.accountToTxUuid)) {
          countCrossTag('transactionTo');
          builder.element('transactionTo', attributes: {
            'reference':
                _XmlCodecHelpers._relPath([...curPath, 'transactionTo'], accTxPath[cross.accountToTxUuid!]!),
          });
        }
      } else if (cross.type == CrossEntryType.portfolioTransfer) {
        if (cross.portfolioFromUuid != null && portPath.containsKey(cross.portfolioFromUuid)) {
          countCrossTag('portfolioFrom');
          builder.element('portfolioFrom', attributes: {
            'reference':
                _XmlCodecHelpers._relPath([...curPath, 'portfolioFrom'], portPath[cross.portfolioFromUuid!]!),
          });
        }
        if (cross.portfolioFromTxUuid != null &&
            portTxPath.containsKey(cross.portfolioFromTxUuid)) {
          countCrossTag('transactionFrom');
          builder.element('transactionFrom', attributes: {
            'reference':
                _XmlCodecHelpers._relPath([...curPath, 'transactionFrom'], portTxPath[cross.portfolioFromTxUuid!]!),
          });
        }
        if (cross.portfolioToUuid != null && portPath.containsKey(cross.portfolioToUuid)) {
          countCrossTag('portfolioTo');
          builder.element('portfolioTo', attributes: {
            'reference': _XmlCodecHelpers._relPath([...curPath, 'portfolioTo'], portPath[cross.portfolioToUuid!]!),
          });
        }
        if (cross.portfolioToTxUuid != null && portTxPath.containsKey(cross.portfolioToTxUuid)) {
          countCrossTag('transactionTo');
          builder.element('transactionTo', attributes: {
            'reference':
                _XmlCodecHelpers._relPath([...curPath, 'transactionTo'], portTxPath[cross.portfolioToTxUuid!]!),
          });
        }
      }
      _writePreservedChildren(
        builder,
        cross.preservedChildrenXml,
        parentPath: curPath,
        parentSiblingCounts: crossSiblingCounts,
        refTargetPaths: refTargetPaths,
        emittedAnchorPaths: emittedAnchorPaths,
        anchorElements: anchorElements,
      );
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
    Map<String, List<String>> refTargetPaths,
    Map<String, List<String>> emittedAnchorPaths,
    Map<String, XmlElement> anchorElements,
  ) {
    final clsSiblingCounts = <String, int>{};
    void countClsTag(String t) => clsSiblingCounts[t] = (clsSiblingCounts[t] ?? 0) + 1;

    builder.element(tagName, nest: () {
      countClsTag('id');
      _XmlCodecHelpers._elText(builder, 'id', cls.id);
      countClsTag('name');
      _XmlCodecHelpers._elText(builder, 'name', cls.name);
      if (cls.colorHex != null && cls.colorHex!.isNotEmpty) {
        countClsTag('color');
        _XmlCodecHelpers._elText(builder, 'color', cls.colorHex!);
      }
      if (parentPath != null) {
        countClsTag('parent');
        builder.element('parent', attributes: {
          'reference': _XmlCodecHelpers._relPath([...curPath, 'parent'], parentPath),
        });
      }
      countClsTag('children');
      builder.element('children', nest: () {
        for (int i = 0; i < cls.children.length; i++) {
          final cPath = [...curPath, 'children', _XmlCodecHelpers._xpathSeg('classification', i)];
          _writeClassification(
            builder,
            cls.children[i],
            'classification',
            cPath,
            curPath,
            secPath,
            accPath,
            refTargetPaths,
            emittedAnchorPaths,
            anchorElements,
          );
        }
      });
      countClsTag('assignments');
      builder.element('assignments', nest: () {
        int emittedIdx = 0;
        for (int i = 0; i < cls.assignments.length; i++) {
          final a = cls.assignments[i];
          final target = a.vehicleType == InvestmentVehicleType.account
              ? accPath[a.vehicleUuid]
              : secPath[a.vehicleUuid];
          if (target == null) continue;
          final aPath = [...curPath, 'assignments', _XmlCodecHelpers._xpathSeg('assignment', emittedIdx++)];
          final assignSiblingCounts = <String, int>{
            'investmentVehicle': 1,
            'weight': 1,
            'rank': 1,
          };
          builder.element('assignment', nest: () {
            builder.element('investmentVehicle', attributes: {
              'class': a.vehicleType == InvestmentVehicleType.account ? 'account' : 'security',
              'reference': _XmlCodecHelpers._relPath([...aPath, 'investmentVehicle'], target),
            });
            _XmlCodecHelpers._elText(builder, 'weight', a.weight.toString());
            _XmlCodecHelpers._elText(builder, 'rank', a.rank.toString());
            _writePreservedChildren(
              builder,
              a.preservedChildrenXml,
              parentPath: aPath,
              parentSiblingCounts: assignSiblingCounts,
              refTargetPaths: refTargetPaths,
              emittedAnchorPaths: emittedAnchorPaths,
              anchorElements: anchorElements,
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
        refTargetPaths: refTargetPaths,
        emittedAnchorPaths: emittedAnchorPaths,
        anchorElements: anchorElements,
      );
    });
  }

}
