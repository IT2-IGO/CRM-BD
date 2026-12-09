import 'package:supabase_flutter/supabase_flutter.dart';

/// A teammate (same team) or another team's head a lead can be sent to.
class TransferTarget {
  const TransferTarget({required this.id, required this.name});

  /// `member_id` for a teammate, `team_head_id` for a team.
  final String id;
  final String name;
}

/// What the member may do from the call pop-up (the server decides; the app only shows it).
class TransferTargets {
  const TransferTargets({
    required this.canRequest,
    required this.canMoveDirectly,
    required this.canSendToOtherTeam,
    required this.otherTeamNeedsApproval,
    required this.members,
    required this.teams,
  });

  final bool canRequest;
  final bool canMoveDirectly;
  final bool canSendToOtherTeam;
  final bool otherTeamNeedsApproval;

  /// Teammates of my team: the lead moves to them straight away.
  final List<TransferTarget> members;

  /// Other teams: the lead goes to the data team after approval.
  final List<TransferTarget> teams;

  bool get allowed => canRequest || canMoveDirectly || canSendToOtherTeam;
}

/// One transfer request as the Home card lists it.
class TransferRequestRow {
  const TransferRequestRow({
    required this.id,
    required this.leadName,
    required this.status,
    this.kind,
    this.fromName,
    this.toName,
    this.toTeamName,
    this.reason,
    this.leadPhone,
    this.at,
  });

  final String id;
  final String leadName;
  final String status;
  final String? kind;
  final String? fromName;
  final String? toName;
  final String? toTeamName;
  final String? reason;
  final String? leadPhone;

  /// When the request was decided / created, when the server says (used for the date filter).
  final DateTime? at;
}

class TransferHome {
  const TransferHome({
    this.awaitingMe = 0,
    this.received = const [],
    this.incoming = const [],
    this.outgoing = const [],
    this.sentOut = const [],
    this.approvals = const [],
  });

  final int awaitingMe;

  /// Leads a teammate moved straight to me in the last 3 days (information only).
  final List<TransferRequestRow> received;

  /// Old requests still waiting for me to accept.
  final List<TransferRequestRow> incoming;
  final List<TransferRequestRow> outgoing;

  /// My out-of-team requests approved in the last 3 days.
  final List<TransferRequestRow> sentOut;
  final List<TransferRequestRow> approvals;

  /// Leads that have left me: approved by the data team (or moved straight to a teammate). They are counted
  /// as transferred and no longer listed as requests.
  List<TransferRequestRow> get transferred {
    final seen = <String>{};
    return [
      for (final r in [...sentOut, ...outgoing.where((r) => r.status == 'approved')])
        if (seen.add(r.id)) r,
    ];
  }

  /// Requests still open: mine waiting on someone, ones waiting for my answer, and ones for me to approve.
  List<TransferRequestRow> get openOutgoing => [
    for (final r in outgoing)
      if (!_closed(r.status)) r,
  ];

  int get openRequestCount => openOutgoing.length + incoming.length + approvals.length;

  static bool _closed(String status) => const {'approved', 'sent_out', 'rejected', 'declined', 'cancelled'}.contains(status);

  /// The card is hidden when there is nothing to show.
  bool get isEmpty => awaitingMe == 0 && received.isEmpty && incoming.isEmpty && outgoing.isEmpty && sentOut.isEmpty && approvals.isEmpty;
}

/// The outcome of sending a request: `approved` (moved / sent to the data team) or `pending` (team head to approve).
class TransferSendResult {
  const TransferSendResult({required this.status});

  final String status;
  bool get approved => status == 'approved';
}

/// The server's own explanation of a refusal; shown to the member exactly as written.
class TransferApiException implements Exception {
  const TransferApiException(this.message, [this.status]);

  final String message;
  final int? status;

  @override
  String toString() => message;
}

abstract class TransferApi {
  Future<TransferTargets> targets();

  /// A teammate ([toMemberId]) or another team ([otherTeam], optionally [toTeamId]).
  Future<TransferSendResult> request({
    required String leadId,
    String? toMemberId,
    bool otherTeam = false,
    String? toTeamId,
    String? reason,
  });

  Future<TransferHome> home();

  Future<void> accept(String requestId, {required bool accept});

  Future<void> cancel(String requestId);

  Future<void> decide(String requestId, {required bool approve, String? note});
}

/// The `app-transfers` Supabase Edge Function. The signed-in session's JWT goes with every call.
class SupabaseTransferApi implements TransferApi {
  SupabaseTransferApi(this._client);

  final SupabaseClient _client;

  static const _function = 'app-transfers';

  Future<Map<String, Object?>> _invoke(Map<String, Object?> body) async {
    try {
      final response = await _client.functions.invoke(_function, body: body);
      final data = response.data;
      if (data is Map) {
        final error = data['error'];
        if (error != null) throw TransferApiException(_text(error) ?? 'Something went wrong. Please try again.');
        return Map<String, Object?>.from(data);
      }
      return const {};
    } on FunctionException catch (e) {
      throw TransferApiException(_errorText(e.details) ?? 'Something went wrong. Please try again.', e.status);
    }
  }

