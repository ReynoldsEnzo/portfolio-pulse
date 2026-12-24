import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/security/background_alerts_scheduler.dart';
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
  late final Future<void> _loadFuture;
  Future<void> _opQueue = Future<void>.value();

  PriceAlertsNotifier() : super(const []) {
    _loadFuture = _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final raw = prefs.getString(_key);
      if (raw == null) return;
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => PriceAlertRule.fromJson(e as Map<String, dynamic>))
          .toList();
      if (!mounted) return;
      state = list;
    } catch (_) {
      // Ignore malformed stored alerts rather than crashing initialization.
    }
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final next = _opQueue.then((_) async {
      await _loadFuture;
      return action();
    });
    _opQueue = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }

  Future<void> _save(List<PriceAlertRule> rules) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(rules.map((e) => e.toJson()).toList()));
  }

  Future<void> addRule(PriceAlertRule rule, {PortfolioClient? client}) {
    return _enqueue(() async {
      if (!mounted) return;
      final next = [...state, rule];
      state = next;
      await _save(next);
      if (!mounted) return;
      if (client != null) await syncBackgroundSchedule(client);
    });
  }

  Future<void> removeRule(String id, {PortfolioClient? client}) {
    return _enqueue(() async {
      if (!mounted) return;
      final next = state.where((r) => r.id != id).toList();
      state = next;
      await _save(next);
      if (!mounted) return;
      if (client != null) await syncBackgroundSchedule(client);
    });
  }

  /// Syncs enabled price alerts & recurring DCA plans into Android WorkManager (every 6h).
  Future<void> syncBackgroundSchedule(PortfolioClient client) async {
    await BackgroundAlertsScheduler.syncForClient(client);
  }

  /// Evaluates all enabled rules against latest prices and sends local Android notifications.
  Future<int> evaluateAndNotify(PortfolioClient client) async {
    await _loadFuture;
    if (!mounted) return 0;
    final rules = List<PriceAlertRule>.of(state);
    await syncBackgroundSchedule(client);
    if (!mounted) return 0;
    final l10n = currentAppL10n;
    int triggered = 0;
    for (int i = 0; i < rules.length; i++) {
      final r = rules[i];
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
          title: l10n.alertNotifTitle(sec.name),
          body: l10n.alertNotifBody(
            AppFormatters.currency(sec.latestPrice, currencyCode: sec.currencyCode),
            r.triggerAbove ? '≥' : '≤',
            AppFormatters.currency(r.targetPrice, currencyCode: sec.currencyCode),
          ),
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

class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  final Set<int> _executingPlanIndices = <int>{};

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(portfolioProvider).client;
    final alerts = ref.watch(priceAlertsProvider);
    final theme = Theme.of(context);

    if (client == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.alertsAppBar),
        actions: [
          IconButton(
            tooltip: l10n.alertCheckNowTooltip,
            icon: const Icon(Icons.notifications_active_rounded),
            onPressed: () async {
              final count = await ref.read(priceAlertsProvider.notifier).evaluateAndNotify(client);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    count > 0 ? l10n.alertTriggeredCount(count) : l10n.alertNoneTriggered,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addAlertDialog(client),
        icon: const Icon(Icons.add_alert_rounded),
        label: Text(l10n.alertNewFab),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
        children: [
          Text(l10n.alertPriceAlertsSection(alerts.length), style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          if (alerts.isEmpty)
            FintechCard(
              child: Text(l10n.alertEmptyPriceAlerts),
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
                            Text(sec?.name ?? l10n.alertDeletedSecurity, style: theme.textTheme.titleMedium),
                            Text(
                              l10n.alertTargetCurrentRow(
                                r.triggerAbove ? '≥' : '≤',
                                AppFormatters.currency(r.targetPrice, currencyCode: sec?.currencyCode ?? 'EUR'),
                                AppFormatters.currency(current, currencyCode: sec?.currencyCode ?? 'EUR'),
                              ),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (hit)
                        Chip(
                          label: Text(
                            l10n.alertTriggeredChip,
                            style: const TextStyle(fontSize: 11, color: AppColors.gain),
                          ),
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
          Text(l10n.alertDcaRemindersSection(client.plans.length), style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          if (client.plans.isEmpty)
            FintechCard(child: Text(l10n.alertNoSavingsPlans))
          else
            for (int i = 0; i < client.plans.length; i++) ...[
              Builder(builder: (context) {
                final plan = client.plans[i];
                final sec = client.findSecurityByUuid(plan.securityUuid);
                final nextDate = computeNextDcaDate(plan.startDate, plan.intervalMonths);
                final isBusy = _executingPlanIndices.contains(i);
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
                        l10n.alertNextDcaDue(sec?.name ?? '', AppFormatters.dateShort(nextDate)),
                      ),
                      trailing: FilledButton(
                        onPressed: isBusy ? null : () => _confirmAndExecutePlan(client, plan, i),
                        child: isBusy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Text(l10n.commonExecute),
                      ),
                    ),
                  ),
                );
              }),
            ],
        ],
      ),
    );
  }

  Future<void> _confirmAndExecutePlan(
    PortfolioClient client,
    InvestmentPlan plan,
    int index,
  ) async {
    if (_executingPlanIndices.contains(index)) return;
    final l10n = context.l10n;
    final sec = client.findSecurityByUuid(plan.securityUuid);
    final acc = client.findAccountByUuid(plan.accountUuid);
    final planCurrency = acc?.currencyCode ?? sec?.currencyCode ?? client.baseCurrency;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.dashExecutePlanTitle(plan.name)),
        content: Text(
          '${sec?.name ?? l10n.commonSecurity} • '
          '${AppFormatters.currency(plan.amount, currencyCode: planCurrency)}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.dashConfirmBuy),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_executingPlanIndices.contains(index)) return;

    setState(() => _executingPlanIndices.add(index));
    try {
      await ref.read(portfolioProvider.notifier).executeInvestmentPlanNow(plan);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.alertPlanExecutedSnack(plan.name))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _executingPlanIndices.remove(index));
      }
    }
  }

  Future<void> _addAlertDialog(PortfolioClient client) async {
    if (client.securities.isEmpty) return;
    final rule = await showDialog<PriceAlertRule>(
      context: context,
      builder: (_) => _AddPriceAlertDialog(client: client),
    );
    if (rule == null || !mounted) return;
    await ref.read(priceAlertsProvider.notifier).addRule(rule, client: client);
  }
}

