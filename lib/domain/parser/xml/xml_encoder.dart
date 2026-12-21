part of '../portfolio_xml_codec.dart';

class _XmlEncoder {
  static String encodeXml(PortfolioClient client) {
    // Precompute canonical XStream paths for all referencable objects
    final secPath = <String, List<String>>{};
    for (int i = 0; i < client.securities.length; i++) {
      secPath[client.securities[i].uuid] = ['securities', _XmlCodecHelpers._xpathSeg('security', i)];
    }

    final accPath = <String, List<String>>{};
    final accTxPath = <String, List<String>>{};
    for (int i = 0; i < client.accounts.length; i++) {
      final aSeg = _XmlCodecHelpers._xpathSeg('account', i);
      accPath[client.accounts[i].uuid] = ['accounts', aSeg];
      for (int j = 0; j < client.accounts[i].transactions.length; j++) {
        accTxPath[client.accounts[i].transactions[j].uuid] = [
          'accounts',
          aSeg,
          'transactions',
          _XmlCodecHelpers._xpathSeg('account-transaction', j),
        ];
      }
    }

    final portPath = <String, List<String>>{};
    final portTxPath = <String, List<String>>{};
    for (int i = 0; i < client.portfolios.length; i++) {
      final pSeg = _XmlCodecHelpers._xpathSeg('portfolio', i);
      portPath[client.portfolios[i].uuid] = ['portfolios', pSeg];
      for (int j = 0; j < client.portfolios[i].transactions.length; j++) {
        portTxPath[client.portfolios[i].transactions[j].uuid] = [
          'portfolios',
          pSeg,
          'transactions',
          _XmlCodecHelpers._xpathSeg('portfolio-transaction', j),
        ];
      }
    }

    // Track first emitted crossEntry path so paired transaction references it cleanly
    final emittedCrossEntryPath = <String, List<String>>{};

    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element('client', nest: () {
      _XmlCodecHelpers._elText(builder, 'version', client.version.toString());
      _XmlCodecHelpers._elText(builder, 'baseCurrency', client.baseCurrency);

      // 1. Securities
      builder.element('securities', nest: () {
        for (final sec in client.securities) {
          builder.element('security', nest: () {
            _XmlCodecHelpers._elText(builder, 'uuid', sec.uuid);
            if (sec.onlineId != null) _XmlCodecHelpers._elText(builder, 'onlineId', sec.onlineId!);
            _XmlCodecHelpers._elText(builder, 'name', sec.name);
            _XmlCodecHelpers._elText(builder, 'currencyCode', sec.currencyCode);
            if (sec.isin != null && sec.isin!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'isin', sec.isin!);
            if (sec.wkn != null && sec.wkn!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'wkn', sec.wkn!);
            if (sec.tickerSymbol != null && sec.tickerSymbol!.isNotEmpty) {
              _XmlCodecHelpers._elText(builder, 'tickerSymbol', sec.tickerSymbol!);
            }
            if (sec.note != null && sec.note!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'note', sec.note!);
            if (sec.feed != null && sec.feed!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'feed', sec.feed!);
            if (sec.feedUrl != null && sec.feedUrl!.isNotEmpty) {
              _XmlCodecHelpers._elText(builder, 'feedURL', sec.feedUrl!);
            }
            if (sec.latestFeed != null && sec.latestFeed!.isNotEmpty) {
              _XmlCodecHelpers._elText(builder, 'latestFeed', sec.latestFeed!);
            }
            if (sec.latestFeedUrl != null && sec.latestFeedUrl!.isNotEmpty) {
              _XmlCodecHelpers._elText(builder, 'latestFeedURL', sec.latestFeedUrl!);
            }
            builder.element('prices', nest: () {
              for (final p in sec.prices) {
                builder.element('price', attributes: {
                  't': _XmlCodecHelpers._formatIsoDate(p.date),
                  'v': p.valueRaw.toString(),
                });
              }
            });
            if (sec.latest != null) {
              builder.element('latest', attributes: {
                't': _XmlCodecHelpers._formatIsoDate(sec.latest!.date),
                'v': sec.latest!.valueRaw.toString(),
              }, nest: () {
                _XmlCodecHelpers._elText(builder, 'high', sec.latest!.highRaw.toString());
                _XmlCodecHelpers._elText(builder, 'low', sec.latest!.lowRaw.toString());
                _XmlCodecHelpers._elText(builder, 'volume', sec.latest!.volume.toString());
              });
            }
            _XmlCodecHelpers._elText(builder, 'isRetired', sec.isRetired.toString());
            if (sec.updatedAt != null) {
              _XmlCodecHelpers._elText(builder, 'updatedAt', _XmlCodecHelpers._formatIsoDateTimeUtc(sec.updatedAt!));
            }
            for (final rawXml in sec.preservedChildrenXml) {
              _XmlCodecHelpers._appendRawXml(builder, rawXml);
            }
          });
        }
      });

      // 2. Watchlists
      builder.element('watchlists', nest: () {
        for (int i = 0; i < client.watchlists.length; i++) {
          final wl = client.watchlists[i];
          final wlPath = ['watchlists', _XmlCodecHelpers._xpathSeg('watchlist', i), 'securities'];
          builder.element('watchlist', nest: () {
            _XmlCodecHelpers._elText(builder, 'name', wl.name);
            builder.element('securities', nest: () {
              int idx = 0;
              for (final sUuid in wl.securityUuids) {
                final target = secPath[sUuid];
                if (target == null) continue;
                final cur = [...wlPath, _XmlCodecHelpers._xpathSeg('security', idx++)];
                builder.element('security', attributes: {
                  'reference': _XmlCodecHelpers._relPath(cur, target),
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
          final aSeg = _XmlCodecHelpers._xpathSeg('account', i);
          builder.element('account', nest: () {
            _XmlCodecHelpers._elText(builder, 'uuid', acc.uuid);
            _XmlCodecHelpers._elText(builder, 'name', acc.name);
            _XmlCodecHelpers._elText(builder, 'currencyCode', acc.currencyCode);
            _XmlCodecHelpers._elText(builder, 'isRetired', acc.isRetired.toString());
            if (acc.note != null && acc.note!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'note', acc.note!);
            builder.element('transactions', nest: () {
              for (int j = 0; j < acc.transactions.length; j++) {
                final tx = acc.transactions[j];
                final txPath = ['accounts', aSeg, 'transactions', _XmlCodecHelpers._xpathSeg('account-transaction', j)];
                builder.element('account-transaction', nest: () {
                  _XmlCodecHelpers._elText(builder, 'uuid', tx.uuid);
                  _XmlCodecHelpers._elText(builder, 'date', _XmlCodecHelpers._formatTxDate(tx.date));
                  _XmlCodecHelpers._elText(builder, 'currencyCode', tx.currencyCode);
                  _XmlCodecHelpers._elText(builder, 'amount', tx.amountRaw.toString());
                  if (tx.securityUuid != null && secPath.containsKey(tx.securityUuid)) {
                    builder.element('security', attributes: {
                      'reference': _XmlCodecHelpers._relPath([...txPath, 'security'], secPath[tx.securityUuid!]!),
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
                  _XmlCodecHelpers._elText(builder, 'shares', tx.sharesRaw.toString());
                  if (tx.note != null && tx.note!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'note', tx.note!);
                  if (tx.source != null && tx.source!.isNotEmpty) {
                    _XmlCodecHelpers._elText(builder, 'source', tx.source!);
                  }
                  _writeUnits(builder, tx.units);
                  if (tx.updatedAt != null) {
                    _XmlCodecHelpers._elText(builder, 'updatedAt', _XmlCodecHelpers._formatIsoDateTimeUtc(tx.updatedAt!));
                  }
                  _XmlCodecHelpers._elText(builder, 'type', tx.type.xmlName);
                });
              }
            });
            if (acc.updatedAt != null) {
              _XmlCodecHelpers._elText(builder, 'updatedAt', _XmlCodecHelpers._formatIsoDateTimeUtc(acc.updatedAt!));
            }
          });
        }
      });

      // 4. Portfolios
      builder.element('portfolios', nest: () {
        for (int i = 0; i < client.portfolios.length; i++) {
          final port = client.portfolios[i];
          final pSeg = _XmlCodecHelpers._xpathSeg('portfolio', i);
          builder.element('portfolio', nest: () {
            _XmlCodecHelpers._elText(builder, 'uuid', port.uuid);
            _XmlCodecHelpers._elText(builder, 'name', port.name);
            _XmlCodecHelpers._elText(builder, 'isRetired', port.isRetired.toString());
            if (port.note != null && port.note!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'note', port.note!);
            if (port.referenceAccountUuid != null &&
                accPath.containsKey(port.referenceAccountUuid)) {
              builder.element('referenceAccount', attributes: {
                'reference': _XmlCodecHelpers._relPath(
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
                  _XmlCodecHelpers._xpathSeg('portfolio-transaction', j),
                ];
                builder.element('portfolio-transaction', nest: () {
                  _XmlCodecHelpers._elText(builder, 'uuid', tx.uuid);
                  _XmlCodecHelpers._elText(builder, 'date', _XmlCodecHelpers._formatTxDate(tx.date));
                  _XmlCodecHelpers._elText(builder, 'currencyCode', tx.currencyCode);
                  _XmlCodecHelpers._elText(builder, 'amount', tx.amountRaw.toString());
                  if (secPath.containsKey(tx.securityUuid)) {
                    builder.element('security', attributes: {
                      'reference': _XmlCodecHelpers._relPath([...txPath, 'security'], secPath[tx.securityUuid]!),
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
                  _XmlCodecHelpers._elText(builder, 'shares', tx.sharesRaw.toString());
                  if (tx.note != null && tx.note!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'note', tx.note!);
                  if (tx.source != null && tx.source!.isNotEmpty) {
                    _XmlCodecHelpers._elText(builder, 'source', tx.source!);
                  }
                  _writeUnits(builder, tx.units);
                  if (tx.updatedAt != null) {
                    _XmlCodecHelpers._elText(builder, 'updatedAt', _XmlCodecHelpers._formatIsoDateTimeUtc(tx.updatedAt!));
                  }
                  _XmlCodecHelpers._elText(builder, 'type', tx.type.xmlName);
                });
              }
            });
            if (port.updatedAt != null) {
              _XmlCodecHelpers._elText(builder, 'updatedAt', _XmlCodecHelpers._formatIsoDateTimeUtc(port.updatedAt!));
            }
          });
        }
      });

      // 5. Investment Plans
      builder.element('plans', nest: () {
        for (int i = 0; i < client.plans.length; i++) {
          final plan = client.plans[i];
          final pPath = ['plans', _XmlCodecHelpers._xpathSeg('plan', i)];
          builder.element('plan', nest: () {
            _XmlCodecHelpers._elText(builder, 'name', plan.name);
            if (plan.note != null && plan.note!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'note', plan.note!);
            if (plan.securityUuid != null && secPath.containsKey(plan.securityUuid)) {
              builder.element('security', attributes: {
                'reference': _XmlCodecHelpers._relPath([...pPath, 'security'], secPath[plan.securityUuid!]!),
              });
            }
            if (plan.portfolioUuid != null && portPath.containsKey(plan.portfolioUuid)) {
              builder.element('portfolio', attributes: {
                'reference': _XmlCodecHelpers._relPath([...pPath, 'portfolio'], portPath[plan.portfolioUuid!]!),
              });
            }
            if (plan.accountUuid != null && accPath.containsKey(plan.accountUuid)) {
              builder.element('account', attributes: {
                'reference': _XmlCodecHelpers._relPath([...pPath, 'account'], accPath[plan.accountUuid!]!),
              });
            }
            _XmlCodecHelpers._elText(builder, 'autoGenerate', plan.autoGenerate.toString());
            _XmlCodecHelpers._elText(builder, 'date', _XmlCodecHelpers._formatIsoDate(plan.startDate));
            _XmlCodecHelpers._elText(builder, 'interval', plan.intervalMonths.toString());
            _XmlCodecHelpers._elText(builder, 'amount', plan.amountRaw.toString());
            _XmlCodecHelpers._elText(builder, 'fees', plan.feesRaw.toString());
            _XmlCodecHelpers._elText(builder, 'taxes', plan.taxesRaw.toString());
            builder.element('transactions', nest: () {
              int idx = 0;
              for (final txId in plan.transactionUuids) {
                final target = portTxPath[txId] ?? accTxPath[txId];
                if (target == null) continue;
                final tag =
                    portTxPath.containsKey(txId) ? 'portfolio-transaction' : 'account-transaction';
                final cur = [...pPath, 'transactions', _XmlCodecHelpers._xpathSeg(tag, idx++)];
                builder.element(tag, attributes: {'reference': _XmlCodecHelpers._relPath(cur, target)});
              }
            });
          });
        }
      });

      // 6. Taxonomies
      builder.element('taxonomies', nest: () {
        for (int i = 0; i < client.taxonomies.length; i++) {
          final tax = client.taxonomies[i];
          final tPath = ['taxonomies', _XmlCodecHelpers._xpathSeg('taxonomy', i)];
          builder.element('taxonomy', nest: () {
            _XmlCodecHelpers._elText(builder, 'id', tax.id);
            _XmlCodecHelpers._elText(builder, 'name', tax.name);
            if (tax.source != null && tax.source!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'source', tax.source!);
            builder.element('dimensions', nest: () {
              for (final d in tax.dimensions) {
                _XmlCodecHelpers._elText(builder, 'string', d);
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
        _XmlCodecHelpers._appendRawXml(builder, rawXml);
      }

      // 8. Properties
      builder.element('properties', nest: () {
        for (final entry in client.properties.entries) {
          builder.element('entry', nest: () {
            _XmlCodecHelpers._elText(builder, 'string', entry.key);
            _XmlCodecHelpers._elText(builder, 'string', entry.value);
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
            _XmlCodecHelpers._elText(builder, 'exchangeRate', u.exchangeRate.toString());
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
        'reference': _XmlCodecHelpers._relPath(curPath, emittedCrossEntryPath[key]!),
      });
      return;
    }

    emittedCrossEntryPath[key] = curPath;
    builder.element('crossEntry', attributes: {'class': cls}, nest: () {
      if (cross.type == CrossEntryType.buySell) {
        if (cross.portfolioUuid != null && portPath.containsKey(cross.portfolioUuid)) {
          builder.element('portfolio', attributes: {
            'reference': _XmlCodecHelpers._relPath([...curPath, 'portfolio'], portPath[cross.portfolioUuid!]!),
          });
        }
        if (cross.portfolioTransactionUuid != null &&
            portTxPath.containsKey(cross.portfolioTransactionUuid)) {
          builder.element('portfolioTransaction', attributes: {
            'reference': _XmlCodecHelpers._relPath(
              [...curPath, 'portfolioTransaction'],
              portTxPath[cross.portfolioTransactionUuid!]!,
            ),
          });
        }
        if (cross.accountUuid != null && accPath.containsKey(cross.accountUuid)) {
          builder.element('account', attributes: {
            'reference': _XmlCodecHelpers._relPath([...curPath, 'account'], accPath[cross.accountUuid!]!),
          });
        }
        if (cross.accountTransactionUuid != null &&
            accTxPath.containsKey(cross.accountTransactionUuid)) {
          builder.element('accountTransaction', attributes: {
            'reference': _XmlCodecHelpers._relPath(
              [...curPath, 'accountTransaction'],
              accTxPath[cross.accountTransactionUuid!]!,
            ),
          });
        }
      } else if (cross.type == CrossEntryType.accountTransfer) {
        if (cross.accountFromUuid != null && accPath.containsKey(cross.accountFromUuid)) {
          builder.element('accountFrom', attributes: {
            'reference': _XmlCodecHelpers._relPath([...curPath, 'accountFrom'], accPath[cross.accountFromUuid!]!),
          });
        }
        if (cross.accountFromTxUuid != null && accTxPath.containsKey(cross.accountFromTxUuid)) {
          builder.element('transactionFrom', attributes: {
            'reference':
                _XmlCodecHelpers._relPath([...curPath, 'transactionFrom'], accTxPath[cross.accountFromTxUuid!]!),
          });
        }
        if (cross.accountToUuid != null && accPath.containsKey(cross.accountToUuid)) {
          builder.element('accountTo', attributes: {
            'reference': _XmlCodecHelpers._relPath([...curPath, 'accountTo'], accPath[cross.accountToUuid!]!),
          });
        }
        if (cross.accountToTxUuid != null && accTxPath.containsKey(cross.accountToTxUuid)) {
          builder.element('transactionTo', attributes: {
            'reference':
                _XmlCodecHelpers._relPath([...curPath, 'transactionTo'], accTxPath[cross.accountToTxUuid!]!),
          });
        }
      } else if (cross.type == CrossEntryType.portfolioTransfer) {
        if (cross.portfolioFromUuid != null && portPath.containsKey(cross.portfolioFromUuid)) {
          builder.element('portfolioFrom', attributes: {
            'reference':
                _XmlCodecHelpers._relPath([...curPath, 'portfolioFrom'], portPath[cross.portfolioFromUuid!]!),
          });
        }
        if (cross.portfolioFromTxUuid != null &&
            portTxPath.containsKey(cross.portfolioFromTxUuid)) {
          builder.element('transactionFrom', attributes: {
            'reference':
                _XmlCodecHelpers._relPath([...curPath, 'transactionFrom'], portTxPath[cross.portfolioFromTxUuid!]!),
          });
        }
        if (cross.portfolioToUuid != null && portPath.containsKey(cross.portfolioToUuid)) {
          builder.element('portfolioTo', attributes: {
            'reference': _XmlCodecHelpers._relPath([...curPath, 'portfolioTo'], portPath[cross.portfolioToUuid!]!),
          });
        }
        if (cross.portfolioToTxUuid != null && portTxPath.containsKey(cross.portfolioToTxUuid)) {
          builder.element('transactionTo', attributes: {
            'reference':
                _XmlCodecHelpers._relPath([...curPath, 'transactionTo'], portTxPath[cross.portfolioToTxUuid!]!),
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
      _XmlCodecHelpers._elText(builder, 'id', cls.id);
      _XmlCodecHelpers._elText(builder, 'name', cls.name);
      if (cls.colorHex != null && cls.colorHex!.isNotEmpty) {
        _XmlCodecHelpers._elText(builder, 'color', cls.colorHex!);
      }
      if (parentPath != null) {
        builder.element('parent', attributes: {
          'reference': _XmlCodecHelpers._relPath([...curPath, 'parent'], parentPath),
        });
      }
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
          final aPath = [...curPath, 'assignments', _XmlCodecHelpers._xpathSeg('assignment', i)];
          builder.element('assignment', nest: () {
            builder.element('investmentVehicle', attributes: {
              'class': a.vehicleType == InvestmentVehicleType.account ? 'account' : 'security',
              'reference': _XmlCodecHelpers._relPath([...aPath, 'investmentVehicle'], target),
            });
            _XmlCodecHelpers._elText(builder, 'weight', a.weight.toString());
            _XmlCodecHelpers._elText(builder, 'rank', a.rank.toString());
          });
        }
      });
      _XmlCodecHelpers._elText(builder, 'weight', cls.weight.toString());
      _XmlCodecHelpers._elText(builder, 'rank', cls.rank.toString());
      if (cls.note != null && cls.note!.isNotEmpty) _XmlCodecHelpers._elText(builder, 'note', cls.note!);
    });
  }

}
