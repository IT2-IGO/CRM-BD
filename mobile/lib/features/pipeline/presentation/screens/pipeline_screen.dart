import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/route_paths.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/funnel_colors.dart';
import '../../../../core/widgets/pick_date_range.dart';
import '../../../../core/widgets/widgets.dart';
import '../../../dashboard/presentation/providers/dashboard_providers.dart' show dashboardFunnelProvider, dashboardSummaryProvider;
import '../../../leads/domain/entities/lead_status.dart';
import '../../domain/entities/pipeline_column.dart';
import '../../domain/entities/pipeline_lead_card.dart';
import '../../domain/entities/pipeline_state.dart';
import '../providers/pipeline_providers.dart';

/// Pipeline / Sales Funnel board (Phase 12) — leads grouped into columns
/// by the workspace's own `lead_statuses`, never a hardcoded status list
/// (§"Status Handling"). Its own screen (`RoutePaths.pipeline`), reached
/// from the Lead List app bar — the existing shell (app bar/nav) is
/// otherwise untouched (§"Do NOT redesign the existing app shell").
class PipelineScreen extends ConsumerStatefulWidget {
  const PipelineScreen({super.key});

  @override
  ConsumerState<PipelineScreen> createState() => _PipelineScreenState();
}

class _PipelineScreenState extends ConsumerState<PipelineScreen> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(pipelineControllerProvider);

    return Scaffold(
      appBar: brandAppBar(
        title: const Text('Pipeline'),
        actions: [
          IconButton(
            key: const Key('pipeline-date-range'),
            tooltip: 'Select date range',
            icon: const Icon(Icons.calendar_month_outlined),
            onPressed: () async {
              final picked = await pickDateRange(context, initial: state.dateRange);
              if (picked != null) ref.read(pipelineControllerProvider.notifier).setDateRange(picked);
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: TextField(
              controller: _searchController,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search by name, phone, or email', isDense: true),
              onChanged: (value) => ref.read(pipelineControllerProvider.notifier).updateSearch(value),
            ),
          ),
          if (state.dateRange != null)
            Padding(
              padding: const EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.md, bottom: AppSpacing.xs),
              child: Align(
                alignment: Alignment.centerLeft,
                child: InputChip(
                  key: const Key('pipeline-range-chip'),
                  avatar: const Icon(Icons.calendar_month_outlined, size: 18),
                  label: Text(formatDateRange(state.dateRange!)),
                  onDeleted: () => ref.read(pipelineControllerProvider.notifier).setDateRange(null),
                ),
              ),
            ),
          Expanded(child: _buildBody(context, state)),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, PipelineState state) {
    switch (state.status) {
      case PipelineStatus.initial:
      case PipelineStatus.loading:
        return const Center(child: CircularProgressIndicator());

      case PipelineStatus.error:
        return AppRetryView(
          message: state.errorMessage ?? 'Could not load the pipeline.',
          onRetry: () => ref.read(pipelineControllerProvider.notifier).refresh(),
        );

      case PipelineStatus.empty:
        return RefreshIndicator(
          onRefresh: () => ref.read(pipelineControllerProvider.notifier).refresh(),
          child: ListView(
            children: [
              const SizedBox(height: 80),
              EmptyStateView(
                icon: Icons.view_column_outlined,
                message: state.searchQuery.isNotEmpty
                    ? 'No leads match "${state.searchQuery}".'
                    : (state.dateRange != null ? 'No leads in this date range.' : 'No leads in the pipeline yet.'),
              ),
            ],
          ),
        );

      case PipelineStatus.success:
      case PipelineStatus.refreshing:
        return _PipelineBoard(columns: state.columns);
    }
  }
}

/// A horizontally-scrolling row of status columns, each independently
/// vertically-scrolling — the standard Kanban-board layout. Wrapped in a
/// vertical `SingleChildScrollView` (rather than a horizontal one) so
/// `RefreshIndicator`'s pull-down gesture still works: the outer
/// scrollable is vertical (its content is exactly one viewport tall, so
/// it never actually needs to scroll), while the horizontal board
/// scrolls independently inside it.
class _PipelineBoard extends ConsumerWidget {
  const _PipelineBoard({required this.columns});

  final List<PipelineColumn> columns;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allStatuses = columns.map((c) => c.status).toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        return RefreshIndicator(
          onRefresh: () => ref.read(pipelineControllerProvider.notifier).refresh(),
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: SizedBox(
              height: constraints.maxHeight,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(AppSpacing.md),
                itemCount: columns.length,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.md),
                  child: _PipelineColumnView(column: columns[index], position: index, allStatuses: allStatuses),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PipelineColumnView extends StatelessWidget {
  const _PipelineColumnView({required this.column, required this.position, required this.allStatuses});

  final PipelineColumn column;
  final int position;
  final List<LeadStatus> allStatuses;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Each column wears the lighter tint of its funnel stage's colour (Allocated purple, Called yellow, ...).
    final base = FunnelColors.colorAt(FunnelColors.indexOfName(column.status.name) ?? position);
    final light = FunnelColors.lightOf(base);
    final headerFill = FunnelColors.lightOf(base, 0.7);
    return SizedBox(
      width: 280,
      child: Container(
        decoration: BoxDecoration(
          color: light,
          borderRadius: BorderRadius.circular(AppRadius.standard),
          border: Border.all(color: base.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.sm, AppSpacing.sm, AppSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      key: Key('pipeline-header-${column.status.name}'),
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                      decoration: BoxDecoration(color: headerFill, borderRadius: BorderRadius.circular(AppRadius.standard)),
                      child: Text(
                        column.status.name,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: Color.lerp(base, Colors.black, 0.35),
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text('${column.total}', style: theme.textTheme.labelLarge?.copyWith(color: Color.lerp(base, Colors.black, 0.35))),
                ],
              ),
            ),
            Divider(height: 1, color: base.withValues(alpha: 0.3)),
            Expanded(
              child: column.leads.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Text('No leads here.', style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      itemCount: column.leads.length,
                      itemBuilder: (context, index) => Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: _PipelineLeadCardTile(
                          lead: column.leads[index],
                          otherStatuses: allStatuses.where((s) => s.id != column.status.id).toList(),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PipelineLeadCardTile extends ConsumerWidget {
  const _PipelineLeadCardTile({required this.lead, required this.otherStatuses});

  final PipelineLeadCard lead;
  final List<LeadStatus> otherStatuses;

  Future<void> _changeStatus(BuildContext context, WidgetRef ref, LeadStatus newStatus) async {
    final ok = await ref.read(pipelineControllerProvider.notifier).changeStatus(leadId: lead.id, statusId: newStatus.id);
    ref.invalidate(dashboardFunnelProvider);
    ref.invalidate(dashboardSummaryProvider);
    if (!context.mounted) return;
    if (!ok) {
      final message = ref.read(pipelineControllerProvider).errorMessage ?? 'Could not change the lead status.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final contact = [lead.phone, lead.email].where((v) => v != null && v.isNotEmpty).join(' • ');
    return Material(
      color: theme.cardTheme.color,
      borderRadius: BorderRadius.circular(AppRadius.standard),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.standard),
        onTap: () => context.push(RoutePaths.leadDetail(lead.id)),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.standard),
            border: Border.all(color: theme.colorScheme.outline.withValues(alpha: 0.6)),
          ),
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(lead.name, style: theme.textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  if (otherStatuses.isNotEmpty)
                    PopupMenuButton<LeadStatus>(
                      icon: Icon(Icons.more_vert, size: 18, color: theme.colorScheme.outline),
                      tooltip: 'Change status',
                      padding: EdgeInsets.zero,
                      onSelected: (status) => _changeStatus(context, ref, status),
                      itemBuilder: (context) => [
                        for (final status in otherStatuses) PopupMenuItem(value: status, child: Text('Move to ${status.name}')),
                      ],
                    ),
                ],
              ),
              if (contact.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(contact, style: theme.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
              const SizedBox(height: AppSpacing.xs),
              MetaRow(
                items: [
                  MetaItem(Icons.flag_outlined, lead.priority),
                  MetaItem(Icons.person_outline, lead.assignedMember?.displayName ?? 'Unassigned'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
