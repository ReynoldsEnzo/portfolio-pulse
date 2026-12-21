import 'dart:async' show unawaited;
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../core/formatting/formatters.dart';
import '../../core/security/native_bridge.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../domain/models/portfolio_models.dart';
import '../../state/portfolio_providers.dart';

const _uuid = Uuid();

class PriceAlertRule {
  final String id;
  final String securityUuid;
  final double targetPrice;
  final bool triggerAbove; // true: price >= target, false: price <= target
  final bool enabled;

  PriceAlertRule({
    String? id,
    required this.securityUuid,
    required this.targetPrice,
    required this.triggerAbove,
    this.enabled = true,
  }) : id = id ?? _uuid.v4();

  Map<String, dynamic> toJson() => {
        'id': id,
        'securityUuid': securityUuid,
        'targetPrice': targetPrice,
        'triggerAbove': triggerAbove,
        'enabled': enabled,
      };

  factory PriceAlertRule.fromJson(Map<String, dynamic> j) => PriceAlertRule(
        id: j['id'] as String?,
        securityUuid: j['securityUuid'] as String,
        targetPrice: (j['targetPrice'] as num).toDouble(),
        triggerAbove: j['triggerAbove'] as bool? ?? true,
        enabled: j['enabled'] as bool? ?? true,
      );
}

class PriceAlertsNotifier extends StateNotifier<List<PriceAlertRule>> {
  static const _key = 'pp_price_alerts_v1';

  PriceAlertsNotifier() : super(const []) {
    unawaited(_load());
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return;
    final list = (jsonDecode(raw) as List<dynamic>)
        .map((e) => PriceAlertRule.fromJson(e as Map<String, dynamic>))
        .toList();
    state = list;
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(state.map((e) => e.toJson()).toList()));
  }

  Future<void> addRule(PriceAlertRule rule, {PortfolioClient? client}) async {
    state = [...state, rule];
    await _save();
    if (client != null) await syncBackgroundSchedule(client);
  }

  Future<void> removeRule(String id, {PortfolioClient? client}) async {
    state = state.where((r) => r.id != id).toList();
    await _save();
    if (client != null) await syncBackgroundSchedule(client);
  }

  /// Syncs enabled price alerts & upcoming DCA dates into Android WorkManager (every 6h).
  Future<void> syncBackgroundSchedule(PortfolioClient client) async {
    final alertPayload = <Map<String, dynamic>>[];
    for (final r in state) {
      if (!r.enabled) continue;
      final sec = client.findSecurityByUuid(r.securityUuid);
      if (sec == null) continue;
      final isCoinGecko = (sec.feed ?? '').toUpperCase().contains('COINGECKO');
      final ticker = isCoinGecko
          ? (sec.onlineId ?? sec.tickerSymbol ?? '')
          : (sec.tickerSymbol ?? '');
      if (ticker.isEmpty) continue;
      alertPayload.add({
        'id': r.id,
        'name': sec.name,
        'ticker': ticker,
        'feed': isCoinGecko ? 'COINGECKO' : 'YAHOO',
        'currency': sec.currencyCode,
        'targetPrice': r.targetPrice,
        'triggerAbove': r.triggerAbove,
      });
    }
    final dcaPayload = <Map<String, dynamic>>[];
    for (final plan in client.plans) {
      final next = computeNextDcaDate(plan.startDate, plan.intervalMonths);
      final iso =
          '${next.year.toString().padLeft(4, '0')}-${next.month.toString().padLeft(2, '0')}-${next.day.toString().padLeft(2, '0')}';
      dcaPayload.add({
        'name': plan.name,
        'nextDate': iso,
        'amountLabel': AppFormatters.currency(plan.amount, currencyCode: client.baseCurrency),
      });
    }
    await NativeBridge.scheduleBackgroundAlerts(
      alertsJson: jsonEncode(alertPayload),
      dcaJson: jsonEncode(dcaPayload),
    );
  }

  /// Evaluates all enabled rules against latest prices and sends local Android notifications.
  Future<int> evaluateAndNotify(PortfolioClient client) async {
    await syncBackgroundSchedule(client);
    int triggered = 0;
    for (int i = 0; i < state.length; i++) {
      final r = state[i];
      if (!r.enabled) continue;
      final sec = client.findSecurityByUuid(r.securityUuid);
      if (sec == null || sec.latestPrice <= 0) continue;
      final hit = r.triggerAbove
          ? sec.latestPrice >= r.targetPrice
          : sec.latestPrice <= r.targetPrice;
      if (hit) {
        triggered++;
        await NativeBridge.showLocalNotification(
          id: 2000 + i,
          title: 'Alerte cours : ${sec.name}',
          body:
              'Cours actuel ${AppFormatters.currency(sec.latestPrice, currencyCode: sec.currencyCode)} '
              '(${r.triggerAbove ? '≥' : '≤'} ${AppFormatters.currency(r.targetPrice, currencyCode: sec.currencyCode)})',
        );
      }
    }
    return triggered;
  }
}

final priceAlertsProvider =
    StateNotifierProvider<PriceAlertsNotifier, List<PriceAlertRule>>((ref) => PriceAlertsNotifier());

