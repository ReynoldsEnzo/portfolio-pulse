import 'package:material_ui/material_ui.dart';
import '../formatting/formatters.dart';
import 'generated/app_localizations.dart';

/// Convenient non-nullable access to [AppLocalizations] from any widget tree.
extension L10nContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this) ?? currentAppL10n;
}

/// Locale-aware [AppLocalizations] lookup for controllers/services without a [BuildContext].
AppLocalizations get currentAppL10n {
  final lang = AppFormatters.defaultLocale.split(RegExp('[_-]')).first.toLowerCase();
  final locale = switch (lang) {
    'fr' => const Locale('fr'),
    'de' => const Locale('de'),
    _ => const Locale('en'),
  };
  return lookupAppLocalizations(locale);
}

/// Maps internal transaction type keys (`BUY`, `SELL`, `DIVIDENDS`, etc.) to localized labels.
String localizedTxTypeLabel(AppLocalizations l10n, String typeLabelKey) {
  switch (typeLabelKey) {
    case 'BUY':
      return l10n.buyLabel;
    case 'SELL':
      return l10n.sellLabel;
    case 'DELIVERY_INBOUND':
      return l10n.txTypeDeliveryInShort;
    case 'DELIVERY_OUTBOUND':
      return l10n.txTypeDeliveryOutShort;
    case 'DIVIDENDS':
      return l10n.txTypeDividend;
    case 'INTEREST':
      return l10n.perfInterest;
    case 'INTEREST_CHARGE':
      return l10n.txModeInterestCharge;
    case 'DEPOSIT':
      return l10n.depositLabel;
    case 'REMOVAL':
      return l10n.withdrawalLabel;
    case 'FEES':
      return l10n.commonFees;
    case 'FEES_REFUND':
      return l10n.txModeFeesRefund;
    case 'TAXES':
      return l10n.txTypeTaxes;
    case 'TAX_REFUND':
      return l10n.txModeTaxRefund;
    case 'TRANSFER_IN':
      return l10n.txTypeTransferIn;
    case 'TRANSFER_OUT':
      return l10n.txTypeTransferOut;
    default:
      return typeLabelKey;
  }
}
