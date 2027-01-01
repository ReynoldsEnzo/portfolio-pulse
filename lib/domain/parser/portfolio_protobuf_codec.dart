import 'dart:convert';
import 'dart:typed_data';
import '../models/portfolio_models.dart';

/// Wire-compatible Portfolio Performance Protobuf (`PPPBV1` / `client.proto`)
/// binary encoder & decoder — pure Dart with zero external codegen.
part 'protobuf/proto_encoder.dart';
part 'protobuf/proto_decoder.dart';
part 'protobuf/proto_tx_decoder.dart';
part 'protobuf/proto_wire.dart';

class PortfolioProtobufCodec {
  static final Uint8List magicHeader = Uint8List.fromList(utf8.encode('PPPBV1'));

  static bool isProtobufPayload(Uint8List bytes) {
    if (bytes.length < magicHeader.length) return false;
    for (int i = 0; i < magicHeader.length; i++) {
      if (bytes[i] != magicHeader[i]) return false;
    }
    return true;
  }

  /// Encodes a signed [BigInt] to minimal big-endian two's-complement bytes
  /// matching Java's `BigInteger.toByteArray()` used in `PDecimalValue.value`.
  static Uint8List encodeSignedBigInt(BigInt n) =>
      _ProtoWireHelpers._bigIntToBigEndianSigned(n);

  /// Decodes minimal big-endian two's-complement bytes back into a signed [BigInt].
  static BigInt decodeSignedBigInt(Uint8List bytes) =>
      _ProtoWireHelpers._bigEndianSignedToBigInt(bytes);

  /// Encodes a decimal number (positive, zero, or negative) to `PDecimalValue` bytes.
  static Uint8List encodeDecimalValue(double value) =>
      _ProtoWireHelpers._encodeDecimalValue(value);

  /// Decodes a `PDecimalValue` wire message back into a [double].
  static double? decodeDecimalValue(Uint8List bytes) =>
      _ProtoWireHelpers._decodeDecimalValue(bytes);

