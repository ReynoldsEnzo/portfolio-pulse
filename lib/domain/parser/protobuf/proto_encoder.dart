part of '../portfolio_protobuf_codec.dart';

class _ProtoEncoder {
  // ---------------------------------------------------------------------------
  // MESSAGE ENCODERS
  // ---------------------------------------------------------------------------

  static Uint8List _encodeSecurity(Security s, {bool includeCachedQuotes = true}) {
    final w = _ProtoWriter();
    final encPrices = s.pricesForEncoding(includeCached: includeCachedQuotes);
    final encLatest = s.latestForEncoding(includeCached: includeCachedQuotes);
    final encUpdatedAt = s.updatedAtForEncoding(includeCached: includeCachedQuotes);
    w.writeStringField(1, s.uuid);
    if (s.onlineId != null) w.writeStringField(2, s.onlineId!);
    w.writeStringField(3, s.name);
    if (s.currencyCode.isNotEmpty) w.writeStringField(4, s.currencyCode);
    if (s.note != null && s.note!.isNotEmpty) w.writeStringField(6, s.note!);
    if (s.isin != null && s.isin!.isNotEmpty) w.writeStringField(7, s.isin!);
    if (s.tickerSymbol != null && s.tickerSymbol!.isNotEmpty) w.writeStringField(8, s.tickerSymbol!);
    if (s.wkn != null && s.wkn!.isNotEmpty) w.writeStringField(9, s.wkn!);
    if (s.feed != null && s.feed!.isNotEmpty) w.writeStringField(11, s.feed!);
    if (s.feedUrl != null && s.feedUrl!.isNotEmpty) w.writeStringField(12, s.feedUrl!);
    // Encode historical prices directly into parent writer (zero intermediate allocations).
    for (final p in encPrices) {
      w.writeHistoricalPriceField(
        13,
        _ProtoWireHelpers._toEpochDay(p.date),
        p.valueRaw,
      );
    }
    if (s.latestFeed != null) w.writeStringField(14, s.latestFeed!);
    if (s.latestFeedUrl != null) w.writeStringField(15, s.latestFeedUrl!);
    if (encLatest != null) {
      final lw = _ProtoWriter()
        ..writeVarintField(1, _ProtoWireHelpers._toEpochDay(encLatest.date))
        ..writeVarintField(2, encLatest.valueRaw)
        ..writeVarintField(3, encLatest.highRaw)
        ..writeVarintField(4, encLatest.lowRaw)
        ..writeVarintField(5, encLatest.volume);
      for (final raw in encLatest.preservedProtobufFields) {
        lw.writeRawBytes(raw);
      }
      w.writeBytesField(16, lw.toBytes());
    }
    for (final ev in s.events) {
      final ew = _ProtoWriter()
        ..writeVarintField(1, _ProtoWireHelpers._toEpochDay(ev.date))
        ..writeStringField(2, ev.type);
      if (ev.details != null && ev.details!.isNotEmpty) ew.writeStringField(3, ev.details!);
      if (ev.source != null && ev.source!.isNotEmpty) ew.writeStringField(4, ev.source!);
      for (final raw in ev.preservedProtobufFields) {
        ew.writeRawBytes(raw);
      }
      w.writeBytesField(18, ew.toBytes());
    }
    if (s.isRetired) w.writeVarintField(20, 1);
    if (encUpdatedAt != null) {
      w.writeBytesField(21, _ProtoWireHelpers._encodeUtcInstant(encUpdatedAt));
    }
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
    if (a.updatedAt != null) w.writeBytesField(7, _ProtoWireHelpers._encodeUtcInstant(a.updatedAt!));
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
    if (p.updatedAt != null) w.writeBytesField(7, _ProtoWireHelpers._encodeUtcInstant(p.updatedAt!));
    for (final raw in p.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

  static bool _bytesEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameUnit(TransactionUnit a, TransactionUnit b) {
    return a.type == b.type &&
        a.currencyCode == b.currencyCode &&
        a.amountRaw == b.amountRaw &&
        a.forexCurrencyCode == b.forexCurrencyCode &&
        a.forexAmountRaw == b.forexAmountRaw &&
        a.exchangeRate == b.exchangeRate;
  }

  static Uint8List _encodePortfolioTransaction(
    Portfolio port,
    PortfolioTransaction tx,
    AccountTransaction? pairedAccTx, {
    PortfolioTransaction? pairedTransferIn,
  }) {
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
    if (tx.type == PortfolioTransactionType.transferIn) {
      // Unpaired/orphaned transferIn: omit source `portfolio` (field 4) and encode
      // destination in `otherPortfolio` (field 6) + `otherUuid` (field 7) so decoding
      // restores it as `transferIn` instead of inverting it to `transferOut`.
      w.writeStringField(6, port.uuid);
      w.writeStringField(7, tx.uuid);
    } else {
      if (pairedAccTx != null && tx.crossEntry?.accountUuid != null) {
        w.writeStringField(3, tx.crossEntry!.accountUuid!);
      }
      w.writeStringField(4, port.uuid);
      if (tx.type == PortfolioTransactionType.transferOut &&
          pairedTransferIn != null &&
          tx.crossEntry?.type == CrossEntryType.portfolioTransfer) {
        if (tx.crossEntry!.portfolioToUuid != null) {
          w.writeStringField(6, tx.crossEntry!.portfolioToUuid!);
        }
        if (tx.crossEntry!.portfolioToTxUuid != null) {
          w.writeStringField(7, tx.crossEntry!.portfolioToTxUuid!);
        }
        if (pairedTransferIn.updatedAt != null) {
          w.writeBytesField(8, _ProtoWireHelpers._encodeUtcInstant(pairedTransferIn.updatedAt!));
        }
      } else if (pairedAccTx != null) {
        w.writeStringField(7, pairedAccTx.uuid);
        if (pairedAccTx.updatedAt != null) {
          w.writeBytesField(8, _ProtoWireHelpers._encodeUtcInstant(pairedAccTx.updatedAt!));
        }
      }
    }
    w.writeBytesField(9, _ProtoWireHelpers._encodeLocalDateTime(tx.date));
    w.writeStringField(10, tx.currencyCode);
    w.writeVarintField(11, tx.amountRaw);
    w.writeVarintField(12, tx.sharesRaw);
    final effectiveNote = (tx.note != null && tx.note!.isNotEmpty)
        ? tx.note!
        : (pairedAccTx?.note != null && pairedAccTx!.note!.isNotEmpty)
            ? pairedAccTx.note!
            : (pairedTransferIn?.note != null && pairedTransferIn!.note!.isNotEmpty)
                ? pairedTransferIn.note!
                : null;
    if (effectiveNote != null) w.writeStringField(13, effectiveNote);
    w.writeStringField(14, tx.securityUuid);
    for (final u in tx.units) {
      w.writeBytesField(15, _encodeUnit(u));
    }
    if (pairedAccTx != null && pairedAccTx.units.isNotEmpty) {
      for (final u in pairedAccTx.units) {
        if (!tx.units.any((existing) => _sameUnit(existing, u))) {
          w.writeBytesField(15, _encodeUnit(u));
        }
      }
    }
    if (tx.updatedAt != null) w.writeBytesField(16, _ProtoWireHelpers._encodeUtcInstant(tx.updatedAt!));
    final effectiveSource = (tx.source != null && tx.source!.isNotEmpty)
        ? tx.source!
        : (pairedAccTx?.source != null && pairedAccTx!.source!.isNotEmpty)
            ? pairedAccTx.source!
            : (pairedTransferIn?.source != null && pairedTransferIn!.source!.isNotEmpty)
                ? pairedTransferIn.source!
                : null;
    if (effectiveSource != null) w.writeStringField(17, effectiveSource);
    for (final raw in tx.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    final extraPreserved = pairedAccTx?.preservedProtobufFields ??
        pairedTransferIn?.preservedProtobufFields ??
        const <Uint8List>[];
    for (final raw in extraPreserved) {
      if (!tx.preservedProtobufFields.any((existing) => _bytesEqual(existing, raw))) {
        w.writeRawBytes(raw);
      }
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
    if (tx.type == AccountTransactionType.transferIn) {
      // Unpaired/orphaned transferIn: omit source `account` (field 3) and encode
      // destination in `otherAccount` (field 5) + `otherUuid` (field 7) so decoding
      // restores it as `transferIn` instead of inverting it to `transferOut`.
      w.writeStringField(5, acc.uuid);
      w.writeStringField(7, tx.uuid);
    } else {
      w.writeStringField(3, acc.uuid);
      if (tx.type == AccountTransactionType.transferOut &&
          pairedTransferIn != null &&
          tx.crossEntry?.type == CrossEntryType.accountTransfer) {
        if (tx.crossEntry!.accountToUuid != null) {
          w.writeStringField(5, tx.crossEntry!.accountToUuid!);
        }
        if (tx.crossEntry!.accountToTxUuid != null) {
          w.writeStringField(7, tx.crossEntry!.accountToTxUuid!);
        }
        if (pairedTransferIn.updatedAt != null) {
          w.writeBytesField(8, _ProtoWireHelpers._encodeUtcInstant(pairedTransferIn.updatedAt!));
        }
      }
    }
    w.writeBytesField(9, _ProtoWireHelpers._encodeLocalDateTime(tx.date));
    w.writeStringField(10, tx.currencyCode);
    w.writeVarintField(11, tx.amountRaw);
    if (tx.sharesRaw != 0) w.writeVarintField(12, tx.sharesRaw);
    final effectiveNote = (tx.note != null && tx.note!.isNotEmpty)
        ? tx.note!
        : (pairedTransferIn?.note != null && pairedTransferIn!.note!.isNotEmpty)
            ? pairedTransferIn.note!
            : null;
    if (effectiveNote != null) w.writeStringField(13, effectiveNote);
    if (tx.securityUuid != null) w.writeStringField(14, tx.securityUuid!);

    // Preserve multi-currency cash transfer destination amount as a GROSS_VALUE forex unit
    // (matches Portfolio Performance Desktop client.proto).
    // Replace any stale or duplicate GROSS_VALUE forex units so edits to destination amount
    // or currency are never reverted on the next round-trip.
    bool hasMatchingForexGross = false;
    List<Uint8List> staleGrossPreserved = const [];
    final isCrossCurrencyTransfer =
        pairedTransferIn != null && pairedTransferIn.currencyCode != tx.currencyCode;
    for (final u in tx.units) {
      final isTransferForexGross = pairedTransferIn != null &&
          u.type == TransactionUnitType.grossValue &&
          u.forexAmountRaw != null;
      if (isTransferForexGross) {
        if (isCrossCurrencyTransfer &&
            !hasMatchingForexGross &&
            u.currencyCode == tx.currencyCode &&
            u.amountRaw == tx.amountRaw &&
            u.forexCurrencyCode == pairedTransferIn.currencyCode &&
            u.forexAmountRaw == pairedTransferIn.amountRaw) {
          hasMatchingForexGross = true;
          w.writeBytesField(15, _encodeUnit(u));
        } else if (staleGrossPreserved.isEmpty && u.preservedProtobufFields.isNotEmpty) {
          staleGrossPreserved = u.preservedProtobufFields;
        }
        continue;
      }
      w.writeBytesField(15, _encodeUnit(u));
    }
    if (isCrossCurrencyTransfer && !hasMatchingForexGross) {
      final forexUnit = TransactionUnit(
        type: TransactionUnitType.grossValue,
        currencyCode: tx.currencyCode,
        amountRaw: tx.amountRaw,
        forexCurrencyCode: pairedTransferIn.currencyCode,
        forexAmountRaw: pairedTransferIn.amountRaw,
        exchangeRate: pairedTransferIn.amountRaw > 0
            ? tx.amountRaw / pairedTransferIn.amountRaw
            : null,
        preservedProtobufFields: staleGrossPreserved,
      );
      w.writeBytesField(15, _encodeUnit(forexUnit));
    }
    if (tx.updatedAt != null) w.writeBytesField(16, _ProtoWireHelpers._encodeUtcInstant(tx.updatedAt!));
    final effectiveSource = (tx.source != null && tx.source!.isNotEmpty)
        ? tx.source!
        : (pairedTransferIn?.source != null && pairedTransferIn!.source!.isNotEmpty)
            ? pairedTransferIn.source!
            : null;
    if (effectiveSource != null) w.writeStringField(17, effectiveSource);
    for (final raw in tx.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    if (pairedTransferIn != null) {
      for (final raw in pairedTransferIn.preservedProtobufFields) {
        if (!tx.preservedProtobufFields.any((existing) => _bytesEqual(existing, raw))) {
          w.writeRawBytes(raw);
        }
      }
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
    if (u.forexAmountRaw != null) {
      w.writeVarintField(4, u.forexAmountRaw!, omitIfZero: false);
    }
    if (u.forexCurrencyCode != null) w.writeStringField(5, u.forexCurrencyCode!);
    if (u.exchangeRate != null && u.exchangeRate!.isFinite && u.exchangeRate! > 0) {
      w.writeBytesField(6, _ProtoWireHelpers._encodeDecimalValue(u.exchangeRate!));
    }
    for (final raw in u.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

  /// Encodes a positive decimal into Portfolio Performance's `PDecimalValue`
  /// (field 1: uint32 scale, field 2: uint32 precision, field 3: big-endian BigInteger bytes).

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
    w.writeVarintField(8, _ProtoWireHelpers._toEpochDay(plan.startDate));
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

    final visitedCls = Set<Classification>.identity();
    final stack = <(Classification cls, String? parentId)>[(tax.root, null)];
    while (stack.isNotEmpty) {
      final (cls, parentId) = stack.removeLast();
      if (!visitedCls.add(cls)) continue;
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
      for (int i = cls.children.length - 1; i >= 0; i--) {
        stack.add((cls.children[i], cls.id));
      }
    }
    for (final raw in tax.preservedProtobufFields) {
      w.writeRawBytes(raw);
    }
    return w.toBytes();
  }

}
