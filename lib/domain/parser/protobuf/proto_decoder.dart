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
          updatedAt = _ProtoWireHelpers._decodeUtcInstant(r.readBytes());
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
      date: _ProtoWireHelpers._fromEpochDay(epochDay),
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
    return SecurityPrice(date: _ProtoWireHelpers._fromEpochDay(epochDay), valueRaw: close);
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
          updatedAt = _ProtoWireHelpers._decodeUtcInstant(r.readBytes());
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
          updatedAt = _ProtoWireHelpers._decodeUtcInstant(r.readBytes());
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