  static String? _text(Object? v) {
    if (v is String && v.trim().isNotEmpty) return v;
    if (v is Map) return _text(v['message']) ?? _text(v['error']);
    return null;
  }

  static String? _errorText(Object? details) {
    if (details is Map) return _text(details['error']) ?? _text(details['message']);
    return _text(details);
  }

  @override
  Future<TransferTargets> targets() async => parseTargets(await _invoke({'action': 'targets'}));

  @override
  Future<TransferSendResult> request({
    required String leadId,
    String? toMemberId,
    bool otherTeam = false,
    String? toTeamId,
    String? reason,
  }) async {
    final trimmed = reason?.trim();
    final data = await _invoke({
      'action': 'request',
      'lead_id': leadId,
      'to_member_id': ?toMemberId,
      if (otherTeam) 'other_team': true,
      'to_team_id': ?toTeamId,
      if (trimmed != null && trimmed.isNotEmpty) 'reason': trimmed,
    });
    return TransferSendResult(status: _text(data['status']) ?? _text(data['result']) ?? 'approved');
  }

  @override
  Future<TransferHome> home() async => parseHome(await _invoke({'action': 'home'}));

  @override
  Future<void> accept(String requestId, {required bool accept}) async {
    await _invoke({'action': 'accept', 'request_id': requestId, 'accept': accept});
  }

  @override
  Future<void> cancel(String requestId) async {
    await _invoke({'action': 'cancel', 'request_id': requestId});
  }

  @override
  Future<void> decide(String requestId, {required bool approve, String? note}) async {
    final trimmed = note?.trim();
    await _invoke({
      'action': 'decide',
      'request_id': requestId,
      'approve': approve,
      if (trimmed != null && trimmed.isNotEmpty) 'note': trimmed,
    });
  }
}

String? _str(Object? v) {
  if (v is String && v.trim().isNotEmpty) return v;
  return null;
}

String? _firstStr(Map m, List<String> keys) {
  for (final k in keys) {
    final s = _str(m[k]);
    if (s != null) return s;
  }
  return null;
}

List<TransferTarget> _targetList(Object? raw, List<String> idKeys) {
  final list = <TransferTarget>[];
  if (raw is List) {
    for (final row in raw) {
      if (row is! Map) continue;
      final id = _firstStr(row, idKeys);
      if (id == null) continue;
      list.add(TransferTarget(id: id, name: _firstStr(row, const ['name', 'full_name', 'display_name']) ?? 'Teammate'));
    }
  }
  return list;
}

/// Reads the `targets` reply: `members`, `teams` and the permission flags.
TransferTargets parseTargets(Map<String, Object?> data) {
  final direct = data['can_move_directly'] == true;
  final other = data['can_send_to_other_team'] == true;
  return TransferTargets(
    // Older replies only had can_request.
    canRequest: data['can_request'] == true || direct || other,
    canMoveDirectly: direct,
    canSendToOtherTeam: other,
    otherTeamNeedsApproval: data['other_team_needs_approval'] == true,
    members: _targetList(data['members'] ?? data['targets'], const ['member_id', 'id', 'user_id']),
    teams: _targetList(data['teams'], const ['team_head_id', 'id']),
  );
}

TransferRequestRow? _row(Object? v) {
  if (v is! Map) return null;
  final id = _firstStr(v, const ['request_id', 'id']);
  if (id == null) return null;
  return TransferRequestRow(
    id: id,
    leadName: _firstStr(v, const ['lead_name']) ?? 'Lead',
    status: _firstStr(v, const ['status']) ?? 'pending',
    kind: _firstStr(v, const ['kind']),
    fromName: _firstStr(v, const ['from_name']),
    toName: _firstStr(v, const ['to_name']),
    toTeamName: _firstStr(v, const ['to_team_name']),
    reason: _firstStr(v, const ['reason']),
    leadPhone: _firstStr(v, const ['lead_phone']),
    at: DateTime.tryParse(_firstStr(v, const ['decided_at', 'approved_at', 'updated_at', 'created_at']) ?? '')?.toLocal(),
  );
}

List<TransferRequestRow> _rows(Object? v) => [
  if (v is List)
    for (final r in v) ?_row(r),
];

TransferHome parseHome(Map<String, Object?> data) {
  final awaiting = data['awaiting_me'];
  return TransferHome(
    awaitingMe: awaiting is num ? awaiting.toInt() : 0,
    received: _rows(data['received']),
    incoming: _rows(data['incoming']),
    outgoing: _rows(data['outgoing']),
    sentOut: _rows(data['sent_out']),
    approvals: _rows(data['approvals']),
  );
}
