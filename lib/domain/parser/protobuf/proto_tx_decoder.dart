part of '../portfolio_protobuf_codec.dart';

class _ProtoTxDecoder {
  static void _decodeAndAttachTransaction(
    PortfolioClient client,
    Uint8List bytes, {
    Map<String, Account>? accountByUuid,
    Map<String, Portfolio>? portfolioByUuid,
  }) {
    Account? findAccount(String? id) =>
        id == null ? null : (accountByUuid != null ? accountByUuid[id] : client.findAccountByUuid(id));
    Portfolio? findPortfolio(String? id) => id == null
        ? null
        : (portfolioByUuid != null ? portfolioByUuid[id] : client.findPortfolioByUuid(id));
    final r = _ProtoReader(bytes);
    String? uuid, accUuid, portUuid, otherAccUuid, otherPortUuid, otherUuid, curr, note, secUuid, source;
    int typeInt = 0, amount = 0, shares = 0;
    DateTime date = DateTime.now();
    DateTime? updatedAt;
    DateTime? otherUpdatedAt;
    final units = <TransactionUnit>[];
    final preserved = <Uint8List>[];

    while (!r.isEof) {
      final fieldStart = r.position;
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          uuid = r.readStringField(wire, field);
        case 2:
          typeInt = r.readVarintField(wire, field);
        case 3:
          accUuid = r.readStringField(wire, field);
        case 4:
          portUuid = r.readStringField(wire, field);
        case 5:
          otherAccUuid = r.readStringField(wire, field);
        case 6:
          otherPortUuid = r.readStringField(wire, field);
        case 7:
          otherUuid = r.readStringField(wire, field);
        case 8:
          otherUpdatedAt = _ProtoWireHelpers._decodeUtcInstant(r.readBytesField(wire, field));
        case 9:
          date = _ProtoWireHelpers._decodeLocalDateTime(r.readBytesField(wire, field));
        case 10:
          curr = r.readStringField(wire, field);
        case 11:
          amount = r.readVarintField(wire, field);
        case 12:
          shares = r.readVarintField(wire, field);
        case 13:
          note = r.readStringField(wire, field);
        case 14:
          secUuid = r.readStringField(wire, field);
        case 15:
          units.add(_decodeUnit(r.readBytesField(wire, field)));
        case 16:
          updatedAt = _ProtoWireHelpers._decodeUtcInstant(r.readBytesField(wire, field));
        case 17:
          source = r.readStringField(wire, field);
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }

    if (typeInt < 0 || typeInt > 14) {
      throw FormatException('Unsupported protobuf transaction type: $typeInt');
    }

    final currencyCode = curr ?? client.baseCurrency;

    // Unpaired/orphaned portfolio transferIn (SECURITY_TRANSFER with destination only)
    if (typeInt == 4 && portUuid == null && otherPortUuid != null && secUuid != null) {
      final targetPort = findPortfolio(otherPortUuid);
      if (targetPort != null) {
        targetPort.transactions.add(
          PortfolioTransaction(
            uuid: otherUuid ?? uuid,
            date: date,
            currencyCode: currencyCode,
            amountRaw: amount,
            sharesRaw: shares,
            type: PortfolioTransactionType.transferIn,
            securityUuid: secUuid,
            note: note,
            source: source,
            units: units,
            updatedAt: otherUpdatedAt ?? updatedAt,
            preservedProtobufFields: preserved,
          ),
        );
      }
      return;
    }

    // Portfolio transactions (0..4, including SECURITY_TRANSFER = 4)
    if (typeInt >= 0 && typeInt <= 4 && portUuid != null && secUuid != null) {
      final port = findPortfolio(portUuid);
      if (port == null) {
        // Source portfolio missing: still preserve the inbound transfer leg if present.
        if (typeInt == 4 && otherPortUuid != null) {
          final targetPort = findPortfolio(otherPortUuid);
          if (targetPort != null) {
            targetPort.transactions.add(
              PortfolioTransaction(
                uuid: otherUuid ?? uuid,
                date: date,
                currencyCode: currencyCode,
                amountRaw: amount,
                sharesRaw: shares,
                type: PortfolioTransactionType.transferIn,
                securityUuid: secUuid,
                note: note,
                source: source,
                units: units,
                updatedAt: otherUpdatedAt ?? updatedAt,
                preservedProtobufFields: preserved,
              ),
            );
          }
        }
        return;
      }
      final pType = switch (typeInt) {
        0 => PortfolioTransactionType.buy,
        1 => PortfolioTransactionType.sell,
        2 => PortfolioTransactionType.deliveryInbound,
        3 => PortfolioTransactionType.deliveryOutbound,
        4 => PortfolioTransactionType.transferOut,
        _ => throw FormatException('Unsupported protobuf portfolio transaction type: $typeInt'),
      };
      final pTx = PortfolioTransaction(
        uuid: uuid,
        date: date,
        currencyCode: currencyCode,
        amountRaw: amount,
        sharesRaw: shares,
        type: pType,
        securityUuid: secUuid,
        note: note,
        source: source,
        units: units,
        updatedAt: updatedAt,
        preservedProtobufFields: preserved,
      );
      if (typeInt == 4 && otherPortUuid != null) {
        final targetPort = findPortfolio(otherPortUuid);
        if (targetPort != null) {
          final inTx = PortfolioTransaction(
            uuid: otherUuid,
            date: date,
            currencyCode: currencyCode,
            amountRaw: amount,
            sharesRaw: shares,
            type: PortfolioTransactionType.transferIn,
            securityUuid: secUuid,
            note: note,
            source: source,
            updatedAt: otherUpdatedAt ?? updatedAt,
          );
          final cross = CrossEntryRef(
            type: CrossEntryType.portfolioTransfer,
            portfolioFromUuid: port.uuid,
            portfolioFromTxUuid: pTx.uuid,
            portfolioToUuid: targetPort.uuid,
            portfolioToTxUuid: inTx.uuid,
          );
          pTx.crossEntry = cross;
          inTx.crossEntry = cross;
          targetPort.transactions.add(inTx);
        }
      } else if ((typeInt == 0 || typeInt == 1) && accUuid != null) {
        final acc = findAccount(accUuid);
        if (acc != null) {
          final aTx = AccountTransaction(
            uuid: otherUuid,
            date: date,
            currencyCode: currencyCode,
            amountRaw: amount,
            sharesRaw: 0,
            type: typeInt == 0 ? AccountTransactionType.buy : AccountTransactionType.sell,
            securityUuid: secUuid,
            note: note,
            source: source,
            updatedAt: otherUpdatedAt ?? updatedAt,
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
          acc.transactions.add(aTx);
        }
      }
      port.transactions.add(pTx);
      return;
    }

    // Unpaired/orphaned account transferIn (CASH_TRANSFER with destination only)
    if (typeInt == 5 && accUuid == null && otherAccUuid != null) {
      final toAcc = findAccount(otherAccUuid);
      if (toAcc != null) {
        toAcc.transactions.add(
          AccountTransaction(
            uuid: otherUuid ?? uuid,
            date: date,
            currencyCode: currencyCode,
            amountRaw: amount,
            sharesRaw: shares,
            type: AccountTransactionType.transferIn,
            securityUuid: secUuid,
            note: note,
            source: source,
            units: units,
            updatedAt: otherUpdatedAt ?? updatedAt,
            preservedProtobufFields: preserved,
          ),
        );
      }
      return;
    }

    // Account transactions (unpaired BUY=0 / SELL=1, and 5..14)
    if (accUuid != null) {
      final acc = findAccount(accUuid);
      if (acc == null) {
        // Source account missing: still preserve the inbound transfer leg if present.
        if (typeInt == 5 && otherAccUuid != null) {
          final toAcc = findAccount(otherAccUuid);
          if (toAcc != null) {
            int destAmountRaw = amount;
            if (toAcc.currencyCode != currencyCode) {
              final fxGross = units
                  .where(
                    (u) =>
                        u.type == TransactionUnitType.grossValue &&
                        u.forexAmountRaw != null &&
                        (u.forexCurrencyCode == null ||
                            u.forexCurrencyCode == toAcc.currencyCode),
                  )
                  .lastOrNull;
              if (fxGross != null && fxGross.forexAmountRaw != null) {
                destAmountRaw = fxGross.forexAmountRaw!;
              }
            }
            toAcc.transactions.add(
              AccountTransaction(
                uuid: otherUuid ?? uuid,
                date: date,
                currencyCode: toAcc.currencyCode,
                amountRaw: destAmountRaw,
                type: AccountTransactionType.transferIn,
                note: note,
                source: source,
                updatedAt: otherUpdatedAt ?? updatedAt,
              ),
            );
          }
        }
        return;
      }
      final aType = switch (typeInt) {
        0 => AccountTransactionType.buy,
        1 => AccountTransactionType.sell,
        5 => AccountTransactionType.transferOut,
        6 => AccountTransactionType.deposit,
        7 => AccountTransactionType.removal,
        8 => AccountTransactionType.dividends,
        9 => AccountTransactionType.interest,
        10 => AccountTransactionType.interestCharge,
        11 => AccountTransactionType.taxes,
        12 => AccountTransactionType.taxRefund,
        13 => AccountTransactionType.fees,
        14 => AccountTransactionType.feesRefund,
        _ => throw FormatException('Unsupported protobuf account transaction type: $typeInt'),
      };
      final aTx = AccountTransaction(
        uuid: uuid,
        date: date,
        currencyCode: currencyCode,
        amountRaw: amount,
        sharesRaw: shares,
        type: aType,
        securityUuid: secUuid,
        note: note,
        source: source,
        units: units,
        updatedAt: updatedAt,
        preservedProtobufFields: preserved,
      );
      if (typeInt == 5 && otherAccUuid != null) {
        final toAcc = findAccount(otherAccUuid);
        if (toAcc != null) {
          // Multi-currency cash transfers store the destination amount in a GROSS_VALUE forex unit.
          int destAmountRaw = amount;
          if (toAcc.currencyCode != currencyCode) {
            final fxGross = units
                .where(
                  (u) =>
                      u.type == TransactionUnitType.grossValue &&
                      u.forexAmountRaw != null &&
                      (u.forexCurrencyCode == null ||
                          u.forexCurrencyCode == toAcc.currencyCode),
                )
                .lastOrNull;
            if (fxGross != null && fxGross.forexAmountRaw != null) {
              destAmountRaw = fxGross.forexAmountRaw!;
            }
          }
          final inTx = AccountTransaction(
            uuid: otherUuid,
            date: date,
            currencyCode: toAcc.currencyCode,
            amountRaw: destAmountRaw,
            type: AccountTransactionType.transferIn,
            note: note,
            source: source,
            updatedAt: otherUpdatedAt ?? updatedAt,
          );
          final cross = CrossEntryRef(
            type: CrossEntryType.accountTransfer,
            accountFromUuid: acc.uuid,
            accountFromTxUuid: aTx.uuid,
            accountToUuid: toAcc.uuid,
            accountToTxUuid: inTx.uuid,
          );
          aTx.crossEntry = cross;
          inTx.crossEntry = cross;
          toAcc.transactions.add(inTx);
        }
      }
      acc.transactions.add(aTx);
    }
  }

  static TransactionUnit _decodeUnit(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int typeInt = 0, amount = 0; // proto3 default enum value 0 = GROSS_VALUE
    int? fxAmt;
    String curr = 'EUR';
    String? fxCurr;
    double? exRate;
    final preserved = <Uint8List>[];
    while (!r.isEof) {
      final fieldStart = r.position;
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          typeInt = r.readVarintField(wire, field);
        case 2:
          amount = r.readVarintField(wire, field);
        case 3:
          curr = r.readStringField(wire, field);
        case 4:
          fxAmt = r.readVarintField(wire, field);
        case 5:
          fxCurr = r.readStringField(wire, field);
        case 6:
          exRate = _ProtoWireHelpers._decodeDecimalValue(r.readBytesField(wire, field));
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    // Proto3 omits field 4 when fxAmount == 0 even when fxCurrencyCode is set.
    if (fxAmt == null && fxCurr != null && fxCurr.isNotEmpty) {
      fxAmt = 0;
    }
    return TransactionUnit(
      type: switch (typeInt) {
        0 => TransactionUnitType.grossValue,
        1 => TransactionUnitType.tax,
        2 => TransactionUnitType.fee,
        _ => throw FormatException('Unsupported protobuf transaction unit type: $typeInt'),
      },
      currencyCode: curr,
      amountRaw: amount,
      forexAmountRaw: fxAmt,
      forexCurrencyCode: fxCurr,
      exchangeRate: exRate,
      preservedProtobufFields: preserved,
    );
  }

  static Watchlist _decodeWatchlist(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String name = 'Watchlist';
    final secs = <String>[];
    final preserved = <Uint8List>[];
    while (!r.isEof) {
      final fieldStart = r.position;
      final (field, wire) = r.readTag();
      if (field == 1) {
        name = r.readStringField(wire, field);
      } else if (field == 2) {
        secs.add(r.readStringField(wire, field));
      } else {
        preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    return Watchlist(name: name, securityUuids: secs, preservedProtobufFields: preserved);
  }

  static InvestmentPlan _decodePlan(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String name = 'Plan';
    String? note, sec, port, acc;
    bool autoGen = false;
    int epochDay = 0, interval = 1, amount = 0, fees = 0, taxes = 0;
    final txs = <String>[];
    final preserved = <Uint8List>[];
    while (!r.isEof) {
      final fieldStart = r.position;
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          name = r.readStringField(wire, field);
        case 2:
          note = r.readStringField(wire, field);
        case 3:
          sec = r.readStringField(wire, field);
        case 4:
          port = r.readStringField(wire, field);
        case 5:
          acc = r.readStringField(wire, field);
        case 7:
          autoGen = r.readVarintField(wire, field) != 0;
        case 8:
          epochDay = r.readVarintField(wire, field);
        case 9:
          interval = r.readVarintField(wire, field);
        case 10:
          amount = r.readVarintField(wire, field);
        case 11:
          fees = r.readVarintField(wire, field);
        case 12:
          txs.add(r.readStringField(wire, field));
        case 13:
          taxes = r.readVarintField(wire, field);
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    return InvestmentPlan(
      name: name,
      note: note,
      securityUuid: sec,
      portfolioUuid: port,
      accountUuid: acc,
      autoGenerate: autoGen,
      startDate: _ProtoWireHelpers._fromEpochDay(epochDay),
      intervalMonths: interval,
      amountRaw: amount,
      feesRaw: fees,
      taxesRaw: taxes,
      transactionUuids: txs,
      preservedProtobufFields: preserved,
    );
  }

  static const int _maxTaxonomyDepth = 128;

  static Taxonomy _decodeTaxonomy(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String? id, name, source;
    final dims = <String>[];
    final flat = <(String? parentId, Classification cls)>[];
    final preserved = <Uint8List>[];

    while (!r.isEof) {
      final fieldStart = r.position;
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          id = r.readStringField(wire, field);
        case 2:
          name = r.readStringField(wire, field);
        case 3:
          source = r.readStringField(wire, field);
        case 4:
          dims.add(r.readStringField(wire, field));
        case 5:
          flat.add(_decodeClassificationNode(r.readBytesField(wire, field)));
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }

    final byId = <String, Classification>{};
    for (final item in flat) {
      byId.putIfAbsent(item.$2.id, () => item.$2);
    }

    // Disjoint-set union (Union-Find) detects cyclic parent edges in O(N * alpha(N))
    // instead of O(N^2) ancestor walks on deep classification chains.
    final dsuParent = Map<Classification, Classification>.identity();
    Classification findRoot(Classification node) {
      var cur = node;
      while (true) {
        final p = dsuParent[cur];
        if (p == null || identical(p, cur)) break;
        cur = p;
      }
      var x = node;
      while (!identical(x, cur)) {
        final next = dsuParent[x]!;
        dsuParent[x] = cur;
        x = next;
      }
      return cur;
    }

    final explicitRoots = <Classification>[];
    final orphanRoots = <Classification>[];
    for (final (parentId, cls) in flat) {
      if (parentId == null || parentId.isEmpty) {
        explicitRoots.add(cls);
        continue;
      }
      final parent = byId[parentId];
      if (parent == null ||
          identical(parent, cls) ||
          identical(findRoot(parent), findRoot(cls))) {
        // Missing parent (orphan) or cyclic parent edge: keep as top-level node
        // so no classifications are dropped and no cycles can ever form.
        orphanRoots.add(cls);
      } else {
        parent.children.add(cls);
        dsuParent[cls] = findRoot(parent);
      }
    }

    final Classification root;
    if (explicitRoots.length == 1) {
      root = explicitRoots.single;
      for (final orphan in orphanRoots) {
        root.children.add(orphan);
      }
    } else if (explicitRoots.length > 1) {
      root = Classification(name: name ?? 'Root', weight: PpScale.weightFactor);
      root.children
        ..addAll(explicitRoots)
        ..addAll(orphanRoots);
    } else if (orphanRoots.length == 1) {
      root = orphanRoots.single;
    } else if (orphanRoots.length > 1) {
      root = Classification(name: name ?? 'Root', weight: PpScale.weightFactor);
      root.children.addAll(orphanRoots);
    } else {
      root = Classification(name: name ?? 'Root', weight: PpScale.weightFactor);
    }

    // Iterative depth check (zero Dart call-stack recursion) blocks deep protobuf
    // taxonomy chains that would otherwise trigger StackOverflowError downstream.
    final depthStack = <(Classification, int)>[(root, 0)];
    final visitedDepth = Set<Classification>.identity();
    while (depthStack.isNotEmpty) {
      final (node, depth) = depthStack.removeLast();
      if (!visitedDepth.add(node)) continue;
      if (depth > _maxTaxonomyDepth) {
        throw const FormatException(
          'Protobuf taxonomy hierarchy exceeds maximum depth ($_maxTaxonomyDepth).',
        );
      }
      for (final child in node.children) {
        depthStack.add((child, depth + 1));
      }
    }

    return Taxonomy(
      id: id,
      name: name ?? 'Taxonomy',
      source: source,
      dimensions: dims,
      root: root,
      preservedProtobufFields: preserved,
    );
  }

  static (String?, Classification) _decodeClassificationNode(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String? id, parentId, name, note, color;
    int weight = 0, rank = 0;
    final assigns = <ClassificationAssignment>[];
    final preserved = <Uint8List>[];

    while (!r.isEof) {
      final fieldStart = r.position;
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          id = r.readStringField(wire, field);
        case 2:
          parentId = r.readStringField(wire, field);
        case 3:
          name = r.readStringField(wire, field);
        case 4:
          note = r.readStringField(wire, field);
        case 5:
          color = r.readStringField(wire, field);
        case 6:
          weight = r.readVarintField(wire, field);
        case 7:
          rank = r.readVarintField(wire, field);
        case 9:
          final a = _decodeAssignment(r.readBytesField(wire, field));
          if (a != null) assigns.add(a);
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    return (
      parentId,
      Classification(
        id: id,
        name: name ?? 'Category',
        note: note,
        colorHex: color,
        weight: weight,
        rank: rank,
        assignments: assigns,
        preservedProtobufFields: preserved,
      ),
    );
  }

  static ClassificationAssignment? _decodeAssignment(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String? vehicleUuid;
    int weight = 0, rank = 0;
    final preserved = <Uint8List>[];
    while (!r.isEof) {
      final fieldStart = r.position;
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          vehicleUuid = r.readStringField(wire, field);
        case 2:
          weight = r.readVarintField(wire, field);
        case 3:
          rank = r.readVarintField(wire, field);
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    if (vehicleUuid == null) return null;
    return ClassificationAssignment(
      vehicleType: InvestmentVehicleType.security,
      vehicleUuid: vehicleUuid,
      weight: weight,
      rank: rank,
      preservedProtobufFields: preserved,
    );
  }

  static (String, String)? _decodeMapEntry(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String? k, v;
    while (!r.isEof) {
      final (field, wire) = r.readTag();
      if (field == 1) {
        k = r.readStringField(wire, field);
      } else if (field == 2) {
        v = r.readStringField(wire, field);
      } else {
        r.skipField(wire);
      }
    }
    if (k == null) return null;
    return (k, v ?? '');
  }

}
