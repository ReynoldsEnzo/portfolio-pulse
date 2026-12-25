import '../../data/storage/portfolio_storage.dart';
import '../../data/sync/google_drive_sync_service.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';

class PortfolioState {
  final bool isLoading;
  final bool isUpdatingQuotes;
  final bool isSyncing;
  final PortfolioClient? client;
  final PortfolioFileEntry? activeEntry;
  final List<PortfolioFileEntry> entries;
  final ReportingPeriod period;
  final DateTime? customStartDate;
  final String? selectedPortfolioUuid;
  final String? selectedAccountUuid;
  final SyncResult? pendingDriveConflict;
  final String? pendingSafConflict;
  final int revision; // incremented on every mutation to trigger derived recomputes
  final String? errorMessage;
  final bool requiresPassword;

  const PortfolioState({
    this.isLoading = true,
    this.isUpdatingQuotes = false,
    this.isSyncing = false,
    this.client,
    this.activeEntry,
    this.entries = const [],
    this.period = ReportingPeriod.p1Y,
    this.customStartDate,
    this.selectedPortfolioUuid,
    this.selectedAccountUuid,
    this.pendingDriveConflict,
    this.pendingSafConflict,
    this.revision = 0,
    this.errorMessage,
    this.requiresPassword = false,
  });

  bool get hasScopeFilter =>
      selectedPortfolioUuid != null || selectedAccountUuid != null;

  PortfolioState copyWith({
    bool? isLoading,
    bool? isUpdatingQuotes,
    bool? isSyncing,
    PortfolioClient? client,
    bool clearClient = false,
    PortfolioFileEntry? activeEntry,
    List<PortfolioFileEntry>? entries,
    ReportingPeriod? period,
    DateTime? customStartDate,
    String? selectedPortfolioUuid,
    String? selectedAccountUuid,
    bool clearScopeFilter = false,
    SyncResult? pendingDriveConflict,
    bool clearPendingConflict = false,
    String? pendingSafConflict,
    bool clearSafConflict = false,
    int? revision,
    String? errorMessage,
    bool? requiresPassword,
    bool clearError = false,
  }) {
    return PortfolioState(
      isLoading: isLoading ?? this.isLoading,
      isUpdatingQuotes: isUpdatingQuotes ?? this.isUpdatingQuotes,
      isSyncing: isSyncing ?? this.isSyncing,
      client: clearClient ? null : (client ?? this.client),
      activeEntry: activeEntry ?? this.activeEntry,
      entries: entries ?? this.entries,
      period: period ?? this.period,
      customStartDate: customStartDate ?? this.customStartDate,
      selectedPortfolioUuid:
          clearScopeFilter ? null : (selectedPortfolioUuid ?? this.selectedPortfolioUuid),
      selectedAccountUuid:
          clearScopeFilter ? null : (selectedAccountUuid ?? this.selectedAccountUuid),
      pendingDriveConflict: clearPendingConflict
          ? null
          : (pendingDriveConflict ?? this.pendingDriveConflict),
      pendingSafConflict: clearSafConflict
          ? null
          : (pendingSafConflict ?? this.pendingSafConflict),
      revision: revision ?? this.revision,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      requiresPassword: clearError
          ? (requiresPassword ?? false)
          : (requiresPassword ?? this.requiresPassword),
    );
  }
}