class _AddPriceAlertDialog extends StatefulWidget {
  final PortfolioClient client;

  const _AddPriceAlertDialog({required this.client});

  @override
  State<_AddPriceAlertDialog> createState() => _AddPriceAlertDialogState();
}

class _AddPriceAlertDialogState extends State<_AddPriceAlertDialog> {
  late String _secUuid;
  bool _triggerAbove = true;
  late final TextEditingController _priceCtrl;

  @override
  void initState() {
    super.initState();
    final first = widget.client.securities.first;
    _secUuid = first.uuid;
    _priceCtrl = TextEditingController(text: first.latestPrice.toStringAsFixed(2));
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final client = widget.client;
    return AlertDialog(
      title: Text(l10n.alertCreateDialogTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _secUuid,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.commonSecurity),
            items: client.securities
                .map((s) => DropdownMenuItem(
                      value: s.uuid,
                      child: Text(s.name, overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: (v) {
              if (v == null) return;
              setState(() {
                _secUuid = v;
                final s = client.findSecurityByUuid(v);
                if (s != null) _priceCtrl.text = s.latestPrice.toStringAsFixed(2);
              });
            },
          ),
          const SizedBox(height: 10),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, label: Text(l10n.alertTriggerAbove)),
              ButtonSegment(value: false, label: Text(l10n.alertTriggerBelow)),
            ],
            selected: {_triggerAbove},
            onSelectionChanged: (v) => setState(() => _triggerAbove = v.first),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _priceCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: l10n.alertTargetPriceLabel),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () {
            final price = double.tryParse(_priceCtrl.text.replaceAll(',', '.').trim());
            if (price == null || price <= 0) {
              Navigator.pop(context);
              return;
            }
            Navigator.pop(
              context,
              PriceAlertRule(
                securityUuid: _secUuid,
                targetPrice: price,
                triggerAbove: _triggerAbove,
              ),
            );
          },
          child: Text(l10n.commonCreate),
        ),
      ],
    );
  }
}
