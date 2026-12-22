import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/generated/app_localizations.dart';
import '../../core/security/native_bridge.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/broker_pdf_importer.dart';
import '../../state/portfolio_providers.dart';
import 'transaction_editor_screen.dart';

class PdfImportScreen extends ConsumerStatefulWidget {
  const PdfImportScreen({super.key});

  @override
  ConsumerState<PdfImportScreen> createState() => _PdfImportScreenState();
}

class _PdfImportScreenState extends ConsumerState<PdfImportScreen> {
  List<ParsedBrokerTransaction> _parsedList = const [];
  int _selectedIdx = 0;
  String? _error;
  bool _isReading = false;

  ParsedBrokerTransaction? get _parsed =>
      _parsedList.isNotEmpty && _selectedIdx < _parsedList.length ? _parsedList[_selectedIdx] : null;

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(portfolioProvider).client;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);

    Security? matchedSecurity;
    if (_parsed?.isin != null && client != null) {
      matchedSecurity = client.securities
          .where((s) => s.isin?.toUpperCase() == _parsed!.isin!.toUpperCase())
          .firstOrNull;
    }

    return Scaffold(
      appBar: AppBar(title: Text(l10n?.pdfImportAppBar ?? 'Import relevé PDF')),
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
                          Text('Avis d\'opéré / Dividende PDF', style: theme.textTheme.titleMedium),
                          Text(
                            'BoursoBank, Fortuneo, Bourse Direct, Saxo, Trade Republic, IBKR, Degiro...',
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
                    label: const Text('Sélectionner un relevé PDF'),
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
                          label: Text('Ordre #${i + 1} (${_parsedList[i].isin ?? '?'})'),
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
                      Text('Données extraites', style: theme.textTheme.titleLarge),
                      Chip(label: Text(_parsed!.brokerName)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _InfoRow('Type détecté', _parsed!.mode.name.toUpperCase()),
                  _InfoRow(
                    'Date',
                    _parsed!.dateDetected
                        ? AppFormatters.dateShort(_parsed!.date)
                        : '${AppFormatters.dateShort(_parsed!.date)} (non détectée — à vérifier)',
                  ),
                  _InfoRow('ISIN', _parsed!.isin ?? 'Non détecté'),
                  _InfoRow(
                    'Titre associé',
                    matchedSecurity?.name ??
                        (_parsed!.securityNameHint != null
                            ? '${_parsed!.securityNameHint} (nouveau)'
                            : 'À choisir'),
                  ),
                  _InfoRow('Quantité', AppFormatters.shares(_parsed!.shares)),
                  _InfoRow(
                    'Cours unitaire',
                    AppFormatters.currency(_parsed!.unitPrice, currencyCode: _parsed!.currencyCode),
                  ),
                  _InfoRow(
                    'Frais / Taxes',
                    '${AppFormatters.currency(_parsed!.fees, currencyCode: _parsed!.currencyCode)} / ${AppFormatters.currency(_parsed!.taxes, currencyCode: _parsed!.currencyCode)}',
                  ),
                  _InfoRow(
                    'Montant net',
                    AppFormatters.currency(_parsed!.totalAmount, currencyCode: _parsed!.currencyCode),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => _proceedToEditor(matchedSecurity),
                      icon: const Icon(Icons.check_circle_outline_rounded),
                      label: const Text('Vérifier et enregistrer l\'opération'),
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
        setState(() => _isReading = false);
        return;
      }
      final picked = result.files.first;
      final bytes = picked.bytes ??
          (picked.path != null ? await File(picked.path!).readAsBytes() : null);
      if (bytes == null) throw Exception('Impossible de lire le fichier PDF.');

      final parsedList = await BrokerPdfImporter.parsePdfBytes(
        bytes,
        nativeTextExtractor: NativeBridge.extractPdfText,
      );
      setState(() {
        _parsedList = parsedList;
        _selectedIdx = 0;
        _isReading = false;
      });
    } catch (e) {
      setState(() {
        _isReading = false;
        _error = 'Erreur lors de la lecture du PDF : $e';
      });
    }
  }

  Future<void> _proceedToEditor(Security? matched) async {
    final p = _parsed;
    if (p == null) return;
    Security? targetSec = matched;

    if (targetSec == null && p.isin != null) {
      targetSec = Security(
        name: p.securityNameHint ?? 'Titre ${p.isin}',
        isin: p.isin,
        currencyCode: p.currencyCode,
        feed: 'YAHOO',
      );
      if (p.unitPrice > 0) {
        targetSec.upsertPrice(p.date, p.unitPrice);
      }
      await ref.read(portfolioProvider.notifier).saveSecurity(targetSec);
    }

    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TransactionEditorScreen(
          preselectedSecurityUuid: targetSec?.uuid,
          prefilledFromPdf: p,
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
