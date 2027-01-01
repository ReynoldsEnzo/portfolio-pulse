import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/security/native_bridge.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/broker_pdf_importer.dart';
import '../../state/portfolio_providers.dart';
import 'transaction_editor_screen.dart';

class PdfImportScreen extends ConsumerStatefulWidget {
  @visibleForTesting
  final List<ParsedBrokerTransaction>? initialParsedTransactions;

  const PdfImportScreen({super.key, this.initialParsedTransactions});

  @override
  ConsumerState<PdfImportScreen> createState() => _PdfImportScreenState();
}

class _PdfImportScreenState extends ConsumerState<PdfImportScreen> {
  late List<ParsedBrokerTransaction> _parsedList;
  int _selectedIdx = 0;
  String? _error;
  bool _isReading = false;

  @override
  void initState() {
    super.initState();
    _parsedList = widget.initialParsedTransactions ?? const [];
  }

  ParsedBrokerTransaction? get _parsed =>
      _parsedList.isNotEmpty && _selectedIdx < _parsedList.length ? _parsedList[_selectedIdx] : null;

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(portfolioProvider).client;
    final discreet = ref.watch(appSettingsProvider).discreetMode;
    final theme = Theme.of(context);
    final l10n = context.l10n;

    Security? matchedSecurity;
    if (_parsed?.isin != null && client != null) {
      matchedSecurity = client.securities
          .where((s) => s.isin?.toUpperCase() == _parsed!.isin!.toUpperCase())
          .firstOrNull;
    }

    return Scaffold(
      appBar: AppBar(title: Text(l10n.pdfImportAppBar)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 60),
        children: [
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.picture_as_pdf_rounded, color: AppColors.primaryLight),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.pdfCardTitle, style: theme.textTheme.titleMedium),
                          Text(
                            l10n.pdfImportSubtitle,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _isReading ? null : _pickPdf,
                    icon: _isReading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.upload_file_rounded),
                    label: Text(l10n.pdfSelectFileBtn),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: AppColors.loss, fontSize: 13)),
                ],
              ],
            ),
          ),
          if (_parsed != null) ...[
            if (_parsedList.length > 1) ...[
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (int i = 0; i < _parsedList.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(l10n.pdfOrderChip(i + 1, _parsedList[i].isin ?? '?')),
                          selected: i == _selectedIdx,
                          onSelected: (_) => setState(() => _selectedIdx = i),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            FintechCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l10n.pdfExtractedDataTitle, style: theme.textTheme.titleLarge),
                      Chip(label: Text(_parsed!.brokerName)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _InfoRow(
                    l10n.pdfDetectedTypeLabel,
                    switch (_parsed!.mode) {
                      ParsedBrokerMode.buy => l10n.buyLabel,
                      ParsedBrokerMode.sell => l10n.sellLabel,
                      ParsedBrokerMode.dividend => l10n.txTypeDividend,
                    },
                  ),
                  _InfoRow(
                    l10n.commonDate,
                    _parsed!.dateDetected
                        ? AppFormatters.dateShort(_parsed!.date)
                        : l10n.pdfDateNotDetected(AppFormatters.dateShort(_parsed!.date)),
                  ),
                  _InfoRow('ISIN', _parsed!.isin ?? l10n.pdfNotDetected),
                  _InfoRow(
                    l10n.pdfMatchedSecurityLabel,
                    matchedSecurity?.name ??
                        (_parsed!.securityNameHint != null
                            ? l10n.pdfNewSecuritySuffix(_parsed!.securityNameHint!)
                            : l10n.pdfToSelect),
                  ),
                  _InfoRow(
                    l10n.pdfQuantityLabel,
                    AppFormatters.shares(_parsed!.shares, discreet: discreet),
                  ),
                  _InfoRow(
                    l10n.txUnitPriceLabel,
                    AppFormatters.currency(
                      _parsed!.unitPrice,
                      currencyCode: _parsed!.currencyCode,
                      discreet: discreet,
                    ),
                  ),
                  _InfoRow(
                    l10n.feesAndTaxes,
                    '${AppFormatters.currency(_parsed!.fees, currencyCode: _parsed!.currencyCode, discreet: discreet)} / ${AppFormatters.currency(_parsed!.taxes, currencyCode: _parsed!.currencyCode, discreet: discreet)}',
                  ),
                  _InfoRow(
                    l10n.pdfNetAmountLabel,
                    AppFormatters.currency(
                      _parsed!.totalAmount,
                      currencyCode: _parsed!.currencyCode,
                      discreet: discreet,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => _proceedToEditor(matchedSecurity),
                      icon: const Icon(Icons.check_circle_outline_rounded),
                      label: Text(l10n.pdfReviewAndSaveBtn),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pickPdf() async {
    final l10n = context.l10n;
    setState(() {
      _isReading = true;
      _error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) {
        if (mounted) setState(() => _isReading = false);
        return;
      }
      final picked = result.files.first;
      final bytes = picked.bytes ??
          (picked.path != null ? await File(picked.path!).readAsBytes() : null);
      if (bytes == null) throw Exception(l10n.pdfReadFailed);

      final parsedList = await BrokerPdfImporter.parsePdfBytes(
        bytes,
        nativeTextExtractor: NativeBridge.extractPdfText,
      );
      if (!mounted) return;
      setState(() {
        _parsedList = parsedList;
        _selectedIdx = 0;
        _isReading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isReading = false;
        _error = l10n.pdfReadError(e.toString());
      });
    }
  }

  void _proceedToEditor(Security? matched) {
    final p = _parsed;
    if (p == null) return;
    final l10n = context.l10n;
    SecurityDraft? pendingNewSec;

    if (matched == null && p.isin != null) {
      pendingNewSec = SecurityDraft(
        uuid: const Uuid().v4(),
        name: p.securityNameHint ?? l10n.pdfFallbackSecurityName(p.isin!),
        isin: p.isin,
        currencyCode: p.currencyCode,
        feed: 'YAHOO',
        initialPrice: p.unitPrice > 0 ? p.unitPrice : null,
        initialPriceDate: p.unitPrice > 0 ? p.date : null,
      );
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TransactionEditorScreen(
          preselectedSecurityUuid: matched?.uuid ?? pendingNewSec?.uuid,
          prefilledFromPdf: p,
          pendingNewSecurity: pendingNewSec,
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
