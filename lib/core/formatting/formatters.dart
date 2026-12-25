import 'package:intl/intl.dart';
import '../../domain/models/portfolio_client.dart';

class AppFormatters {
  /// Global active locale synchronized with `appSettingsProvider` (`'en_US'`, `'de_DE'`, or `'fr_FR'`).
  static String defaultLocale = 'en_US';

  static String currency(
    double value, {
    String currencyCode = 'EUR',
    bool discreet = false,
    bool signed = false,
    int decimals = 2,
    String? locale,
  }) {
    if (discreet) return '•••••';
    final loc = locale ?? defaultLocale;
    final symbol = currencySymbol(currencyCode);
    final fmt = NumberFormat.currency(
      locale: loc,
      symbol: symbol,
      decimalDigits: decimals,
    );
    final formatted = fmt.format(value.abs());
    if (value < 0) return '-$formatted';
    if (signed && value > 0) return '+$formatted';
    return formatted;
  }

  static String compactCurrency(
    double value, {
    String currencyCode = 'EUR',
    bool discreet = false,
    String? locale,
  }) {
    if (discreet) return '••••';
    final symbol = currencySymbol(currencyCode);
    final fmt = NumberFormat.compactCurrency(
      locale: locale ?? defaultLocale,
      symbol: symbol,
      decimalDigits: 1,
    );
    return fmt.format(value);
  }

  static String percent(
    double ratio, {
    bool signed = true,
    int decimals = 2,
    String? locale,
  }) {
    if (ratio.isNaN || ratio.isInfinite) return '—';
    final pct = ratio * 100.0;
    final fmt = NumberFormat.decimalPatternDigits(
      locale: locale ?? defaultLocale,
      decimalDigits: decimals,
    );
    final str = '${fmt.format(pct.abs())} %';
    if (pct < 0) return '-$str';
    if (signed && pct > 0) return '+$str';
    return str;
  }

  static String shares(double value, {bool discreet = false, String? locale}) {
    if (discreet) return '••••';
    final decimals = (value - value.roundToDouble()).abs() < 1e-6 ? 0 : 4;
    final fmt = NumberFormat.decimalPatternDigits(
      locale: locale ?? defaultLocale,
      decimalDigits: decimals,
    );
    return fmt.format(value);
  }

  static String date(DateTime dt, {String? locale}) {
    return DateFormat.yMMMd(locale ?? defaultLocale).format(dt);
  }

  static String dateShort(DateTime dt) {
    return DateFormat(defaultLocale.startsWith('en') ? 'yyyy-MM-dd' : 'dd/MM/yyyy').format(dt);
  }

