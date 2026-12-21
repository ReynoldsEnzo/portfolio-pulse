part of '../portfolio_xml_codec.dart';

class _XmlCodecHelpers {
  static void _appendRawXml(XmlBuilder builder, String rawXml) {
    try {
      final fragment = XmlDocumentFragment.parse(rawXml);
      for (final node in fragment.children) {
        _copyXmlNode(builder, node);
      }
    } catch (_) {
      // Ignore malformed preserved fragment
    }
  }

  static void _copyXmlNode(XmlBuilder builder, XmlNode node) {
    if (node is XmlElement) {
      final attrs = <String, String>{};
      for (final a in node.attributes) {
        attrs[a.name.qualified] = a.value;
      }
      builder.element(node.name.qualified, attributes: attrs, nest: () {
        for (final child in node.children) {
          _copyXmlNode(builder, child);
        }
      });
    } else if (node is XmlText) {
      if (node.value.trim().isNotEmpty) {
        builder.text(node.value);
      }
    }
  }

  static String _xpathSeg(String tag, int zeroBasedIndex) {
    return zeroBasedIndex == 0 ? tag : '$tag[${zeroBasedIndex + 1}]';
  }

  static String _relPath(List<String> fromPath, List<String> toPath) {
    int common = 0;
    while (common < fromPath.length &&
        common < toPath.length &&
        fromPath[common] == toPath[common]) {
      common++;
    }
    final upCount = fromPath.length - common;
    final parts = <String>[
      for (int i = 0; i < upCount; i++) '..',
      ...toPath.sublist(common),
    ];
    return parts.join('/');
  }

  static void _elText(XmlBuilder builder, String name, String value) {
    builder.element(name, nest: value);
  }

  static String? _childText(XmlElement parent, String tag) {
    final el = parent.getElement(tag);
    return el?.innerText;
  }

  static DateTime? _parseDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  static DateTime? _parseDateTime(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return DateTime.parse(raw);
    } catch (_) {
      return _parseDate(raw.split('T').first);
    }
  }

  static String _formatIsoDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String _formatTxDate(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '${_formatIsoDate(dt)}T$h:$min';
  }

  static String _formatIsoDateTimeUtc(DateTime dt) {
    return dt.toUtc().toIso8601String();
  }
}
