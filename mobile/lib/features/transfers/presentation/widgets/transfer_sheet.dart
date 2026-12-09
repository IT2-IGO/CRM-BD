import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../data/transfer_api.dart';

/// Sends a lead either straight to a teammate, or to another team (approval, then the data team). Pops with
/// the message to show the member once the server accepted it; a refusal stays on the sheet, in the
/// server's own words.
class TransferSheet extends StatefulWidget {
  const TransferSheet({super.key, required this.api, required this.leadId, required this.leadName, required this.targets});

  final TransferApi api;
  final String leadId;
  final String leadName;
  final TransferTargets targets;

  @override
  State<TransferSheet> createState() => _TransferSheetState();
}

class _TransferSheetState extends State<TransferSheet> {
  final _search = TextEditingController();
  final _reason = TextEditingController();
  TransferTarget? _member;

  /// "BD Data Team" is chosen: the lead goes to the data team (after the team head's approval for executives).
  bool _dataTeam = false;
  String _query = '';
  bool _sending = false;
  String? _error;

  bool get _hasTeam => widget.targets.canSendToOtherTeam;

  @override
  void dispose() {
    _search.dispose();
    _reason.dispose();
    super.dispose();
  }

  bool get _reasonOk => !_dataTeam || _reason.text.trim().length >= 3;
  bool get _canSend => !_sending && _reasonOk && (_dataTeam || _member != null);

  Future<void> _send() async {
    if (!_canSend) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final String message;
      if (_dataTeam) {
        final result = await widget.api.request(leadId: widget.leadId, otherTeam: true, reason: _reason.text);
        message = result.approved ? 'Sent to the BD Data Team.' : 'Sent to your team head for approval.';
      } else {
        final member = _member!;
        await widget.api.request(leadId: widget.leadId, toMemberId: member.id, reason: _reason.text);
        message = 'Lead moved to ${member.name}.';
      }
      if (!mounted) return;
      Navigator.of(context).pop(message);
    } on TransferApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not send. Please try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            key: const Key('transfer-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Transfer ${widget.leadName}',
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: AppColors.textHeading),
              ),
              const SizedBox(height: AppSpacing.sm),
              Container(
                key: const Key('transfer-mode'),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(AppRadius.standard)),
                child: Text(
                  'Lead Transfer',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              ..._picker(),
              TextField(
                key: const Key('transfer-reason'),
                controller: _reason,
                enabled: !_sending,
                maxLines: 2,
                style: theme.textTheme.bodyLarge,
                decoration: InputDecoration(labelText: _dataTeam ? 'Reason (required)' : 'Reason (optional)'),
                onChanged: (_) => setState(() {}),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  _error!,
                  key: const Key('transfer-error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _sending ? null : () => Navigator.of(context).pop(),
                    child: Text(
                      'Cancel',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: AppColors.accent),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  FilledButton(
                    key: const Key('transfer-send'),
                    onPressed: _canSend ? _send : null,
                    child: _sending
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Text('Send'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// One pickable row, styled like the pop-up's own fields (rounded outline, same text size); the chosen
  /// row is highlighted in the brand blue.
  Widget _option(Key key, String label, bool selected, VoidCallback onTap) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: selected ? AppColors.accentBg : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.standard),
          side: BorderSide(color: selected ? AppColors.accent : AppColors.border, width: selected ? 1.5 : 1),
        ),
        child: InkWell(
          key: key,
          customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.standard)),
          onTap: _sending ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: selected ? AppColors.accent : AppColors.textHeading,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (selected) const Icon(Icons.check_circle, color: AppColors.accent, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _picker() {
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final t in widget.targets.members)
        if (q.isEmpty || t.name.toLowerCase().contains(q)) t,
    ];
    final theme = Theme.of(context);
    final hint = _dataTeam
        ? (widget.targets.otherTeamNeedsApproval
              ? 'Your team head approves, then the BD Data Team gives it to the right person'
              : 'Goes to the BD Data Team')
        : 'Pick the BD Data Team, or a teammate (the lead moves to them right away)';
    return [
      Text(hint, style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textBody)),
      const SizedBox(height: AppSpacing.xs),
      TextField(
        key: const Key('transfer-search'),
        controller: _search,
        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search teammate'),
        onChanged: (v) => setState(() => _query = v),
      ),
      const SizedBox(height: AppSpacing.sm),
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 260),
        child: ListView(
          shrinkWrap: true,
          children: [
            if (_hasTeam)
              _option(
                const Key('transfer-team-any'),
                'BD Data Team',
                _dataTeam,
                () => setState(() {
                  _dataTeam = true;
                  _member = null;
                }),
              ),
            for (final t in shown)
              _option(
                Key('transfer-target-${t.id}'),
                t.name,
                !_dataTeam && _member?.id == t.id,
                () => setState(() {
                  _member = t;
                  _dataTeam = false;
                }),
              ),
            if (shown.isEmpty && !_hasTeam)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text(
                  widget.targets.members.isEmpty ? 'No teammates to transfer to.' : 'No teammate matches.',
                  key: const Key('transfer-empty'),
                ),
              ),
          ],
        ),
      ),
    ];
  }
}