  static String isoDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static final RegExp _groupingSpaceRe = RegExp(r"[\u00A0\u202F\u2009'’]");
  static final RegExp _allowedNumberCharsRe = RegExp(r'^[0-9., ]+$');
  static final RegExp _dotThousandsIntRe = RegExp(r'^[1-9]\d{0,2}(?:\.\d{3})+$');
  static final RegExp _commaThousandsIntRe = RegExp(r'^[1-9]\d{0,2}(?:,\d{3})+$');
  static final RegExp _spaceThousandsIntRe = RegExp(r'^[1-9]\d{0,2}(?: \d{3})+$');
  static final RegExp _singleCommaThousandsRe = RegExp(r'^[1-9]\d{0,2},\d{3}$');
  static final RegExp _canonicalNumberRe = RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)$');

  /// Parses an international/European user-entered decimal number into a finite [double],
  /// or returns `null` if the input is empty or malformed.
  ///
  /// Supports:
  /// - Dot decimal: `"1234.56"`, `"0.0042"`, `"-10.5"`
  /// - Comma decimal: `"1234,56"`, `"0,0042"`, `"-10,5"`
  /// - German/EU dot thousands + comma decimal: `"1.234,56"`, `"1.500,00"`
  /// - English/US comma thousands + dot decimal: `"1,234.56"`, `"1,500.00"`
  /// - French/ISO space thousands (ASCII, NBSP, narrow NBSP, thin space) & Swiss apostrophe:
  ///   `"1 234,56"`, `"1\u202F234,56"`, `"1'234.56"`, `"1 500"`
  /// - Multi-group integer thousands: `"1.234.567"`, `"1,234,567"`
  ///
  /// Rejects malformed strings like `"1.23,45"`, `"1.2.3"`, `"12 34"`, `"abc"`, `"NaN"`.
  static double? parseNumber(String raw, {String? locale}) {
    var s = raw.trim();
    if (s.isEmpty) return null;

    s = s.replaceAll('\u2212', '-');

    String sign = '';
    if (s.startsWith('-') || s.startsWith('+')) {
      sign = s[0];
      s = s.substring(1).trim();
    }
    if (s.isEmpty) return null;

    s = s.replaceAll(_groupingSpaceRe, ' ');
    if (!_allowedNumberCharsRe.hasMatch(s)) return null;

    if (s.contains(' ')) {
      final hasComma = s.contains(',');
      final hasDot = s.contains('.');
      if (hasComma && hasDot) return null;
      final sep = hasComma ? ',' : (hasDot ? '.' : null);
      if (sep != null) {
        final parts = s.split(sep);
        if (parts.length != 2) return null;
        final intPart = parts[0];
        final fracPart = parts[1];
        if (fracPart.contains(' ') || fracPart.isEmpty) return null;
        if (!_spaceThousandsIntRe.hasMatch(intPart)) return null;
        s = '${intPart.replaceAll(' ', '')}.$fracPart';
      } else {
        if (!_spaceThousandsIntRe.hasMatch(s)) return null;
        s = s.replaceAll(' ', '');
      }
    } else {
      final hasComma = s.contains(',');
      final hasDot = s.contains('.');
      if (hasComma && hasDot) {
        final lastComma = s.lastIndexOf(',');
        final lastDot = s.lastIndexOf('.');
        if (lastComma > lastDot) {
          final commaCount = ','.allMatches(s).length;
          if (commaCount != 1) return null;
          final intPart = s.substring(0, lastComma);
          final fracPart = s.substring(lastComma + 1);
          if (fracPart.isEmpty || !_dotThousandsIntRe.hasMatch(intPart)) return null;
          s = '${intPart.replaceAll('.', '')}.$fracPart';
        } else {
          final dotCount = '.'.allMatches(s).length;
          if (dotCount != 1) return null;
          final intPart = s.substring(0, lastDot);
          final fracPart = s.substring(lastDot + 1);
          if (fracPart.isEmpty || !_commaThousandsIntRe.hasMatch(intPart)) return null;
          s = '${intPart.replaceAll(',', '')}.$fracPart';
        }
      } else if (hasComma) {
        final commaCount = ','.allMatches(s).length;
        if (commaCount > 1) {
          if (!_commaThousandsIntRe.hasMatch(s)) return null;
          s = s.replaceAll(',', '');
        } else {
          final loc = (locale ?? defaultLocale).toLowerCase();
          final isDotDecimalLocale = loc.startsWith('en');
          if (isDotDecimalLocale && _singleCommaThousandsRe.hasMatch(s)) {
            s = s.replaceAll(',', '');
          } else {
            s = s.replaceAll(',', '.');
          }
        }
      } else if (hasDot) {
        final dotCount = '.'.allMatches(s).length;
        if (dotCount > 1) {
          if (!_dotThousandsIntRe.hasMatch(s)) return null;
          s = s.replaceAll('.', '');
        }
      }
    }

    if (!_canonicalNumberRe.hasMatch(s)) return null;
    final parsed = double.tryParse('$sign$s');
    if (parsed == null || !parsed.isFinite) return null;
    return parsed;
  }

  /// Formats a unit price for editable text fields without truncating sub-cent
  /// precision (e.g. `0.0042` -> `"0.0042"`, `150.0` -> `"150.00"`).
  static String editablePrice(double value, {int minDecimals = 2, int maxDecimals = 8}) {
    if (!value.isFinite) return '0.00';
    final fixed = value.toStringAsFixed(maxDecimals);
    final dotIdx = fixed.indexOf('.');
    if (dotIdx < 0) return fixed;
    int end = fixed.length;
    final minEnd = dotIdx + 1 + minDecimals;
    while (end > minEnd && fixed.codeUnitAt(end - 1) == 0x30) {
      end--;
    }
    return fixed.substring(0, end);
  }

  static String currencySymbol(String code) {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return '';
    // Preserve case-sensitive minor-unit currency codes (GBp, GBx, ZAc, USc, EUc, ILa, ...)
    // so 1500 GBp (£15) is never formatted as £1,500.00.
    if (PortfolioClient.minorUnitCurrencies.containsKey(trimmed)) {
      return trimmed;
    }
    switch (trimmed.toUpperCase()) {
      case 'EUR':
        return '€';
      case 'USD':
        return r'$';
      case 'GBP':
        return '£';
      case 'CHF':
        return 'CHF';
      case 'JPY':
        return '¥';
      case 'CAD':
        return r'CA$';
      case 'BTC':
        return '₿';
      default:
        return trimmed;
    }
  }
}
