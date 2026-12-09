import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/widgets.dart';
import '../../../leads/presentation/providers/leads_providers.dart';
import '../../data/transfer_api.dart';
import '../providers/transfer_providers.dart';

/// Home card: lead transfers waiting for the member (incoming), the member's own open requests (outgoing)
/// and, for team heads, requests to approve. Hidden while loading, on a failure, and when there is nothing
/// to show, so it never gets in the way of the rest of Home.
class TransferRequestsCard extends ConsumerStatefulWidget {
  const TransferRequestsCard({super.key, this.standalone = false});

  /// On the Transfer requests page: no card or title, only open requests (approved ones are in the
  /// transferred list), and a message when there is nothing open.
  final bool standalone;

  @override
  ConsumerState<TransferRequestsCard> createState() => _TransferRequestsCardState();
}

class _TransferRequestsCardState extends ConsumerState<TransferRequestsCard> {
  bool _busy = false;

  /// Runs one button's call, shows the server's text if it refuses, and reloads the card either way.
  Future<void> _run(Future<void> Function(TransferApi api) call, {bool movesLead = false}) async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await call(ref.read(transferApiProvider));
      if (movesLead) {
        ref.invalidate(leadListControllerProvider);
      }
    } on TransferApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Something went wrong. Please try again.')));
    } finally {
      ref.invalidate(transferHomeProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject(TransferRequestRow row) async {
    final note = await showDialog<String>(context: context, builder: (_) => const _RejectDialog());
    if (note == null) return;
    await _run((api) => api.decide(row.id, approve: false, note: note));
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(transferHomeProvider);
    final standalone = widget.standalone;
    if (standalone && async.isLoading && !async.hasValue) return const Center(child: CircularProgressIndicator());
    if (standalone && async.hasError && !async.hasValue) {
      return AppRetryView(message: 'Could not load transfer requests.', onRetry: () => ref.invalidate(transferHomeProvider));
    }
    final home = async.valueOrNull;
    if (home == null || (!standalone && home.isEmpty)) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final nothingOpen = home.received.isEmpty && home.openRequestCount == 0;
    if (standalone && nothingOpen) {
      return const EmptyStateView(icon: Icons.swap_horiz, message: 'No transfer requests right now.');
    }
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!standalone)
          Row(
            children: [
              const Icon(Icons.swap_horiz),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text('Transfer requests', style: theme.textTheme.titleMedium)),
              if (home.awaitingMe > 0)
                Container(
                  key: const Key('transfer-badge'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(12)),
                  child: Text(
                    '${home.awaitingMe}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
            ],
          ),
        if (home.received.isNotEmpty) ...[
          const _GroupTitle('Given to you'),
          for (final r in home.received)
            _RequestTile(
              row: r,
              title: '${r.fromName ?? 'A teammate'} gave you ${r.leadName}',
              subtitle: r.leadPhone ?? '',
              actions: const [],
            ),
        ],
        if (home.incoming.isNotEmpty) ...[
          const _GroupTitle('Waiting for you'),
          for (final r in home.incoming)
            _RequestTile(
              row: r,
              subtitle: 'From ${r.fromName ?? 'a teammate'}',
              actions: [
                TextButton(
                  key: Key('transfer-decline-${r.id}'),
                  onPressed: _busy ? null : () => _run((api) => api.accept(r.id, accept: false)),
                  child: const Text('Decline'),
                ),
                FilledButton(
                  key: Key('transfer-accept-${r.id}'),
                  onPressed: _busy ? null : () => _run((api) => api.accept(r.id, accept: true)),
                  child: const Text('Accept'),
                ),
              ],
            ),
        ],
        if (home.approvals.isNotEmpty) ...[
          const _GroupTitle('To approve'),
          for (final r in home.approvals)
            _RequestTile(
              row: r,
              subtitle: r.kind == 'cross_team'
                  ? '${r.fromName ?? 'A teammate'} → ${r.toTeamName ?? 'any team (data team decides)'}'
                  : '${r.fromName ?? 'A teammate'} → ${r.toName ?? 'a teammate'}',
              actions: [
                TextButton(key: Key('transfer-reject-${r.id}'), onPressed: _busy ? null : () => _reject(r), child: const Text('Reject')),
                FilledButton(
                  key: Key('transfer-approve-${r.id}'),
                  onPressed: _busy ? null : () => _run((api) => api.decide(r.id, approve: true), movesLead: true),
                  child: const Text('Approve'),
                ),
              ],
            ),
        ],
        if ((standalone ? home.openOutgoing : home.outgoing).isNotEmpty) ...[
          const _GroupTitle('Sent by you'),
          for (final r in (standalone ? home.openOutgoing : home.outgoing))
            _RequestTile(
              row: r,
              subtitle: r.kind == 'cross_team' ? 'To ${r.toTeamName ?? 'another team'}' : 'To ${r.toName ?? 'a teammate'}',
              status: r.status,
              actions: [
                if (_withdrawable(r.status))
                  TextButton(
                    key: Key('transfer-withdraw-${r.id}'),
                    onPressed: _busy ? null : () => _run((api) => api.cancel(r.id)),
                    child: const Text('Withdraw'),
                  ),
              ],
            ),
        ],
        if (!standalone && home.sentOut.isNotEmpty) ...[
          const _GroupTitle('Sent to the data team'),
          for (final r in home.sentOut)
            _RequestTile(row: r, subtitle: r.toTeamName == null ? '' : 'Suggested: ${r.toTeamName}', status: 'sent_out', actions: const []),
        ],
      ],
    );
    if (standalone) return body;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Card(
        key: const Key('transfer-requests-card'),
        child: Padding(padding: const EdgeInsets.all(AppSpacing.md), child: body),
      ),
    );
  }

  static bool _withdrawable(String status) => status == 'awaiting_accept' || status == 'pending';
}

