part of '../portfolio_protobuf_codec.dart';

class _ProtoTxDecoder {
  static void _decodeAndAttachTransaction(PortfolioClient client, Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String? uuid, accUuid, portUuid, otherAccUuid, otherPortUuid, otherUuid, curr, note, secUuid, source;
    int typeInt = 0, amount = 0, shares = 0;
    DateTime date = DateTime.now();
    DateTime? updatedAt;
    final units = <TransactionUnit>[];
    final preserved = <Uint8List>[];

    while (!r.isEof) {
      final fieldStart = r.position;
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      switch (field) {
        case 1:
          uuid = r.readString();
        case 2:
          typeInt = r.readVarint();
        case 3:
          accUuid = r.readString();
        case 4:
          portUuid = r.readString();
        case 5:
          otherAccUuid = r.readString();
        case 6:
          otherPortUuid = r.readString();
        case 7:
          otherUuid = r.readString();
        case 9:
          date = _ProtoWireHelpers._decodeLocalDateTime(r.readBytes());
        case 10:
          curr = r.readString();
        case 11:
          amount = r.readVarint();
        case 12:
          shares = r.readVarint();
        case 13:
          note = r.readString();
        case 14:
          secUuid = r.readString();
        case 15:
          units.add(_decodeUnit(r.readBytes()));
        case 16:
          updatedAt = _ProtoWireHelpers._decodeUtcInstant(r.readBytes());
        case 17:
          source = r.readString();
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }

    final currencyCode = curr ?? client.baseCurrency;

    // Portfolio transactions (0..4, including SECURITY_TRANSFER = 4)
    if (typeInt <= 4 && portUuid != null && secUuid != null) {
      final port = client.findPortfolioByUuid(portUuid);
      if (port == null) return;
      final pType = switch (typeInt) {
        0 => PortfolioTransactionType.buy,
        1 => PortfolioTransactionType.sell,
        2 => PortfolioTransactionType.deliveryInbound,
        3 => PortfolioTransactionType.deliveryOutbound,
        _ => PortfolioTransactionType.transferOut,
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
        final targetPort = client.findPortfolioByUuid(otherPortUuid);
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
            updatedAt: updatedAt,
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
        final acc = client.findAccountByUuid(accUuid);
        if (acc != null) {
          final aTx = AccountTransaction(
            uuid: otherUuid,
            date: date,
            currencyCode: currencyCode,
            amountRaw: amount,
            sharesRaw: shares,
            type: typeInt == 0 ? AccountTransactionType.buy : AccountTransactionType.sell,
            securityUuid: secUuid,
            note: note,
            source: source,
            updatedAt: updatedAt,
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

    // Account transactions (5..14)
    if (accUuid != null) {
      final acc = client.findAccountByUuid(accUuid);
      if (acc == null) return;
      final aType = switch (typeInt) {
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
        _ => AccountTransactionType.deposit,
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
        final toAcc = client.findAccountByUuid(otherAccUuid);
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
                .firstOrNull;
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
            updatedAt: updatedAt,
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
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      switch (field) {
        case 1:
          typeInt = r.readVarint();
        case 2:
          amount = r.readVarint();
        case 3:
          curr = r.readString();
        case 4:
          fxAmt = r.readVarint();
        case 5:
          fxCurr = r.readString();
        case 6:
          exRate = _ProtoWireHelpers._decodeDecimalValue(r.readBytes());
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    return TransactionUnit(
      type: switch (typeInt) {
        0 => TransactionUnitType.grossValue,
        1 => TransactionUnitType.tax,
        _ => TransactionUnitType.fee,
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
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      if (field == 1) {
        name = r.readString();
      } else if (field == 2) {
        secs.add(r.readString());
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
    int epochDay = _ProtoWireHelpers._toEpochDay(DateTime.now()), interval = 1, amount = 0, fees = 0, taxes = 0;
    final txs = <String>[];
    final preserved = <Uint8List>[];
    while (!r.isEof) {
      final fieldStart = r.position;
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      switch (field) {
        case 1:
          name = r.readString();
        case 2:
          note = r.readString();
        case 3:
          sec = r.readString();
        case 4:
          port = r.readString();
        case 5:
          acc = r.readString();
        case 7:
          autoGen = r.readVarint() != 0;
        case 8:
          epochDay = r.readVarint();
        case 9:
          interval = r.readVarint();
        case 10:
          amount = r.readVarint();
        case 11:
          fees = r.readVarint();
        case 12:
          txs.add(r.readString());
        case 13:
          taxes = r.readVarint();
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

  static Taxonomy _decodeTaxonomy(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String? id, name, source;
    final dims = <String>[];
    final flat = <(String? parentId, Classification cls)>[];
    final preserved = <Uint8List>[];

    while (!r.isEof) {
      final fieldStart = r.position;
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      switch (field) {
        case 1:
          id = r.readString();
        case 2:
          name = r.readString();
        case 3:
          source = r.readString();
        case 4:
          dims.add(r.readString());
        case 5:
          flat.add(_decodeClassificationNode(r.readBytes()));
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }

    final byId = {for (final item in flat) item.$2.id: item.$2};
    Classification? root;
    for (final (parentId, cls) in flat) {
      if (parentId == null || !byId.containsKey(parentId)) {
        root ??= cls;
      } else {
        byId[parentId]!.children.add(cls);
      }
    }
    return Taxonomy(
      id: id,
      name: name ?? 'Taxonomy',
      source: source,
      dimensions: dims,
      root: root ?? Classification(name: name ?? 'Root', weight: 10000),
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
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      switch (field) {
        case 1:
          id = r.readString();
        case 2:
          parentId = r.readString();
        case 3:
          name = r.readString();
        case 4:
          note = r.readString();
        case 5:
          color = r.readString();
        case 6:
          weight = r.readVarint();
        case 7:
          rank = r.readVarint();
        case 9:
          final a = _decodeAssignment(r.readBytes());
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
    int weight = PpScale.weightFactor, rank = 0;
    final preserved = <Uint8List>[];
    while (!r.isEof) {
      final fieldStart = r.position;
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      switch (field) {
        case 1:
          vehicleUuid = r.readString();
        case 2:
          weight = r.readVarint();
        case 3:
          rank = r.readVarint();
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
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      if (field == 1) {
        k = r.readString();
      } else if (field == 2) {
        v = r.readString();
      } else {
        r.skipField(wire);
      }
    }
    if (k == null) return null;
    return (k, v ?? '');
  }

}
