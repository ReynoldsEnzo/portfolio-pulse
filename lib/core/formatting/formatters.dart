import 'package:intl/intl.dart';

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

  static String shares(double value, {String? locale}) {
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

  static String currencySymbol(String code) {
    switch (code.toUpperCase()) {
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
        return code;
    }
  }
}
