import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import '../models/portfolio_models.dart';

/// Wire-compatible Portfolio Performance Protobuf (`PPPBV1` / `client.proto`)
/// binary encoder & decoder — pure Dart with zero external codegen.
class PortfolioProtobufCodec {
  static final Uint8List magicHeader = Uint8List.fromList(utf8.encode('PPPBV1'));

  static bool isProtobufPayload(Uint8List bytes) {
    if (bytes.length < magicHeader.length) return false;
    for (int i = 0; i < magicHeader.length; i++) {
      if (bytes[i] != magicHeader[i]) return false;
    }
    return true;
  }

  /// Encodes a [PortfolioClient] into `PPPBV1` + serialized `PClient` protobuf bytes.
  static Uint8List encode(PortfolioClient client) {
    final w = _ProtoWriter();
    w.writeVarintField(1, client.version);

    // 2: securities
    for (final s in client.securities) {
      w.writeBytesField(2, _encodeSecurity(s));
    }
    // 3: accounts
    for (final a in client.accounts) {
      w.writeBytesField(3, _encodeAccount(a));
    }
    // 4: portfolios
    for (final p in client.portfolios) {
      w.writeBytesField(4, _encodePortfolio(p));
    }
    // 5: unified transactions (deduplicating buySell / portfolioTransfer / accountTransfer as in client.proto!)
    final emittedAccountTx = <String>{};
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        if (tx.type == PortfolioTransactionType.transferIn &&
            tx.crossEntry?.type == CrossEntryType.portfolioTransfer) {
          continue; // emitted together with transferOut
        }
        AccountTransaction? paired;
        if (tx.crossEntry?.type == CrossEntryType.buySell &&
            tx.crossEntry?.accountTransactionUuid != null) {
          emittedAccountTx.add(tx.crossEntry!.accountTransactionUuid!);
          final acc = client.findAccountByUuid(tx.crossEntry!.accountUuid);
          paired = acc?.transactions
              .where((t) => t.uuid == tx.crossEntry!.accountTransactionUuid)
              .firstOrNull;
        }
        w.writeBytesField(5, _encodePortfolioTransaction(port, tx, paired));
      }
    }
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (emittedAccountTx.contains(tx.uuid)) continue;
        if (tx.type == AccountTransactionType.transferIn &&
            tx.crossEntry?.type == CrossEntryType.accountTransfer) {
          continue; // emitted with transferOut
        }
        AccountTransaction? pairedTransferIn;
        if (tx.type == AccountTransactionType.transferOut &&
            tx.crossEntry?.type == CrossEntryType.accountTransfer &&
            tx.crossEntry?.accountToUuid != null) {
          final toAcc = client.findAccountByUuid(tx.crossEntry!.accountToUuid);
          if (toAcc != null && tx.crossEntry!.accountToTxUuid != null) {
            pairedTransferIn = toAcc.transactions
                .where((t) => t.uuid == tx.crossEntry!.accountToTxUuid)
                .firstOrNull;
          }
        }
        w.writeBytesField(
          5,
          _encodeAccountTransaction(acc, tx, pairedTransferIn: pairedTransferIn),
        );
      }
    }
    // 6: plans
    for (final plan in client.plans) {
      w.writeBytesField(6, _encodePlan(plan));
    }
    // 7: watchlists
    for (final wl in client.watchlists) {
      w.writeBytesField(7, _encodeWatchlist(wl));
    }
    // 8: taxonomies
    for (final tax in client.taxonomies) {
      w.writeBytesField(8, _encodeTaxonomy(tax));
    }
    // 10: properties map<string, string>
    for (final entry in client.properties.entries) {
      final mw = _ProtoWriter()
        ..writeStringField(1, entry.key)
        ..writeStringField(2, entry.value);
      w.writeBytesField(10, mw.toBytes());
    }
    // 12: baseCurrency
    w.writeStringField(12, client.baseCurrency);
    // Preserve any unknown desktop fields (dashboards, settings, attributes, etc.) losslessly
    for (final rawField in client.preservedProtobufFields) {
      w.writeRawBytes(rawField);
    }

    final out = BytesBuilder(copy: false)
      ..add(magicHeader)
      ..add(w.toBytes());
    return out.toBytes();
  }

  /// Decodes `PPPBV1` + serialized `PClient` protobuf bytes into a [PortfolioClient].
  static PortfolioClient decode(Uint8List bytes) {
    if (!isProtobufPayload(bytes)) {
      throw const FormatException('Missing PPPBV1 header in binary portfolio file.');
    }
    final r = _ProtoReader(Uint8List.sublistView(bytes, magicHeader.length));
    final client = PortfolioClient();
    final rawTxs = <Uint8List>[];

    while (!r.isEof) {
      final fieldStart = r.position;
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      switch (field) {
        case 1:
          client.version = r.readVarint();
        case 2:
          client.securities.add(_decodeSecurity(r.readBytes()));
        case 3:
          client.accounts.add(_decodeAccount(r.readBytes()));
        case 4:
          client.portfolios.add(_decodePortfolio(r.readBytes()));
        case 5:
          rawTxs.add(r.readBytes());
        case 6:
          client.plans.add(_decodePlan(r.readBytes()));
        case 7:
          client.watchlists.add(_decodeWatchlist(r.readBytes()));
        case 8:
          client.taxonomies.add(_decodeTaxonomy(r.readBytes()));
        case 10:
          final kv = _decodeMapEntry(r.readBytes());
          if (kv != null) client.properties[kv.$1] = kv.$2;
        case 12:
          client.baseCurrency = r.readString();
        default:
          client.preservedProtobufFields.add(r.captureUnknownField(fieldStart, wire));
      }
    }

    // Attach decoded PTransactions to their Accounts / Portfolios
    for (final txBytes in rawTxs) {
      _decodeAndAttachTransaction(client, txBytes);
    }

    // Fix vehicleType (account vs security) on taxonomy assignments using parsed account UUIDs
    final accountUuids = client.accounts.map((a) => a.uuid).toSet();
    void fixClassificationVehicles(Classification cls) {
      for (int i = 0; i < cls.assignments.length; i++) {
        final a = cls.assignments[i];
        if (accountUuids.contains(a.vehicleUuid) &&
            a.vehicleType != InvestmentVehicleType.account) {
          cls.assignments[i] = ClassificationAssignment(
            vehicleType: InvestmentVehicleType.account,
            vehicleUuid: a.vehicleUuid,
            weight: a.weight,
            rank: a.rank,
          );
        }
      }
      for (final c in cls.children) {
        fixClassificationVehicles(c);
      }
    }

    for (final tax in client.taxonomies) {
      fixClassificationVehicles(tax.root);
    }

    return client;
  }

  // ---------------------------------------------------------------------------
  // MESSAGE ENCODERS
  // ---------------------------------------------------------------------------

  static Uint8List _encodeSecurity(Security s) {
    final w = _ProtoWriter();
    w.writeStringField(1, s.uuid);
    if (s.onlineId != null) w.writeStringField(2, s.onlineId!);
    w.writeStringField(3, s.name);
    w.writeStringField(4, s.currencyCode);
    if (s.note != null && s.note!.isNotEmpty) w.writeStringField(6, s.note!);
    if (s.isin != null && s.isin!.isNotEmpty) w.writeStringField(7, s.isin!);
    if (s.tickerSymbol != null && s.tickerSymbol!.isNotEmpty) w.writeStringField(8, s.tickerSymbol!);
    if (s.wkn != null && s.wkn!.isNotEmpty) w.writeStringField(9, s.wkn!);
    if (s.feed != null && s.feed!.isNotEmpty) w.writeStringField(11, s.feed!);
    if (s.feedUrl != null && s.feedUrl!.isNotEmpty) w.writeStringField(12, s.feedUrl!);
    for (final p in s.prices) {
      final pw = _ProtoWriter()
        ..writeVarintField(1, _toEpochDay(p.date))
        ..writeVarintField(2, p.valueRaw);
      w.writeBytesField(13, pw.toBytes());
    }
    if (s.latestFeed != null) w.writeStringField(14, s.latestFeed!);
    if (s.latestFeedUrl != null) w.writeStringField(15, s.latestFeedUrl!);
    if (s.latest != null) {
      final lw = _ProtoWriter()
        ..writeVarintField(1, _toEpochDay(s.latest!.date))
        ..writeVarintField(2, s.latest!.valueRaw)
        ..writeVarintField(3, s.latest!.highRaw)
        ..writeVarintField(4, s.latest!.lowRaw)
        ..writeVarintField(5, s.latest!.volume);
      for (final raw in s.latest!.preservedProtobufFields) {
        lw.writeRawBytes(raw);
      }
      w.writeBytesField(16, lw.toBytes());
    }
    for (final ev in s.events) {
      final ew = _ProtoWriter()
        ..writeVarintField(1, _toEpochDay(ev.date))
        ..writeStringField(2, ev.type);
      if (ev.details != null && ev.details!.isNotEmpty) ew.writeStringField(3, ev.details!);
      if (ev.source != null && ev.source!.isNotEmpty) ew.writeStringField(4, ev.source!);
      for (final raw in ev.preservedProtobufFields) {
        ew.writeRawBytes(raw);
      }
      w.writeBytesField(18, ew.toBytes());
    }
    if (s.isRetired) w.writeVarintField(20, 1);
    if (s.updatedAt != null) w.writeBytesField(21, _encodeTimestamp(s.updatedAt!));
    for (final rawField in s.preservedProtobufFields) {
      w.writeRawBytes(rawField);
    }
    return w.toBytes();
  }

  static Uint8List _encodeAccount(Account a) {
    final w = _ProtoWriter();
    w.writeStringField(1, a.uuid);
    w.writeStringField(2, a.name);
    w.writeStringField(3, a.currencyCode);
    if (a.note != null && a.note!.isNotEmpty) w.writeStringField(4, a.note!);
    if (a.isRetired) w.writeVarintField(5, 1);
    if (a.updatedAt != null) w.writeBytesField(7, _encodeTimestamp(a.updatedAt!));
    for (final raw in a.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

  static Uint8List _encodePortfolio(Portfolio p) {
    final w = _ProtoWriter();
    w.writeStringField(1, p.uuid);
    w.writeStringField(2, p.name);
    if (p.note != null && p.note!.isNotEmpty) w.writeStringField(3, p.note!);
    if (p.isRetired) w.writeVarintField(4, 1);
    if (p.referenceAccountUuid != null) w.writeStringField(5, p.referenceAccountUuid!);
    if (p.updatedAt != null) w.writeBytesField(7, _encodeTimestamp(p.updatedAt!));
    for (final raw in p.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

  static Uint8List _encodePortfolioTransaction(
    Portfolio port,
    PortfolioTransaction tx,
    AccountTransaction? pairedAccTx,
  ) {
    final w = _ProtoWriter();
    w.writeStringField(1, tx.uuid);
    final protoType = switch (tx.type) {
      PortfolioTransactionType.buy => 0,
      PortfolioTransactionType.sell => 1,
      PortfolioTransactionType.deliveryInbound => 2,
      PortfolioTransactionType.deliveryOutbound => 3,
      PortfolioTransactionType.transferIn || PortfolioTransactionType.transferOut => 4,
    };
    w.writeVarintField(2, protoType);
    if (tx.crossEntry?.accountUuid != null) w.writeStringField(3, tx.crossEntry!.accountUuid!);
    w.writeStringField(4, port.uuid);
    if (tx.crossEntry?.type == CrossEntryType.portfolioTransfer) {
      if (tx.crossEntry!.portfolioToUuid != null) {
        w.writeStringField(6, tx.crossEntry!.portfolioToUuid!);
      }
      if (tx.crossEntry!.portfolioToTxUuid != null) {
        w.writeStringField(7, tx.crossEntry!.portfolioToTxUuid!);
      }
    } else if (pairedAccTx != null) {
      w.writeStringField(7, pairedAccTx.uuid);
    }
    w.writeBytesField(9, _encodeTimestamp(tx.date));
    w.writeStringField(10, tx.currencyCode);
    w.writeVarintField(11, tx.amountRaw);
    w.writeVarintField(12, tx.sharesRaw);
    if (tx.note != null && tx.note!.isNotEmpty) w.writeStringField(13, tx.note!);
    w.writeStringField(14, tx.securityUuid);
    for (final u in tx.units) {
      w.writeBytesField(15, _encodeUnit(u));
    }
    if (tx.updatedAt != null) w.writeBytesField(16, _encodeTimestamp(tx.updatedAt!));
    if (tx.source != null && tx.source!.isNotEmpty) w.writeStringField(17, tx.source!);
    for (final raw in tx.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

  static Uint8List _encodeAccountTransaction(
    Account acc,
    AccountTransaction tx, {
    AccountTransaction? pairedTransferIn,
  }) {
    final w = _ProtoWriter();
    w.writeStringField(1, tx.uuid);
    final protoType = switch (tx.type) {
      AccountTransactionType.transferOut || AccountTransactionType.transferIn => 5,
      AccountTransactionType.deposit => 6,
      AccountTransactionType.removal => 7,
      AccountTransactionType.dividends => 8,
      AccountTransactionType.interest => 9,
      AccountTransactionType.interestCharge => 10,
      AccountTransactionType.taxes => 11,
      AccountTransactionType.taxRefund => 12,
      AccountTransactionType.fees => 13,
      AccountTransactionType.feesRefund => 14,
      AccountTransactionType.buy => 0,
      AccountTransactionType.sell => 1,
    };
    w.writeVarintField(2, protoType);
    w.writeStringField(3, acc.uuid);
    if (tx.crossEntry?.accountToUuid != null) w.writeStringField(5, tx.crossEntry!.accountToUuid!);
    if (tx.crossEntry?.accountToTxUuid != null) {
      w.writeStringField(7, tx.crossEntry!.accountToTxUuid!);
    }
    w.writeBytesField(9, _encodeTimestamp(tx.date));
    w.writeStringField(10, tx.currencyCode);
    w.writeVarintField(11, tx.amountRaw);
    if (tx.sharesRaw != 0) w.writeVarintField(12, tx.sharesRaw);
    if (tx.note != null && tx.note!.isNotEmpty) w.writeStringField(13, tx.note!);
    if (tx.securityUuid != null) w.writeStringField(14, tx.securityUuid!);

    // Preserve multi-currency cash transfer destination amount as a GROSS_VALUE forex unit
    // (matches Portfolio Performance Desktop client.proto).
    bool hasMatchingForexGross = false;
    for (final u in tx.units) {
      if (pairedTransferIn != null &&
          u.type == TransactionUnitType.grossValue &&
          u.forexCurrencyCode == pairedTransferIn.currencyCode &&
          u.forexAmountRaw == pairedTransferIn.amountRaw) {
        hasMatchingForexGross = true;
      }
      w.writeBytesField(15, _encodeUnit(u));
    }
    if (pairedTransferIn != null &&
        pairedTransferIn.currencyCode != tx.currencyCode &&
        !hasMatchingForexGross) {
      final forexUnit = TransactionUnit(
        type: TransactionUnitType.grossValue,
        currencyCode: tx.currencyCode,
        amountRaw: tx.amountRaw,
        forexCurrencyCode: pairedTransferIn.currencyCode,
        forexAmountRaw: pairedTransferIn.amountRaw,
        exchangeRate: pairedTransferIn.amountRaw > 0
            ? tx.amountRaw / pairedTransferIn.amountRaw
            : null,
      );
      w.writeBytesField(15, _encodeUnit(forexUnit));
    }
    if (tx.updatedAt != null) w.writeBytesField(16, _encodeTimestamp(tx.updatedAt!));
    if (tx.source != null && tx.source!.isNotEmpty) w.writeStringField(17, tx.source!);
    for (final raw in tx.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

  static Uint8List _encodeUnit(TransactionUnit u) {
    final w = _ProtoWriter();
    final t = switch (u.type) {
      TransactionUnitType.grossValue => 0,
      TransactionUnitType.tax => 1,
      TransactionUnitType.fee => 2,
    };
    w.writeVarintField(1, t);
    w.writeVarintField(2, u.amountRaw);
    w.writeStringField(3, u.currencyCode);
    if (u.forexAmountRaw != null) w.writeVarintField(4, u.forexAmountRaw!);
    if (u.forexCurrencyCode != null) w.writeStringField(5, u.forexCurrencyCode!);
    if (u.exchangeRate != null && u.exchangeRate! > 0) {
      w.writeBytesField(6, _encodeDecimalValue(u.exchangeRate!));
    }
    for (final raw in u.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

  /// Encodes a positive decimal into Portfolio Performance's `PDecimalValue`
  /// (field 1: uint32 scale, field 2: uint32 precision, field 3: big-endian BigInteger bytes).
  static Uint8List _encodeDecimalValue(double value) {
    const scale = 8;
    final scaledInt = BigInt.from((value * 100000000).round());
    final digits = scaledInt.abs().toString().length;
    final rawBytes = _bigIntToBigEndianSigned(scaledInt);
    final w = _ProtoWriter()
      ..writeVarintField(1, scale)
      ..writeVarintField(2, digits)
      ..writeBytesField(3, rawBytes);
    return w.toBytes();
  }

  static double? _decodeDecimalValue(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int scale = 0;
    Uint8List? rawVal;
    while (!r.isEof) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      if (field == 1) {
        scale = r.readVarint();
      } else if (field == 3) {
        rawVal = r.readBytes();
      } else {
        r.skipField(wire);
      }
    }
    if (rawVal == null || rawVal.isEmpty) return null;
    final unscaled = _bigEndianSignedToBigInt(rawVal);
    return unscaled.toDouble() / math.pow(10, scale);
  }

  static Uint8List _bigIntToBigEndianSigned(BigInt n) {
    if (n == BigInt.zero) return Uint8List.fromList([0]);
    final out = <int>[];
    var v = n;
    while (v > BigInt.zero) {
      out.add((v & BigInt.from(0xFF)).toInt());
      v = v >> 8;
    }
    if ((out.last & 0x80) != 0) out.add(0);
    return Uint8List.fromList(out.reversed.toList());
  }

  static BigInt _bigEndianSignedToBigInt(Uint8List bytes) {
    final isNeg = (bytes[0] & 0x80) != 0;
    BigInt result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    if (isNeg) {
      result -= BigInt.one << (bytes.length * 8);
    }
    return result;
  }

  static Uint8List _encodeWatchlist(Watchlist wl) {
    final w = _ProtoWriter()..writeStringField(1, wl.name);
    for (final id in wl.securityUuids) {
      w.writeStringField(2, id);
    }
    for (final raw in wl.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

  static Uint8List _encodePlan(InvestmentPlan plan) {
    final w = _ProtoWriter()..writeStringField(1, plan.name);
    if (plan.note != null && plan.note!.isNotEmpty) w.writeStringField(2, plan.note!);
    if (plan.securityUuid != null) w.writeStringField(3, plan.securityUuid!);
    if (plan.portfolioUuid != null) w.writeStringField(4, plan.portfolioUuid!);
    if (plan.accountUuid != null) w.writeStringField(5, plan.accountUuid!);
    if (plan.autoGenerate) w.writeVarintField(7, 1);
    w.writeVarintField(8, _toEpochDay(plan.startDate));
    w.writeVarintField(9, plan.intervalMonths);
    w.writeVarintField(10, plan.amountRaw);
    w.writeVarintField(11, plan.feesRaw);
    for (final txId in plan.transactionUuids) {
      w.writeStringField(12, txId);
    }
    w.writeVarintField(13, plan.taxesRaw);
    for (final raw in plan.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

  static Uint8List _encodeTaxonomy(Taxonomy tax) {
    final w = _ProtoWriter()
      ..writeStringField(1, tax.id)
      ..writeStringField(2, tax.name);
    if (tax.source != null && tax.source!.isNotEmpty) w.writeStringField(3, tax.source!);
    for (final d in tax.dimensions) {
      w.writeStringField(4, d);
    }

    void emitCls(Classification cls, String? parentId) {
      final cw = _ProtoWriter()..writeStringField(1, cls.id);
      if (parentId != null) cw.writeStringField(2, parentId);
      cw.writeStringField(3, cls.name);
      if (cls.note != null && cls.note!.isNotEmpty) cw.writeStringField(4, cls.note!);
      if (cls.colorHex != null && cls.colorHex!.isNotEmpty) cw.writeStringField(5, cls.colorHex!);
      cw.writeVarintField(6, cls.weight);
      cw.writeVarintField(7, cls.rank);
      for (final a in cls.assignments) {
        final aw = _ProtoWriter()
          ..writeStringField(1, a.vehicleUuid)
          ..writeVarintField(2, a.weight)
          ..writeVarintField(3, a.rank);
        for (final raw in a.preservedProtobufFields) {
          aw.writeRawBytes(raw);
        }
        cw.writeBytesField(9, aw.toBytes());
      }
      for (final raw in cls.preservedProtobufFields) {
        cw.writeRawBytes(raw);
      }
      w.writeBytesField(5, cw.toBytes());
      for (final child in cls.children) {
        emitCls(child, cls.id);
      }
    }

    emitCls(tax.root, null);
    for (final raw in tax.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

  /// Encodes wall-clock LocalDateTime components as UTC epoch seconds
  /// (exact match with Portfolio Performance Desktop's `client.proto` LocalDateTime convention).
  static Uint8List _encodeTimestamp(DateTime dt) {
    final secs = DateTime.utc(
      dt.year,
      dt.month,
      dt.day,
      dt.hour,
      dt.minute,
      dt.second,
    ).millisecondsSinceEpoch ~/ 1000;
    final w = _ProtoWriter()..writeVarintField(1, secs);
    return w.toBytes();
  }

  // ---------------------------------------------------------------------------
  // MESSAGE DECODERS
  // ---------------------------------------------------------------------------

  static Security _decodeSecurity(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String? uuid, onlineId, name, currency, note, isin, ticker, wkn, feed, feedUrl, lFeed, lFeedUrl;
    bool isRetired = false;
    final prices = <SecurityPrice>[];
    final events = <SecurityEvent>[];
    final preserved = <Uint8List>[];
    LatestSecurityPrice? latest;
    DateTime? updatedAt;

    while (!r.isEof) {
      final fieldStart = r.position;
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      switch (field) {
        case 1:
          uuid = r.readString();
        case 2:
          onlineId = r.readString();
        case 3:
          name = r.readString();
        case 4:
          currency = r.readString();
        case 6:
          note = r.readString();
        case 7:
          isin = r.readString();
        case 8:
          ticker = r.readString();
        case 9:
          wkn = r.readString();
        case 11:
          feed = r.readString();
        case 12:
          feedUrl = r.readString();
        case 13:
          prices.add(_decodeHistoricalPrice(r.readBytes()));
        case 14:
          lFeed = r.readString();
        case 15:
          lFeedUrl = r.readString();
        case 16:
          latest = _decodeFullPrice(r.readBytes());
        case 18:
          events.add(_decodeSecurityEvent(r.readBytes()));
        case 20:
          isRetired = r.readVarint() != 0;
        case 21:
          updatedAt = _decodeTimestamp(r.readBytes());
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    prices.sort((a, b) => a.date.compareTo(b.date));
    return Security(
      uuid: uuid,
      onlineId: onlineId,
      name: name ?? 'Unnamed Security',
      currencyCode: currency ?? 'EUR',
      note: note,
      isin: isin,
      tickerSymbol: ticker,
      wkn: wkn,
      feed: feed,
      feedUrl: feedUrl,
      latestFeed: lFeed,
      latestFeedUrl: lFeedUrl,
      prices: prices,
      latest: latest,
      isRetired: isRetired,
      updatedAt: updatedAt,
      events: events,
      preservedProtobufFields: preserved,
    );
  }

  static SecurityEvent _decodeSecurityEvent(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int epochDay = 0;
    String type = 'NOTE';
    String? details;
    String? source;
    final preserved = <Uint8List>[];
    while (!r.isEof) {
      final fieldStart = r.position;
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      switch (field) {
        case 1:
          epochDay = r.readVarint();
        case 2:
          type = r.readString();
        case 3:
          details = r.readString();
        case 4:
          source = r.readString();
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    return SecurityEvent(
      type: type,
      date: _fromEpochDay(epochDay),
      details: details,
      source: source,
      preservedProtobufFields: preserved,
    );
  }

  static SecurityPrice _decodeHistoricalPrice(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int epochDay = 0, close = 0;
    while (!r.isEof) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      if (field == 1) {
        epochDay = r.readVarint();
      } else if (field == 2) {
        close = r.readVarint();
      } else {
        r.skipField(wire);
      }
    }
    return SecurityPrice(date: _fromEpochDay(epochDay), valueRaw: close);
  }

  static LatestSecurityPrice _decodeFullPrice(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int epochDay = 0, close = 0, high = -1, low = -1, vol = -1;
    final preserved = <Uint8List>[];
    while (!r.isEof) {
      final fieldStart = r.position;
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      switch (field) {
        case 1:
          epochDay = r.readVarint();
        case 2:
          close = r.readVarint();
        case 3:
          high = r.readVarint();
        case 4:
          low = r.readVarint();
        case 5:
          vol = r.readVarint();
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    return LatestSecurityPrice(
      date: _fromEpochDay(epochDay),
      valueRaw: close,
      highRaw: high,
      lowRaw: low,
      volume: vol,
      preservedProtobufFields: preserved,
    );
  }

  static Account _decodeAccount(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String? uuid, name, curr, note;
    bool retired = false;
    DateTime? updatedAt;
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
          name = r.readString();
        case 3:
          curr = r.readString();
        case 4:
          note = r.readString();
        case 5:
          retired = r.readVarint() != 0;
        case 7:
          updatedAt = _decodeTimestamp(r.readBytes());
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    return Account(
      uuid: uuid,
      name: name ?? 'Account',
      currencyCode: curr ?? 'EUR',
      note: note,
      isRetired: retired,
      updatedAt: updatedAt,
      preservedProtobufFields: preserved,
    );
  }

  static Portfolio _decodePortfolio(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    String? uuid, name, note, refAcc;
    bool retired = false;
    DateTime? updatedAt;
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
          name = r.readString();
        case 3:
          note = r.readString();
        case 4:
          retired = r.readVarint() != 0;
        case 5:
          refAcc = r.readString();
        case 7:
          updatedAt = _decodeTimestamp(r.readBytes());
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    return Portfolio(
      uuid: uuid,
      name: name ?? 'Portfolio',
      note: note,
      isRetired: retired,
      referenceAccountUuid: refAcc,
      updatedAt: updatedAt,
      preservedProtobufFields: preserved,
    );
  }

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
          date = _decodeTimestamp(r.readBytes());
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
          updatedAt = _decodeTimestamp(r.readBytes());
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
          exRate = _decodeDecimalValue(r.readBytes());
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
    int epochDay = _toEpochDay(DateTime.now()), interval = 1, amount = 0, fees = 0, taxes = 0;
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
      startDate: _fromEpochDay(epochDay),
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

  /// Decodes UTC epoch seconds back into wall-clock LocalDateTime components
  /// without applying any local timezone offset shift (prevents -1 day bug west of UTC).
  static DateTime _decodeTimestamp(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int secs = 0;
    while (!r.isEof) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      if (field == 1) {
        secs = r.readVarint();
      } else {
        r.skipField(wire);
      }
    }
    final utc = DateTime.fromMillisecondsSinceEpoch(secs * 1000, isUtc: true);
    return DateTime(utc.year, utc.month, utc.day, utc.hour, utc.minute, utc.second);
  }

  static int _toEpochDay(DateTime dt) =>
      DateTime.utc(dt.year, dt.month, dt.day).millisecondsSinceEpoch ~/ 86400000;

  static DateTime _fromEpochDay(int epochDay) {
    final utc = DateTime.fromMillisecondsSinceEpoch(epochDay * 86400000, isUtc: true);
    return DateTime(utc.year, utc.month, utc.day);
  }
}

// =============================================================================
// MINIMAL PROTO3 WIRE WRITER & READER
// =============================================================================

class _ProtoWriter {
  final _buf = BytesBuilder(copy: false);

  void writeVarintField(int fieldNumber, int value) {
    if (value == 0) return;
    _writeVarint((fieldNumber << 3) | 0);
    _writeVarint(value);
  }

  void writeStringField(int fieldNumber, String value) {
    if (value.isEmpty) return;
    writeBytesField(fieldNumber, Uint8List.fromList(utf8.encode(value)));
  }

  void writeBytesField(int fieldNumber, Uint8List bytes) {
    _writeVarint((fieldNumber << 3) | 2);
    _writeVarint(bytes.length);
    _buf.add(bytes);
  }

  /// Appends a verbatim raw Protobuf field (tag + payload) captured on decode.
  void writeRawBytes(Uint8List rawField) {
    _buf.add(rawField);
  }

  void _writeVarint(int value) {
    var v = value;
    while (true) {
      if ((v & ~0x7F) == 0) {
        _buf.addByte(v & 0x7F);
        return;
      }
      _buf.addByte((v & 0x7F) | 0x80);
      v = v >>> 7;
    }
  }

  Uint8List toBytes() => _buf.toBytes();
}

class _ProtoReader {
  final Uint8List _data;
  int _pos = 0;

  _ProtoReader(this._data);

  bool get isEof => _pos >= _data.length;
  int get position => _pos;

  Uint8List captureUnknownField(int fieldStartPos, int wireType) {
    skipField(wireType);
    return Uint8List.fromList(Uint8List.sublistView(_data, fieldStartPos, _pos));
  }

  int readVarint() {
    int result = 0;
    int shift = 0;
    int bytesRead = 0;
    while (_pos < _data.length) {
      if (bytesRead >= 10) {
        throw const FormatException('Corrupted protobuf varint (exceeds 10 bytes)');
      }
      final b = _data[_pos++];
      bytesRead++;
      result |= (b & 0x7F) << shift;
      if ((b & 0x80) == 0) return result;
      shift += 7;
    }
    throw const FormatException('Truncated protobuf varint');
  }

  Uint8List readBytes() {
    final len = readVarint();
    if (len < 0 || _pos + len > _data.length) {
      throw const FormatException('Truncated protobuf length-delimited field');
    }
    final slice = Uint8List.sublistView(_data, _pos, _pos + len);
    _pos += len;
    return slice;
  }

  String readString() => utf8.decode(readBytes());

  void skipField(int wireType) {
    switch (wireType) {
      case 0:
        readVarint();
      case 1:
        if (_pos + 8 > _data.length) {
          throw const FormatException('Truncated protobuf 64-bit fixed field');
        }
        _pos += 8;
      case 2:
        final len = readVarint();
        if (len < 0 || _pos + len > _data.length) {
          throw const FormatException('Truncated or invalid protobuf length-delimited field');
        }
        _pos += len;
      case 5:
        if (_pos + 4 > _data.length) {
          throw const FormatException('Truncated protobuf 32-bit fixed field');
        }
        _pos += 4;
      default:
        throw FormatException('Unsupported protobuf wire type $wireType');
    }
  }
}
