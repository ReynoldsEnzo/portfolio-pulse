import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/security/background_alerts_scheduler.dart';
import '../../core/security/native_bridge.dart';
import '../../core/security/secure_vault_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../core/widgets/portfolio_screen_scaffold.dart';
import '../../domain/models/portfolio_models.dart';
import '../../state/portfolio_providers.dart';

const _uuid = Uuid();

/// Deterministic 30-bit FNV-1a notification ID derived from [ruleId] so unread
/// alerts never overwrite one another when rules are added, removed, or reordered.
int stableAlertNotificationId(String ruleId) {
  int hash = 0x811c9dc5;
  for (final unit in ruleId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return 100000 + (hash & 0x3FFFFFFF);
}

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
  final SecureVaultService _vault;
  final AppPreferencesStore _prefs;
  final PlatformBridge _platform;
  late final Future<void> _loadFuture;
  Future<void> _opQueue = Future<void>.value();

  PriceAlertsNotifier({
    SecureVaultService? vault,
    AppPreferencesStore? preferences,
    PlatformBridge? platform,
  })  : _vault = vault ?? SecureVaultService(),
        _prefs = preferences ?? const SharedPreferencesAppStore(),
        _platform = platform ?? NativeBridge.bridge,
        super(const []) {
    _loadFuture = _load();
  }

  Future<void> _load() async {
    try {
      String? raw = await _vault.readPriceAlertsJson();
      if (!mounted) return;
      if (raw != null && raw.isNotEmpty) {
        if (await _prefs.containsKey(AppPrefKeys.legacyPriceAlerts)) {
          await _prefs.remove(AppPrefKeys.legacyPriceAlerts);
        }
      } else {
        raw = await _prefs.getString(AppPrefKeys.legacyPriceAlerts);
        if (raw != null && raw.isNotEmpty) {
          try {
            await _vault.savePriceAlertsJson(raw);
            await _prefs.remove(AppPrefKeys.legacyPriceAlerts);
          } on MissingPluginException {
            // Headless unit tests without secure storage plugin.
          } catch (_) {}
        }
      }
      if (!mounted || raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List<dynamic>) return;
      final list = <PriceAlertRule>[];
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        try {
          list.add(PriceAlertRule.fromJson(item));
        } catch (_) {
          // Skip malformed individual alert rules without dropping valid alerts.
        }
      }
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
    final encoded = jsonEncode(rules.map((e) => e.toJson()).toList());
    try {
      await _vault.savePriceAlertsJson(encoded);
      if (await _prefs.containsKey(AppPrefKeys.legacyPriceAlerts)) {
        await _prefs.remove(AppPrefKeys.legacyPriceAlerts);
      }
    } on MissingPluginException {
      await _prefs.setString(AppPrefKeys.legacyPriceAlerts, encoded);
    }
  }

  Future<void> addRule(PriceAlertRule rule, {PortfolioClient? client}) {
    return _enqueue(() async {
      if (!mounted) return;
      final prev = state;
      final next = [...prev, rule];
      await _save(next);
      if (!mounted) return;
      state = next;
      if (client != null) {
        try {
          await syncBackgroundSchedule(client, requestPermission: true);
        } catch (_) {
          // Rule is persisted; background schedule sync is best-effort.
        }
      }
    });
  }

  Future<void> removeRule(String id, {PortfolioClient? client}) {
    return _enqueue(() async {
      if (!mounted) return;
      final prev = state;
      final next = prev.where((r) => r.id != id).toList();
      await _save(next);
      if (!mounted) return;
      state = next;
      if (client != null) {
        try {
          await syncBackgroundSchedule(client);
        } catch (_) {
          // Removal is persisted; background schedule sync is best-effort.
        }
      }
    });
  }

  /// Syncs enabled price alerts & recurring DCA plans into Android WorkManager.
  Future<bool> syncBackgroundSchedule(
    PortfolioClient client, {
    bool requestPermission = false,
    bool? discreetMode,
  }) async {
    return BackgroundAlertsScheduler.syncForClient(
      client,
      vault: _vault,
      platform: _platform,
      preferences: _prefs,
      requestPermission: requestPermission,
      discreetMode: discreetMode,
    );
  }

  /// Evaluates all enabled rules against latest prices and sends local notifications
  /// on platforms that support them (requesting Android 13+ POST_NOTIFICATIONS first).
  Future<int> evaluateAndNotify(PortfolioClient client, {bool discreet = false}) async {
    await _loadFuture;
    if (!mounted) return 0;
    final rules = List<PriceAlertRule>.of(state);
    if (_platform.supportsLocalNotifications) {
      await _platform.requestNotificationPermission();
    }
    await syncBackgroundSchedule(
      client,
      requestPermission: true,
      discreetMode: discreet ? true : null,
    );
    if (!mounted) return 0;
    final l10n = currentAppL10n;
    final lang = await _prefs.getString(AppPrefKeys.locale) ?? '';
    int triggered = 0;
    for (final r in rules) {
      if (!r.enabled) continue;
      final sec = client.findSecurityByUuid(r.securityUuid);
      if (sec == null || sec.latestPrice <= 0) continue;
      final hit = r.triggerAbove
          ? sec.latestPrice >= r.targetPrice
          : sec.latestPrice <= r.targetPrice;
      if (hit) {
        triggered++;
        await _platform.showLocalNotification(
          id: stableAlertNotificationId(r.id),
          title: l10n.alertNotifTitle(sec.name),
          body: l10n.alertNotifBody(
            AppFormatters.currency(
              sec.latestPrice,
              currencyCode: sec.currencyCode,
              discreet: discreet,
            ),
            r.triggerAbove ? '≥' : '≤',
            AppFormatters.currency(
              r.targetPrice,
              currencyCode: sec.currencyCode,
              discreet: discreet,
            ),
          ),
          lang: lang,
        );
      }
    }
    return triggered;
  }
}