/// Asks for the (optional) note when a team head rejects a transfer. Owns its controller so it is
/// disposed only after the dialog has fully closed.
class _RejectDialog extends StatefulWidget {
  const _RejectDialog();

  @override
  State<_RejectDialog> createState() => _RejectDialogState();
}

class _RejectDialogState extends State<_RejectDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reject transfer'),
    content: TextField(
      key: const Key('transfer-reject-note'),
      controller: _controller,
      maxLines: 2,
      decoration: const InputDecoration(labelText: 'Note (required)'),
      onChanged: (_) => setState(() {}),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      FilledButton(
        onPressed: _controller.text.trim().isEmpty ? null : () => Navigator.of(context).pop(_controller.text),
        child: const Text('Reject'),
      ),
    ],
  );
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.xs),
    child: Text(text, style: Theme.of(context).textTheme.labelLarge),
  );
}

class _RequestTile extends StatelessWidget {
  const _RequestTile({required this.row, required this.subtitle, required this.actions, this.status, this.title});

  final TransferRequestRow row;
  final String? title;
  final String subtitle;
  final String? status;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title ?? row.leadName, style: theme.textTheme.titleSmall)),
              if (status != null) _StatusChip(status!),
            ],
          ),
          if (subtitle.isNotEmpty) Text(subtitle, style: theme.textTheme.bodySmall),
          if (row.reason != null) Text('"${row.reason}"', style: theme.textTheme.bodySmall),
          if (actions.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(spacing: AppSpacing.sm, children: actions),
            ),
        ],
      ),
    );
  }
}

/// The coloured status of a request the member sent.
class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);

  final String status;

  static (String, Color) _look(String s) => switch (s) {
    'awaiting_accept' => ('Waiting for teammate', Colors.orange),
    'pending' => ('Waiting for your team head', Colors.blue),
    'sent_out' => ('Approved: with the data team', Colors.green),
    'approved' => ('Approved', Colors.green),
    'rejected' => ('Rejected', Colors.red),
    'declined' => ('Declined', Colors.red),
    'cancelled' => ('Cancelled', Colors.grey),
    _ => (s, Colors.grey),
  };

  @override
  Widget build(BuildContext context) {
    final (label, color) = _look(status);
    return Container(
      key: Key('transfer-status-$status'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}
