import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/route_paths.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/widgets.dart';
import '../../../call_outcome/domain/interested_in_field.dart' show optionForStoredValue;
import '../../../custom_fields/domain/entities/custom_field.dart';
import '../../../custom_fields/presentation/providers/custom_field_providers.dart';
import '../../domain/entities/lead.dart';
import '../../domain/entities/lead_list_state.dart';
import '../providers/leads_providers.dart';
import 'lead_list_screen.dart' show LeadListTile;

/// The Lead bucket: every lead that has been called, newest into the bucket first (a stack: the lead
/// called most recently is on top). Opened from Home's "Lead bucket" tile. A lead lands here the first
/// time it is called, and leaves Allocations at the same moment.
class LeadBucketScreen extends ConsumerStatefulWidget {
  const LeadBucketScreen({super.key});

  @override
  ConsumerState<LeadBucketScreen> createState() => _LeadBucketScreenState();
}

class _LeadBucketScreenState extends ConsumerState<LeadBucketScreen> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(() {
      if (!_scrollController.hasClients) return;
      if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 200) {
        ref.read(leadBucketControllerProvider.notifier).loadMore();
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(leadBucketControllerProvider);
    final controller = ref.read(leadBucketControllerProvider.notifier);
    final fields = ref.watch(workspaceCustomFieldsProvider).valueOrNull ?? const <CustomField>[];
    final statusField = fields.where((f) => f.code == 'status').firstOrNull;
    return Scaffold(
      appBar: brandAppBar(title: Text(state.total > 0 ? 'Lead bucket (${state.total})' : 'Lead bucket')),
      body: switch (state.status) {
        LeadListStatus.initial || LeadListStatus.loading => const Center(child: CircularProgressIndicator()),
        LeadListStatus.error => AppRetryView(message: state.errorMessage ?? 'Could not load the lead bucket.', onRetry: controller.refresh),
        LeadListStatus.empty => RefreshIndicator(
          onRefresh: controller.refresh,
          child: ListView(
            children: const [
              SizedBox(height: 80),
              EmptyStateView(icon: Icons.inventory_2_outlined, message: 'No called leads yet. A lead lands here once you call it.'),
            ],
          ),
        ),
        _ => RefreshIndicator(
          onRefresh: controller.refresh,
          // The same plain divided list Allocations uses.
          child: ListView.separated(
            key: const Key('lead-bucket-list'),
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(AppSpacing.sm),
            itemCount: state.items.length + (state.status == LeadListStatus.loadingMore ? 1 : 0),
            // Each lead is its own card with a gap between, so one lead reads apart from the next.
            separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
            itemBuilder: (context, index) {
              if (index >= state.items.length) {
                return const Padding(
                  padding: EdgeInsets.all(AppSpacing.md),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                );
              }
              final lead = state.items[index];
              return _LeadCard(
                child: LeadListTile(
                  lead: lead,
                  trailingMeta: _calledOn(lead),
                  statusNote: statusField == null ? null : optionForStoredValue(statusField, lead.customFields['status'])?.label,
                  onTap: () => context.push(lead.isCustomer ? RoutePaths.customerDetail(lead.id) : RoutePaths.leadDetail(lead.id)),
                ),
              );
            },
          ),
        ),
      },
    );
  }

  String? _calledOn(Lead lead) {
    final at = lead.firstCalledAt?.toLocal();
    if (at == null) return null;
    String two(int n) => n.toString().padLeft(2, '0');
    return 'Called ${at.year}-${two(at.month)}-${two(at.day)}';
  }
}

/// A white rounded card with a thin border around one lead row.
class _LeadCard extends StatelessWidget {
  const _LeadCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(AppRadius.standard),
        border: Border.all(color: theme.colorScheme.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
