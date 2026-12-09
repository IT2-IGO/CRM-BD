import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/api/dashboard_api_data_source.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../workspace/presentation/providers/workspace_providers.dart';
import '../../data/dashboard_repository_impl.dart';
import '../../domain/entities/activity_list_state.dart';
import '../../domain/entities/dashboard_date_range.dart';
import '../../domain/entities/dashboard_summary.dart';
import '../../domain/entities/pipeline_funnel.dart';
import '../../domain/repositories/dashboard_repository.dart';
import '../controllers/activity_list_controller.dart';

final dashboardApiDataSourceProvider = Provider<DashboardApiDataSource>((ref) => DioDashboardApiDataSource());

final dashboardRepositoryProvider = Provider<DashboardRepository>((ref) {
  return DashboardRepositoryImpl(ref.watch(dashboardApiDataSourceProvider));
});

/// The dashboard's date-range filter (Phase 17 §"Date Range") — plain
/// `StateProvider`, not `.autoDispose`, so the user's chosen range
/// survives navigating away from the dashboard tab and back (same
/// lifetime as `workspaceControllerProvider`, which this screen already
/// depends on). Defaults to `DashboardDateRange.all`, which reproduces
/// the dashboard's pre-Phase-17 request exactly (§"Default should
/// preserve current dashboard behavior").
final dashboardDateRangeProvider = StateProvider<DashboardDateRange>((ref) => DashboardDateRange.all);

/// The start-to-end dates picked with the calendar icon on "Analytics Dashboard"; null means all time.
final dashboardCustomRangeProvider = StateProvider<DateTimeRange?>((ref) => null);

String _isoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// KPI summary (Phase 11 §"Backend"; extended Phase 17 with period/
/// productivity analytics) — one small request, re-fetched whenever the
/// workspace or the selected date range changes, or the screen
/// invalidates it (pull-to-refresh), same pattern as
/// `callOutcomesProvider`/`leadReferenceDataProvider`.
final dashboardSummaryProvider = FutureProvider.autoDispose<DashboardSummary>((ref) async {
  final workspace = ref.watch(workspaceControllerProvider).selected;
  final user = ref.watch(authControllerProvider).user;
  final range = ref.watch(dashboardDateRangeProvider);
  final custom = ref.watch(dashboardCustomRangeProvider);
  if (workspace == null || user == null) {
    return const DashboardSummary(
      totalActiveLeads: 0,
      newLeads: 0,
      customers: 0,
      pendingFollowUps: 0,
      overdueFollowUps: 0,
      completedFollowUps: 0,
      totalCalls: 0,
      todaysCalls: 0,
      unreadNotifications: 0,
    );
  }
  final repository = ref.watch(dashboardRepositoryProvider);
  return repository.getSummary(
    accessToken: user.accessToken,
    workspaceId: workspace.workspace.id,
    range: range.apiValue,
    dateFrom: custom == null ? null : _isoDay(custom.start),
    dateTo: custom == null ? null : _isoDay(custom.end),
  );
});

/// Distinct-lead sales funnel for the Home "Pipeline distribution" chart; follows the Analytics date range.
final dashboardFunnelProvider = FutureProvider.autoDispose<PipelineFunnel>((ref) async {
  final workspace = ref.watch(workspaceControllerProvider).selected;
  final user = ref.watch(authControllerProvider).user;
  final custom = ref.watch(dashboardCustomRangeProvider);
  if (workspace == null || user == null) return PipelineFunnel.empty;
  return ref
      .watch(dashboardRepositoryProvider)
      .getFunnel(
        accessToken: user.accessToken,
        workspaceId: workspace.workspace.id,
        dateFrom: custom == null ? null : _isoDay(custom.start),
        dateTo: custom == null ? null : _isoDay(custom.end),
      );
});

final activityListControllerProvider = StateNotifierProvider.autoDispose<ActivityListController, ActivityListState>((ref) {
  return ActivityListController(ref.watch(dashboardRepositoryProvider), ref);
});