  /// Encodes a [PortfolioClient] into `PPPBV1` + serialized `PClient` protobuf bytes.
  static Uint8List encode(PortfolioClient client, {bool includeCachedQuotes = true}) {
    final w = _ProtoWriter();
    w.writeVarintField(1, client.version);

    // 2: securities
    for (final s in client.securities) {
      w.writeBytesField(
        2,
        _ProtoEncoder._encodeSecurity(s, includeCachedQuotes: includeCachedQuotes),
      );
    }
    // 3: accounts
    for (final a in client.accounts) {
      w.writeBytesField(3, _ProtoEncoder._encodeAccount(a));
    }
    // 4: portfolios
    for (final p in client.portfolios) {
      w.writeBytesField(4, _ProtoEncoder._encodePortfolio(p));
    }
    // 5: unified transactions (deduplicating buySell / portfolioTransfer / accountTransfer as in client.proto!)
    final emittedAccountTx = <String>{};
    // Only skip a transferIn when its paired transferOut is actually present in `client`
    // and will emit it — never silently drop orphaned or subset-exported transferIns.
    final emittedPortfolioTransferInUuids = <String>{};
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        if (tx.type == PortfolioTransactionType.transferOut &&
            tx.crossEntry?.type == CrossEntryType.portfolioTransfer &&
            tx.crossEntry?.portfolioToUuid != null &&
            tx.crossEntry?.portfolioToTxUuid != null) {
          final targetPort = client.findPortfolioByUuid(tx.crossEntry!.portfolioToUuid);
          if (targetPort != null &&
              targetPort.transactions.any(
                (t) =>
                    t.uuid == tx.crossEntry!.portfolioToTxUuid &&
                    t.type == PortfolioTransactionType.transferIn,
              )) {
            emittedPortfolioTransferInUuids.add(tx.crossEntry!.portfolioToTxUuid!);
          }
        }
      }
    }
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        if (tx.type == PortfolioTransactionType.transferIn &&
            emittedPortfolioTransferInUuids.contains(tx.uuid)) {
          continue; // emitted together with paired transferOut
        }
        AccountTransaction? paired;
        PortfolioTransaction? pairedTransferIn;
        if (tx.crossEntry?.type == CrossEntryType.buySell &&
            tx.crossEntry?.accountTransactionUuid != null) {
          final acc = client.findAccountByUuid(tx.crossEntry!.accountUuid);
          paired = acc?.transactions
              .where((t) => t.uuid == tx.crossEntry!.accountTransactionUuid)
              .firstOrNull;
          if (paired != null) {
            emittedAccountTx.add(paired.uuid);
          }
        } else if (tx.type == PortfolioTransactionType.transferOut &&
            tx.crossEntry?.type == CrossEntryType.portfolioTransfer &&
            tx.crossEntry?.portfolioToUuid != null &&
            tx.crossEntry?.portfolioToTxUuid != null &&
            emittedPortfolioTransferInUuids.contains(tx.crossEntry!.portfolioToTxUuid!)) {
          final targetPort = client.findPortfolioByUuid(tx.crossEntry!.portfolioToUuid);
          pairedTransferIn = targetPort?.transactions
              .where((t) => t.uuid == tx.crossEntry!.portfolioToTxUuid)
              .firstOrNull;
        }
        w.writeBytesField(
          5,
          _ProtoEncoder._encodePortfolioTransaction(
            port,
            tx,
            paired,
            pairedTransferIn: pairedTransferIn,
          ),
        );
      }
    }

    final emittedAccountTransferInUuids = <String>{};
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (emittedAccountTx.contains(tx.uuid)) continue;
        if (tx.type == AccountTransactionType.transferOut &&
            tx.crossEntry?.type == CrossEntryType.accountTransfer &&
            tx.crossEntry?.accountToUuid != null &&
            tx.crossEntry?.accountToTxUuid != null) {
          final toAcc = client.findAccountByUuid(tx.crossEntry!.accountToUuid);
          if (toAcc != null &&
              toAcc.transactions.any(
                (t) =>
                    t.uuid == tx.crossEntry!.accountToTxUuid &&
                    t.type == AccountTransactionType.transferIn,
              )) {
            emittedAccountTransferInUuids.add(tx.crossEntry!.accountToTxUuid!);
          }
        }
      }
    }
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (emittedAccountTx.contains(tx.uuid)) continue;
        if (tx.type == AccountTransactionType.transferIn &&
            emittedAccountTransferInUuids.contains(tx.uuid)) {
          continue; // emitted with paired transferOut
        }
        AccountTransaction? pairedTransferIn;
        if (tx.type == AccountTransactionType.transferOut &&
            tx.crossEntry?.type == CrossEntryType.accountTransfer &&
            tx.crossEntry?.accountToUuid != null &&
            tx.crossEntry?.accountToTxUuid != null &&
            emittedAccountTransferInUuids.contains(tx.crossEntry!.accountToTxUuid!)) {
          final toAcc = client.findAccountByUuid(tx.crossEntry!.accountToUuid);
          pairedTransferIn = toAcc?.transactions
              .where((t) => t.uuid == tx.crossEntry!.accountToTxUuid)
              .firstOrNull;
        }
        w.writeBytesField(
          5,
          _ProtoEncoder._encodeAccountTransaction(acc, tx, pairedTransferIn: pairedTransferIn),
        );
      }
    }
    // 6: plans
    for (final plan in client.plans) {
      w.writeBytesField(6, _ProtoEncoder._encodePlan(plan));
    }
    // 7: watchlists
    for (final wl in client.watchlists) {
      w.writeBytesField(7, _ProtoEncoder._encodeWatchlist(wl));
    }
    // 8: taxonomies
    for (final tax in client.taxonomies) {
      w.writeBytesField(8, _ProtoEncoder._encodeTaxonomy(tax));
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
    if (bytes.length > 100 * 1024 * 1024) {
      throw const FormatException('Protobuf file exceeds 100 MB security limit.');
    }
    if (!isProtobufPayload(bytes)) {
      throw const FormatException('Missing PPPBV1 header in binary portfolio file.');
    }
    final r = _ProtoReader(Uint8List.sublistView(bytes, magicHeader.length));
    final client = PortfolioClient();
    final rawTxs = <Uint8List>[];

    while (!r.isEof) {
      final fieldStart = r.position;
      final (field, wire) = r.readTag();
      switch (field) {
        case 1:
          client.version = r.readVarintField(wire, field);
        case 2:
          client.securities.add(_ProtoDecoder._decodeSecurity(r.readBytesField(wire, field)));
        case 3:
          client.accounts.add(_ProtoDecoder._decodeAccount(r.readBytesField(wire, field)));
        case 4:
          client.portfolios.add(_ProtoDecoder._decodePortfolio(r.readBytesField(wire, field)));
        case 5:
          rawTxs.add(r.readBytesField(wire, field));
        case 6:
          client.plans.add(_ProtoTxDecoder._decodePlan(r.readBytesField(wire, field)));
        case 7:
          client.watchlists.add(_ProtoTxDecoder._decodeWatchlist(r.readBytesField(wire, field)));
        case 8:
          client.taxonomies.add(_ProtoTxDecoder._decodeTaxonomy(r.readBytesField(wire, field)));
        case 10:
          final kv = _ProtoTxDecoder._decodeMapEntry(r.readBytesField(wire, field));
          if (kv != null) client.properties[kv.$1] = kv.$2;
        case 12:
          client.baseCurrency = r.readStringField(wire, field);
        default:
          client.preservedProtobufFields.add(r.captureUnknownField(fieldStart, wire));
      }
    }

    // Attach decoded PTransactions to their Accounts / Portfolios
    for (final txBytes in rawTxs) {
      _ProtoTxDecoder._decodeAndAttachTransaction(client, txBytes);
    }

    // Fix vehicleType (account vs security) on taxonomy assignments using parsed account UUIDs
    // (iterative stack traversal avoids Dart call-stack recursion on deep trees).
    final accountUuids = client.accounts.map((a) => a.uuid).toSet();
    final visitedCls = Set<Classification>.identity();
    final stack = <Classification>[
      for (final tax in client.taxonomies) tax.root,
    ];
    while (stack.isNotEmpty) {
      final cls = stack.removeLast();
      if (!visitedCls.add(cls)) continue;
      for (int i = 0; i < cls.assignments.length; i++) {
        final a = cls.assignments[i];
        if (accountUuids.contains(a.vehicleUuid) &&
            a.vehicleType != InvestmentVehicleType.account) {
          cls.assignments[i] = ClassificationAssignment(
            vehicleType: InvestmentVehicleType.account,
            vehicleUuid: a.vehicleUuid,
            weight: a.weight,
            rank: a.rank,
            preservedChildrenXml: a.preservedChildrenXml,
            preservedProtobufFields: a.preservedProtobufFields,
          );
        }
      }
      for (final c in cls.children) {
        stack.add(c);
      }
    }

    return client;
  }

}
