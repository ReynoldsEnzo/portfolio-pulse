part of '../portfolio_xml_codec.dart';

typedef _DomainRefMaterializer = bool Function(
  XmlBuilder builder,
  String refToken,
  String tagName,
  List<String> curPath,
  Map<String, String> extraAttrs,
  void Function() onWillEmit,
);

class _XmlCodecHelpers {
  static const String _internalRefAttr = '_pp_xstream_ref';
  static const String _internalAnchorAttr = '_pp_xstream_anchor';
  static const int _maxXmlRecursionDepth = 128;
  static const int _maxPreservedNodes = 250000;
  static const int _maxClassificationNodes = 100000;
  static final RegExp _numericIdRegex = RegExp(r'^\d+$');
  static final RegExp _isoDateOnlyRegex = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
  static final RegExp _xmlDateTimeRegex = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d+))?)?(?:(?:[ ]+(UTC|GMT))|(?:[ ]*(Z))|(?:[ ]*([+-])(\d{2})(?::?(\d{2}))?))?)?$',
    caseSensitive: false,
  );

  /// Preserves exact text/CDATA content (e.g. whitespace-only `<string> </string>`
  /// or multiple spaces in labels/notes) on leaf elements while still pretty-printing
  /// structural container elements.
  static bool _preserveLeafWhitespace(XmlNode node) =>
      node is XmlElement &&
      node.childElements.isEmpty &&
      node.children.any((c) => (c is XmlText && c.value.isNotEmpty) || c is XmlCDATA);

  /// Registers any elements marked with [_internalAnchorAttr] in [rawXml] so
  /// forward references between preserved fragments can be materialized safely
  /// on first use and turned into valid backward XPath references thereafter.
  static void _indexPreservedAnchors(
    String rawXml,
    Map<String, XmlElement> anchorElements,
  ) {
    try {
      final fragment = XmlDocumentFragment.parse(rawXml);
      for (final node in fragment.descendants.whereType<XmlElement>()) {
        final anchor = node.getAttribute(_internalAnchorAttr);
        if (anchor != null && anchor.isNotEmpty) {
          anchorElements.putIfAbsent(anchor, () => node);
        }
      }
    } catch (_) {
      // Ignore malformed preserved fragment
    }
  }

  static void _appendRawXml(
    XmlBuilder builder,
    String rawXml, {
    required List<String> parentPath,
    required Map<String, int> parentSiblingCounts,
    required Map<String, List<String>> refTargetPaths,
    required Map<String, List<String>> emittedAnchorPaths,
    required Map<String, XmlElement> anchorElements,
    _DomainRefMaterializer? materializeDomainRef,
    Set<String>? activeInlinedAnchors,
  }) {
    final XmlDocumentFragment fragment;
    try {
      fragment = XmlDocumentFragment.parse(rawXml);
    } on XmlException {
      // Ignore malformed preserved fragment
      return;
    }
    for (final node in fragment.children) {
      _copyXmlNode(
        builder,
        node,
        parentPath: parentPath,
        parentSiblingCounts: parentSiblingCounts,
        refTargetPaths: refTargetPaths,
        emittedAnchorPaths: emittedAnchorPaths,
        anchorElements: anchorElements,
        materializeDomainRef: materializeDomainRef,
        activeInlinedAnchors: activeInlinedAnchors,
      );
    }
  }

  static void _copyXmlNode(
    XmlBuilder builder,
    XmlNode node, {
    required List<String> parentPath,
    required Map<String, int> parentSiblingCounts,
    required Map<String, List<String>> refTargetPaths,
    required Map<String, List<String>> emittedAnchorPaths,
    required Map<String, XmlElement> anchorElements,
    _DomainRefMaterializer? materializeDomainRef,
    Set<String>? activeInlinedAnchors,
    bool preserveWhitespaceOnlyText = false,
    int depth = 0,
  }) {
    if (depth > _maxXmlRecursionDepth) {
      throw const FormatException(
        'Preserved XML exceeds maximum recursion depth.',
      );
    }
    if (node is XmlElement) {
      final tag = node.name.qualified;
      final refToken = node.getAttribute(_internalRefAttr);
      final anchorId = node.getAttribute(_internalAnchorAttr);

      if (refToken != null && refToken.isNotEmpty) {
        if (refToken.startsWith('anchor:')) {
          final targetAnchor = refToken.substring('anchor:'.length);
          final existingPath = emittedAnchorPaths[targetAnchor];
          if (existingPath != null) {
            final idx = parentSiblingCounts[tag] ?? 0;
            parentSiblingCounts[tag] = idx + 1;
            final curPath = [...parentPath, _xpathSeg(tag, idx)];
            if (anchorId != null && anchorId.isNotEmpty) {
              emittedAnchorPaths.putIfAbsent(anchorId, () => curPath);
            }
            final attrs = _cleanPreservedAttrs(node, stripReference: true);
            attrs['reference'] = _relPath(curPath, existingPath);
            builder.element(tag, attributes: attrs);
            return;
          }
          // Forward anchor reference: materialize the target element inline here
          // and register its emitted path so the later occurrence becomes a valid
          // backward XPath reference (matching XStream's own serialization rules).
          final targetEl = anchorElements[targetAnchor];
          final inlining = activeInlinedAnchors ?? <String>{};
          if (targetEl != null && !inlining.contains(targetAnchor)) {
            final idx = parentSiblingCounts[tag] ?? 0;
            parentSiblingCounts[tag] = idx + 1;
            final curPath = [...parentPath, _xpathSeg(tag, idx)];
            emittedAnchorPaths[targetAnchor] = curPath;
            if (anchorId != null && anchorId.isNotEmpty) {
              emittedAnchorPaths.putIfAbsent(anchorId, () => curPath);
            }
            final mergedAttrs = <String, String>{
              ..._cleanPreservedAttrs(targetEl, stripReference: true),
              ..._cleanPreservedAttrs(node, stripReference: true),
            };
            final nextInlining = {...inlining, targetAnchor};
            final childSiblingCounts = <String, int>{};
            final isLeafTarget = targetEl.childElements.isEmpty;
            builder.element(tag, attributes: mergedAttrs, nest: () {
              for (final child in targetEl.children) {
                _copyXmlNode(
                  builder,
                  child,
                  parentPath: curPath,
                  parentSiblingCounts: childSiblingCounts,
                  refTargetPaths: refTargetPaths,
                  emittedAnchorPaths: emittedAnchorPaths,
                  anchorElements: anchorElements,
                  materializeDomainRef: materializeDomainRef,
                  activeInlinedAnchors: nextInlining,
                  preserveWhitespaceOnlyText: isLeafTarget,
                  depth: depth + 1,
                );
              }
            });
          }
          // Target anchor missing (e.g., deleted entity): omit rather than emit dangling ref.
          return;
        }

        // Domain object reference (client, security, account, portfolio, taxonomy, etc.)
        final targetPath = refTargetPaths[refToken];
        if (targetPath == null) {
          // On non-standard section order (e.g. <dashboards> before <securities>),
          // materialize the domain target inline on first use so the later canonical
          // section becomes a valid backward XStream reference instead of dropping data.
          if (materializeDomainRef != null) {
            final idx = parentSiblingCounts[tag] ?? 0;
            final curPath = [...parentPath, _xpathSeg(tag, idx)];
            final attrs = _cleanPreservedAttrs(node, stripReference: true);
            materializeDomainRef(
              builder,
              refToken,
              tag,
              curPath,
              attrs,
              () {
                parentSiblingCounts[tag] = idx + 1;
                if (anchorId != null && anchorId.isNotEmpty) {
                  emittedAnchorPaths.putIfAbsent(anchorId, () => curPath);
                }
              },
            );
          }
          // Referenced entity was deleted: omit cleanly so XStream never throws ReferenceException.
          return;
        }
        final idx = parentSiblingCounts[tag] ?? 0;
        parentSiblingCounts[tag] = idx + 1;
        final curPath = [...parentPath, _xpathSeg(tag, idx)];
        if (anchorId != null && anchorId.isNotEmpty) {
          emittedAnchorPaths.putIfAbsent(anchorId, () => curPath);
        }
        final attrs = _cleanPreservedAttrs(node, stripReference: true);
        attrs['reference'] = _relPath(curPath, targetPath);
        builder.element(tag, attributes: attrs);
        return;
      }

      // If this anchor was already materialized earlier by a forward reference,
      // emit a clean backward XPath reference pointing to the materialized copy.
      if (anchorId != null &&
          anchorId.isNotEmpty &&
          emittedAnchorPaths.containsKey(anchorId)) {
        final idx = parentSiblingCounts[tag] ?? 0;
        parentSiblingCounts[tag] = idx + 1;
        final curPath = [...parentPath, _xpathSeg(tag, idx)];
        final attrs = _cleanPreservedAttrs(node, stripReference: true);
        attrs['reference'] = _relPath(curPath, emittedAnchorPaths[anchorId]!);
        builder.element(tag, attributes: attrs);
        return;
      }

      final idx = parentSiblingCounts[tag] ?? 0;
      parentSiblingCounts[tag] = idx + 1;
      final curPath = [...parentPath, _xpathSeg(tag, idx)];
      if (anchorId != null && anchorId.isNotEmpty) {
        emittedAnchorPaths[anchorId] = curPath;
      }
      final attrs = _cleanPreservedAttrs(node);
      final childSiblingCounts = <String, int>{};
      final isLeaf = node.childElements.isEmpty;
      builder.element(tag, attributes: attrs, nest: () {
        for (final child in node.children) {
          _copyXmlNode(
            builder,
            child,
            parentPath: curPath,
            parentSiblingCounts: childSiblingCounts,
            refTargetPaths: refTargetPaths,
            emittedAnchorPaths: emittedAnchorPaths,
            anchorElements: anchorElements,
            materializeDomainRef: materializeDomainRef,
            activeInlinedAnchors: activeInlinedAnchors,
            preserveWhitespaceOnlyText: isLeaf,
            depth: depth + 1,
          );
        }
      });
    } else if (node is XmlCDATA) {
      builder.cdata(node.value);
    } else if (node is XmlText) {
      if (node.value.isNotEmpty && (preserveWhitespaceOnlyText || node.value.trim().isNotEmpty)) {
        builder.text(node.value);
      }
    }
  }

  static Map<String, String> _cleanPreservedAttrs(
    XmlElement el, {
    bool stripReference = false,
  }) {
    final attrs = <String, String>{};
    for (final a in el.attributes) {
      final name = a.name.qualified;
      if (name == _internalRefAttr || name == _internalAnchorAttr) continue;
      if (stripReference && name == 'reference') continue;
      attrs[name] = a.value;
    }
    return attrs;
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

  static DateTime? _validatedDate(int y, int m, int d) {
    if (y < 1 || y > 9999 || m < 1 || m > 12 || d < 1 || d > 31) return null;
    try {
      final checkUtc = DateTime.utc(y, m, d);
      if (checkUtc.year != y || checkUtc.month != m || checkUtc.day != d) {
        return null;
      }
      return DateTime(y, m, d);
    } on ArgumentError {
      return null;
    }
  }

  static DateTime? _parseDate(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final match = _isoDateOnlyRegex.firstMatch(trimmed);
    if (match == null) return null;
    final y = int.tryParse(match.group(1)!);
    final m = int.tryParse(match.group(2)!);
    final d = int.tryParse(match.group(3)!);
    if (y == null || m == null || d == null) return null;
    return _validatedDate(y, m, d);
  }

  static DateTime? _parseDateTime(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final match = _xmlDateTimeRegex.firstMatch(trimmed);
    if (match == null) return null;

    final y = int.tryParse(match.group(1)!);
    final mo = int.tryParse(match.group(2)!);
    final d = int.tryParse(match.group(3)!);
    final h = match.group(4) != null ? int.tryParse(match.group(4)!) : 0;
    final mi = match.group(5) != null ? int.tryParse(match.group(5)!) : 0;
    final s = match.group(6) != null ? int.tryParse(match.group(6)!) : 0;
    if (y == null || mo == null || d == null || h == null || mi == null || s == null) {
      return null;
    }
    if (y < 1 ||
        y > 9999 ||
        mo < 1 ||
        mo > 12 ||
        d < 1 ||
        d > 31 ||
        h < 0 ||
        h > 23 ||
        mi < 0 ||
        mi > 59 ||
        s < 0 ||
        s > 59) {
      return null;
    }

    int ms = 0;
    int us = 0;
    final fracRaw = match.group(7);
    if (fracRaw != null && fracRaw.isNotEmpty) {
      final padded = fracRaw.padRight(6, '0').substring(0, 6);
      ms = int.parse(padded.substring(0, 3));
      us = int.parse(padded.substring(3, 6));
    }

    try {
      final checkUtc = DateTime.utc(y, mo, d);
      if (checkUtc.year != y || checkUtc.month != mo || checkUtc.day != d) {
        return null;
      }

      final tzWord = match.group(8)?.toUpperCase();
      final tzZulu = match.group(9);
      final tzSign = match.group(10);
      if (tzWord == 'UTC' || tzWord == 'GMT' || tzZulu != null) {
        return DateTime.utc(y, mo, d, h, mi, s, ms, us);
      }
      if (tzSign != null) {
        final tzH = int.tryParse(match.group(11) ?? '');
        final tzM = match.group(12) != null ? int.tryParse(match.group(12)!) : 0;
        if (tzH == null || tzM == null || tzH < 0 || tzH > 23 || tzM < 0 || tzM > 59) {
          return null;
        }
        final baseUtc = DateTime.utc(y, mo, d, h, mi, s, ms, us);
        final offset = Duration(hours: tzH, minutes: tzM);
        return tzSign == '+' ? baseUtc.subtract(offset) : baseUtc.add(offset);
      }
      return DateTime(y, mo, d, h, mi, s, ms, us);
    } on ArgumentError {
      return null;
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
    if (dt.second != 0) {
      final sec = dt.second.toString().padLeft(2, '0');
      return '${_formatIsoDate(dt)}T$h:$min:$sec';
    }
    return '${_formatIsoDate(dt)}T$h:$min';
  }

  static String _formatIsoDateTimeUtc(DateTime dt) {
    return dt.toUtc().toIso8601String();
  }
}