final priceAlertsProvider = StateNotifierProvider<PriceAlertsNotifier, List<PriceAlertRule>>(
  (ref) => PriceAlertsNotifier(
    vault: ref.read(secureVaultProvider),
    preferences: ref.read(appPreferencesProvider),
    platform: ref.read(platformBridgeProvider),
  ),
);

DateTime _anchoredMonthDate(int baseYear, int baseMonth, int monthsToAdd, int anchorDay) {
  final totalMonths = baseYear * 12 + (baseMonth - 1) + monthsToAdd;
  final targetYear = totalMonths ~/ 12;
  final targetMonth = (totalMonths % 12) + 1;
  final lastDayOfMonth = DateTime(targetYear, targetMonth + 1, 0).day;
  final day = anchorDay.clamp(1, lastDayOfMonth);
  return DateTime(targetYear, targetMonth, day);
}

/// Computes the exact next scheduled DCA date >= [now] by stepping from [startDate]
/// in multiples of [intervalMonths], clamping days 29–31 to each target month's true
/// last day (e.g. Feb 28/29, Apr 30, Mar 31) rather than coercing to the 28th.
DateTime computeNextDcaDate(DateTime startDate, int intervalMonths, {DateTime? now}) {
  final step = intervalMonths <= 0 ? 1 : intervalMonths;
  final today = now ?? DateTime.now();
  final todayDay = DateTime(today.year, today.month, today.day);
  final anchorDay = startDate.day.clamp(1, 31);
  var candidate = _anchoredMonthDate(startDate.year, startDate.month, 0, anchorDay);
  if (!candidate.isBefore(todayDay)) return candidate;

  final monthsDiff = (todayDay.year - startDate.year) * 12 + (todayDay.month - startDate.month);
  var stepIdx = monthsDiff ~/ step;
  candidate = _anchoredMonthDate(startDate.year, startDate.month, stepIdx * step, anchorDay);
  while (candidate.isBefore(todayDay)) {
    stepIdx += 1;
    candidate = _anchoredMonthDate(startDate.year, startDate.month, stepIdx * step, anchorDay);
  }
  return candidate;
}

