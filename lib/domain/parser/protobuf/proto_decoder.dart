part of '../portfolio_protobuf_codec.dart';

class _ProtoDecoder {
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
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          uuid = r.readStringField(wire, field);
        case 2:
          onlineId = r.readStringField(wire, field);
        case 3:
          name = r.readStringField(wire, field);
        case 4:
          currency = r.readStringField(wire, field);
        case 6:
          note = r.readStringField(wire, field);
        case 7:
          isin = r.readStringField(wire, field);
        case 8:
          ticker = r.readStringField(wire, field);
        case 9:
          wkn = r.readStringField(wire, field);
        case 11:
          feed = r.readStringField(wire, field);
        case 12:
          feedUrl = r.readStringField(wire, field);
        case 13:
          prices.add(_decodeHistoricalPrice(r.readBytesField(wire, field)));
        case 14:
          lFeed = r.readStringField(wire, field);
        case 15:
          lFeedUrl = r.readStringField(wire, field);
        case 16:
          latest = _decodeFullPrice(r.readBytesField(wire, field));
        case 18:
          events.add(_decodeSecurityEvent(r.readBytesField(wire, field)));
        case 20:
          isRetired = r.readVarintField(wire, field) != 0;
        case 21:
          updatedAt = _ProtoWireHelpers._decodeUtcInstant(r.readBytesField(wire, field));
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    final dedupedPrices = Security.sortAndDeduplicatePrices(prices);
    return Security(
      uuid: uuid,
      onlineId: onlineId,
      name: name ?? 'Unnamed Security',
      currencyCode: currency ?? '',
      note: note,
      isin: isin,
      tickerSymbol: ticker,
      wkn: wkn,
      feed: feed,
      feedUrl: feedUrl,
      latestFeed: lFeed,
      latestFeedUrl: lFeedUrl,
      prices: dedupedPrices,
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
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          epochDay = r.readVarintField(wire, field);
        case 2:
          type = r.readStringField(wire, field);
        case 3:
          details = r.readStringField(wire, field);
        case 4:
          source = r.readStringField(wire, field);
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    return SecurityEvent(
      type: type,
      date: _ProtoWireHelpers._fromEpochDay(epochDay),
      details: details,
      source: source,
      xmlTagName: type == 'DIVIDEND_PAYMENT' ? 'dividendEvent' : 'event',
      preservedProtobufFields: preserved,
    );
  }

  static SecurityPrice _decodeHistoricalPrice(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int epochDay = 0, close = 0;
    while (!r.isEof) {
      final (field, wire) = r.readTag();
      if (field == 1) {
        epochDay = r.readVarintField(wire, field);
      } else if (field == 2) {
        close = r.readVarintField(wire, field);
      } else {
        r.skipField(wire);
      }
    }
    return SecurityPrice(date: _ProtoWireHelpers._fromEpochDay(epochDay), valueRaw: close);
  }

  static LatestSecurityPrice _decodeFullPrice(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int epochDay = 0, close = 0, high = 0, low = 0, vol = 0;
    final preserved = <Uint8List>[];
    while (!r.isEof) {
      final fieldStart = r.position;
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          epochDay = r.readVarintField(wire, field);
        case 2:
          close = r.readVarintField(wire, field);
        case 3:
          high = r.readVarintField(wire, field);
        case 4:
          low = r.readVarintField(wire, field);
        case 5:
          vol = r.readVarintField(wire, field);
        default:
          preserved.add(r.captureUnknownField(fieldStart, wire));
      }
    }
    return LatestSecurityPrice(
      date: _ProtoWireHelpers._fromEpochDay(epochDay),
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
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          uuid = r.readStringField(wire, field);
        case 2:
          name = r.readStringField(wire, field);
        case 3:
          curr = r.readStringField(wire, field);
        case 4:
          note = r.readStringField(wire, field);
        case 5:
          retired = r.readVarintField(wire, field) != 0;
        case 7:
          updatedAt = _ProtoWireHelpers._decodeUtcInstant(r.readBytesField(wire, field));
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
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          uuid = r.readStringField(wire, field);
        case 2:
          name = r.readStringField(wire, field);
        case 3:
          note = r.readStringField(wire, field);
        case 4:
          retired = r.readVarintField(wire, field) != 0;
        case 5:
          refAcc = r.readStringField(wire, field);
        case 7:
          updatedAt = _ProtoWireHelpers._decodeUtcInstant(r.readBytesField(wire, field));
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

}