/// Computes the exact next scheduled DCA date >= [now] by stepping from [startDate]
/// in multiples of [intervalMonths], preserving quarterly/semi-annual phase and
/// respecting upcoming due dates within the current month.
DateTime computeNextDcaDate(DateTime startDate, int intervalMonths, {DateTime? now}) {
  final step = intervalMonths <= 0 ? 1 : intervalMonths;
  final today = now ?? DateTime.now();
  final todayDay = DateTime(today.year, today.month, today.day);
  final anchorDay = startDate.day.clamp(1, 28);
  var candidate = DateTime(startDate.year, startDate.month, anchorDay);
  if (!candidate.isBefore(todayDay)) return candidate;

  final monthsDiff = (todayDay.year - startDate.year) * 12 + (todayDay.month - startDate.month);
  final steps = (monthsDiff ~/ step) * step;
  candidate = DateTime(startDate.year, startDate.month + steps, anchorDay);
  while (candidate.isBefore(todayDay)) {
    candidate = DateTime(candidate.year, candidate.month + step, anchorDay);
  }
  return candidate;
}

class AlertsScreen extends ConsumerWidget {
  const AlertsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.watch(portfolioProvider).client;
    final alerts = ref.watch(priceAlertsProvider);
    final theme = Theme.of(context);

    if (client == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Alertes & Rappels locaux'),
        actions: [
          IconButton(
            tooltip: 'Vérifier les alertes maintenant',
            icon: const Icon(Icons.notifications_active_rounded),
            onPressed: () async {
              final count = await ref.read(priceAlertsProvider.notifier).evaluateAndNotify(client);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      count > 0
                          ? '$count alerte(s) déclenchée(s) !'
                          : 'Aucune alerte déclenchée pour le moment.',
                    ),
                  ),
                );
              }
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addAlertDialog(context, ref, client),
        icon: const Icon(Icons.add_alert_rounded),
        label: const Text('Nouvelle alerte'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
        children: [
          Text('Alertes de cours (${alerts.length})', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          if (alerts.isEmpty)
            const FintechCard(
              child: Text(
                'Créez une alerte de prix cible (à la hausse ou à la baisse) sur n\'importe quel titre. '
                'Vérification 100 % locale sans serveur tiers.',
              ),
            )
          else
            ...alerts.map((r) {
              final sec = client.findSecurityByUuid(r.securityUuid);
              final current = sec?.latestPrice ?? 0.0;
              final hit = sec != null &&
                  current > 0 &&
                  (r.triggerAbove ? current >= r.targetPrice : current <= r.targetPrice);

              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: FintechCard(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      Icon(
                        hit ? Icons.notifications_active_rounded : Icons.notifications_outlined,
                        color: hit ? AppColors.gain : AppColors.primaryLight,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(sec?.name ?? 'Titre supprimé', style: theme.textTheme.titleMedium),
                            Text(
                              'Cible : ${r.triggerAbove ? '≥' : '≤'} ${AppFormatters.currency(r.targetPrice, currencyCode: sec?.currencyCode ?? 'EUR')} '
                              '• Actuel : ${AppFormatters.currency(current, currencyCode: sec?.currencyCode ?? 'EUR')}',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (hit)
                        const Chip(
                          label: Text('Atteint', style: TextStyle(fontSize: 11, color: AppColors.gain)),
                        ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline_rounded, size: 20),
                        onPressed: () =>
                            ref.read(priceAlertsProvider.notifier).removeRule(r.id, client: client),
                      ),
                    ],
                  ),
                ),
              );
            }),

          const SizedBox(height: 20),
          Text('Rappels Plans DCA (${client.plans.length})', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          if (client.plans.isEmpty)
            const FintechCard(child: Text('Aucun plan d\'épargne programmé.'))
          else
            ...client.plans.map((plan) {
              final sec = client.findSecurityByUuid(plan.securityUuid);
              final nextDate = computeNextDcaDate(plan.startDate, plan.intervalMonths);
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: FintechCard(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(
                      backgroundColor: AppColors.gainSoft,
                      child: Icon(Icons.event_repeat_rounded, color: AppColors.gain),
                    ),
                    title: Text(plan.name, style: theme.textTheme.titleMedium),
                    subtitle: Text(
                      '${sec?.name ?? ''} • Prochaine échéance : ${AppFormatters.dateShort(nextDate)}',
                    ),
                    trailing: FilledButton(
                      onPressed: () async {
                        await ref.read(portfolioProvider.notifier).executeInvestmentPlanNow(plan);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Plan "${plan.name}" exécuté.')),
                          );
                        }
                      },
                      child: const Text('Exécuter'),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Future<void> _addAlertDialog(
    BuildContext context,
    WidgetRef ref,
    PortfolioClient client,
  ) async {
    if (client.securities.isEmpty) return;
    String secUuid = client.securities.first.uuid;
    bool triggerAbove = true;
    final priceCtrl = TextEditingController(
      text: client.securities.first.latestPrice.toStringAsFixed(2),
    );

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: const Text('Nouvelle alerte de cours'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: secUuid,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Titre'),
                  items: client.securities
                      .map((s) => DropdownMenuItem(
                            value: s.uuid,
                            child: Text(s.name, overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setLocal(() {
                      secUuid = v;
                      final s = client.findSecurityByUuid(v);
                      if (s != null) priceCtrl.text = s.latestPrice.toStringAsFixed(2);
                    });
                  },
                ),
                const SizedBox(height: 10),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('Hausse (≥)')),
                    ButtonSegment(value: false, label: Text('Baisse (≤)')),
                  ],
                  selected: {triggerAbove},
                  onSelectionChanged: (v) => setLocal(() => triggerAbove = v.first),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: priceCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Cours cible'),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Créer')),
            ],
          ),
        ),
      );

      if (ok == true) {
        final price = double.tryParse(priceCtrl.text.replaceAll(',', '.').trim());
        if (price != null && price > 0) {
          await ref.read(priceAlertsProvider.notifier).addRule(
                PriceAlertRule(
                  securityUuid: secUuid,
                  targetPrice: price,
                  triggerAbove: triggerAbove,
                ),
                client: client,
              );
        }
      }
    } finally {
      priceCtrl.dispose();
    }
  }
}