class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  final Set<String> _executingPlanIds = <String>{};

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(portfolioProvider).client;
    final alerts = ref.watch(priceAlertsProvider);
    final discreet = ref.watch(appSettingsProvider).discreetMode;
    final platform = ref.watch(platformBridgeProvider);
    final theme = Theme.of(context);

    final l10n = context.l10n;
    if (client == null) {
      return PortfolioScreenGuard(title: l10n.alertsAppBar);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.alertsAppBar),
        actions: [
          IconButton(
            tooltip: l10n.alertCheckNowTooltip,
            icon: const Icon(Icons.notifications_active_rounded),
            onPressed: () async {
              final count = await ref
                  .read(priceAlertsProvider.notifier)
                  .evaluateAndNotify(client, discreet: discreet);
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
        onPressed: () => _addAlertDialog(),
        icon: const Icon(Icons.add_alert_rounded),
        label: Text(l10n.alertNewFab),
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!platform.supportsLocalNotifications) ...[
                    FintechCard(
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline_rounded, color: AppColors.warning),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              l10n.alertAndroidOnlyBanner,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Text(l10n.alertPriceAlertsSection(alerts.length), style: theme.textTheme.titleLarge),
                ],
              ),
            ),
          ),
          if (alerts.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(
                child: FintechCard(
                  child: Text(l10n.alertEmptyPriceAlerts),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.builder(
                itemCount: alerts.length,
                itemBuilder: (context, index) {
                  final r = alerts[index];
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
                                Text(
                                  sec?.name ?? l10n.alertDeletedSecurity,
                                  style: theme.textTheme.titleMedium,
                                ),
                                Text(
                                  l10n.alertTargetCurrentRow(
                                    r.triggerAbove ? '≥' : '≤',
                                    AppFormatters.currency(
                                      r.targetPrice,
                                      currencyCode: sec?.currencyCode ?? 'EUR',
                                      discreet: discreet,
                                    ),
                                    AppFormatters.currency(
                                      current,
                                      currencyCode: sec?.currencyCode ?? 'EUR',
                                      discreet: discreet,
                                    ),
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
                            tooltip: l10n.delete,
                            icon: const Icon(Icons.delete_outline_rounded, size: 20),
                            onPressed: () => _confirmDeleteAlert(
                              r.id,
                              sec?.name ?? l10n.alertDeletedSecurity,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Text(
                l10n.alertDcaRemindersSection(client.plans.length),
                style: theme.textTheme.titleLarge,
              ),
            ),
          ),
          if (client.plans.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 90),
              sliver: SliverToBoxAdapter(
                child: FintechCard(child: Text(l10n.alertNoSavingsPlans)),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 90),
              sliver: SliverList.builder(
                itemCount: client.plans.length,
                itemBuilder: (context, i) {
                  final plan = client.plans[i];
                  final sec = client.findSecurityByUuid(plan.securityUuid);
                  final acc = client.findAccountByUuid(plan.accountUuid);
                  final planCurrency = acc?.currencyCode ?? sec?.currencyCode ?? client.baseCurrency;
                  final nextDate = computeNextDcaDate(plan.startDate, plan.intervalMonths);
                  final isBusy = _executingPlanIds.contains(plan.internalId);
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
                          onPressed: isBusy
                              ? null
                              : () => _confirmAndExecutePlan(
                                    planId: plan.internalId,
                                    planName: plan.name,
                                    securityName: sec?.name ?? l10n.commonSecurity,
                                    amount: plan.amount,
                                    currencyCode: planCurrency,
                                  ),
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
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmAndExecutePlan({
    required String planId,
    required String planName,
    required String securityName,
    required double amount,
    required String currencyCode,
  }) async {
    if (_executingPlanIds.contains(planId)) return;
    final l10n = context.l10n;
    final discreet = ref.read(appSettingsProvider).discreetMode;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.dashExecutePlanTitle(planName)),
        content: Text(
          '$securityName • '
          '${AppFormatters.currency(amount, currencyCode: currencyCode, discreet: discreet)}',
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
    if (_executingPlanIds.contains(planId)) return;

    setState(() => _executingPlanIds.add(planId));
    try {
      await ref.read(portfolioCrudProvider).executeInvestmentPlanNow(planId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.alertPlanExecutedSnack(planName))),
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
        setState(() => _executingPlanIds.remove(planId));
      }
    }
  }

  Future<void> _confirmDeleteAlert(
    String ruleId,
    String securityLabel,
  ) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.alertDeleteTitle),
        content: Text(l10n.alertDeleteBody(securityLabel)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.loss),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final liveClient = ref.read(portfolioProvider).client;
      await ref.read(priceAlertsProvider.notifier).removeRule(ruleId, client: liveClient);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _addAlertDialog() async {
    final initialClient = ref.read(portfolioProvider).client;
    if (initialClient == null || initialClient.securities.isEmpty) return;
    final securityOptions = [
      for (final s in initialClient.securities)
        (uuid: s.uuid, name: s.name, latestPrice: s.latestPrice),
    ];
    final rule = await showDialog<PriceAlertRule>(
      context: context,
      builder: (_) => _AddPriceAlertDialog(securityOptions: securityOptions),
    );
    if (rule == null || !mounted) return;
    try {
      final liveClient = ref.read(portfolioProvider).client;
      await ref.read(priceAlertsProvider.notifier).addRule(rule, client: liveClient);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}

class _AddPriceAlertDialog extends StatefulWidget {
  final List<({String uuid, String name, double latestPrice})> securityOptions;

  const _AddPriceAlertDialog({required this.securityOptions});

  @override
  State<_AddPriceAlertDialog> createState() => _AddPriceAlertDialogState();
}

class _AddPriceAlertDialogState extends State<_AddPriceAlertDialog> {
  late String _secUuid;
  bool _triggerAbove = true;
  late final TextEditingController _priceCtrl;
  String? _priceError;

  @override
  void initState() {
    super.initState();
    final first = widget.securityOptions.first;
    _secUuid = first.uuid;
    _priceCtrl = TextEditingController(text: AppFormatters.editablePrice(first.latestPrice));
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.alertCreateDialogTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _secUuid,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.commonSecurity),
            items: widget.securityOptions
                .map((s) => DropdownMenuItem(
                      value: s.uuid,
                      child: Text(s.name, overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: (v) {
              if (v == null) return;
              setState(() {
                _secUuid = v;
                _priceError = null;
                final s = widget.securityOptions.where((e) => e.uuid == v).firstOrNull;
                if (s != null) _priceCtrl.text = AppFormatters.editablePrice(s.latestPrice);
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
            decoration: InputDecoration(
              labelText: l10n.alertTargetPriceLabel,
              errorText: _priceError,
            ),
            onChanged: (_) {
              if (_priceError != null) setState(() => _priceError = null);
            },
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () {
            final price = AppFormatters.parseNumber(_priceCtrl.text);
            if (price == null || price <= 0) {
              setState(() => _priceError = l10n.txInvalidAmountError);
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
