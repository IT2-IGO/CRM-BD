import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/pick_date_range.dart';
import '../../../../core/widgets/widgets.dart';
import '../../data/transfer_api.dart';
import '../providers/transfer_providers.dart';
import '../widgets/transfer_requests_card.dart';

/// Open transfer requests and where each stands. Once the data team approves a lead it leaves this page and
/// is counted on the transferred list instead.
class TransferRequestsScreen extends ConsumerWidget {
  const TransferRequestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: brandAppBar(title: const Text('Transfer requests')),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(transferHomeProvider),
        child: ListView(padding: const EdgeInsets.all(AppSpacing.md), children: const [TransferRequestsCard(standalone: true)]),
      ),
    );
  }
}

/// Every lead that has been transferred away, with a custom date range (calendar icon).
class TransferredLeadsScreen extends ConsumerStatefulWidget {
  const TransferredLeadsScreen({super.key});

  @override
  ConsumerState<TransferredLeadsScreen> createState() => _TransferredLeadsScreenState();
}

class _TransferredLeadsScreenState extends ConsumerState<TransferredLeadsScreen> {
  DateTimeRange? _range;

  Future<void> _pick() async {
    final picked = await pickDateRange(context, initial: _range);
    if (picked != null) setState(() => _range = picked);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(transferHomeProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: brandAppBar(
        title: const Text('Leads Transferred'),
        actions: [
          IconButton(
            key: const Key('transferred-date-range'),
            tooltip: 'Select dates',
            icon: const Icon(Icons.calendar_month_outlined),
            onPressed: _pick,
          ),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => AppRetryView(message: 'Could not load transferred leads.', onRetry: () => ref.invalidate(transferHomeProvider)),
        data: (home) {
          final rows = transferredInRange(home.transferred, _range);
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(transferHomeProvider),
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                if (_range != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: InputChip(
                      key: const Key('transferred-range-chip'),
                      avatar: const Icon(Icons.calendar_month_outlined, size: 18),
                      label: Text(formatDateRange(_range!)),
                      onDeleted: () => setState(() => _range = null),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                  child: Text(
                    '${rows.length} lead${rows.length == 1 ? '' : 's'} transferred',
                    key: const Key('transferred-count'),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (rows.isEmpty)
                  const EmptyStateView(icon: Icons.swap_horiz, message: 'No transferred leads for this period.')
                else
                  for (final r in rows) _TransferredTile(row: r),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Keeps rows inside [range] (both days included). Rows the server gave no date for are kept.
List<TransferRequestRow> transferredInRange(List<TransferRequestRow> rows, DateTimeRange? range) {
  if (range == null) return rows;
  final start = DateTime(range.start.year, range.start.month, range.start.day);
  final end = DateTime(range.end.year, range.end.month, range.end.day).add(const Duration(days: 1));
  return [
    for (final r in rows)
      if (r.at == null || (!r.at!.isBefore(start) && r.at!.isBefore(end))) r,
  ];
}

class _TransferredTile extends StatelessWidget {
  const _TransferredTile({required this.row});

  final TransferRequestRow row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final to = row.toName ?? row.toTeamName ?? 'BD Data Team';
    final details = [
      if (row.leadPhone != null) row.leadPhone!,
      'To $to',
      if (row.at != null) formatDateRange(DateTimeRange(start: row.at!, end: row.at!)),
    ].join(' • ');
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.swap_horiz)),
        title: Text(row.leadName, style: theme.textTheme.titleSmall),
        subtitle: Text(details),
      ),
    );
  }
}
