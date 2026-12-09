import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/widgets.dart';
import '../../domain/entities/activity_list_state.dart';
import '../providers/dashboard_providers.dart';
import 'dashboard_screen.dart' show RecentActivityTile;

/// The full Recent activity log: every activity, newest first, opened from Home's "Load more" button.
/// Reads the same feed as Home (`activityListControllerProvider`); more entries load as the list is
/// scrolled to the end, or with the button at the bottom.
class RecentActivityScreen extends ConsumerWidget {
  const RecentActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(activityListControllerProvider);
    final controller = ref.read(activityListControllerProvider.notifier);
    return Scaffold(
      appBar: brandAppBar(title: const Text('Recent activity')),
      body: switch (state.status) {
        ActivityListStatus.initial || ActivityListStatus.loading => const Center(child: CircularProgressIndicator()),
        ActivityListStatus.error => AppRetryView(
          message: state.errorMessage ?? 'Could not load recent activity.',
          onRetry: controller.refresh,
        ),
        ActivityListStatus.empty => RefreshIndicator(
          onRefresh: controller.refresh,
          child: ListView(
            children: const [
              SizedBox(height: 80),
              EmptyStateView(icon: Icons.timeline_outlined, message: 'No activity yet.'),
            ],
          ),
        ),
        _ => RefreshIndicator(
          onRefresh: controller.refresh,
          child: ListView.builder(
            key: const Key('recent-activity-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(AppSpacing.md),
            itemCount: state.items.length + 1,
            itemBuilder: (context, index) {
              if (index < state.items.length) return RecentActivityTile(item: state.items[index]);
              if (state.status == ActivityListStatus.loadingMore) {
                return const Padding(
                  padding: EdgeInsets.all(AppSpacing.md),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (!state.hasMore) {
                return Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Center(child: Text('${state.total} activities', style: Theme.of(context).textTheme.bodySmall)),
                );
              }
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: OutlinedButton(
                  key: const Key('recent-activity-page-load-more'),
                  onPressed: controller.loadMore,
                  child: const Text('Load more'),
                ),
              );
            },
          ),
        ),
      },
    );
  }
}
