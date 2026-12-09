import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/transfers/data/transfer_api.dart';
import 'package:mobile/features/transfers/presentation/providers/transfer_providers.dart';
import 'package:mobile/features/transfers/presentation/widgets/transfer_requests_card.dart';
import 'package:mobile/features/transfers/presentation/widgets/transfer_sheet.dart';

class _FakeApi implements TransferApi {
  _FakeApi({this.home_ = const TransferHome(), this.requestError});

  TransferHome home_;
  final String? requestError;
  final calls = <String>[];

  @override
  Future<TransferTargets> targets() async => _targets;

  @override
  Future<TransferSendResult> request({
    required String leadId,
    String? toMemberId,
    bool otherTeam = false,
    String? toTeamId,
    String? reason,
  }) async {
    calls.add('request $leadId ${toMemberId ?? ''} ${otherTeam ? 'team ${toTeamId ?? 'any'} ' : ''}${reason ?? ''}'.trim());
    if (requestError != null) throw TransferApiException(requestError!);
    return const TransferSendResult(status: 'pending');
  }

  @override
  Future<TransferHome> home() async => home_;

  @override
  Future<void> accept(String requestId, {required bool accept}) async {
    calls.add('accept $requestId $accept');
    home_ = const TransferHome();
  }

  @override
  Future<void> cancel(String requestId) async {
    calls.add('cancel $requestId');
    home_ = const TransferHome();
  }

  @override
  Future<void> decide(String requestId, {required bool approve, String? note}) async {
    calls.add('decide $requestId $approve ${note ?? ''}');
    home_ = const TransferHome();
  }
}

const _targets = TransferTargets(
  canRequest: true,
  canMoveDirectly: true,
  canSendToOtherTeam: true,
  otherTeamNeedsApproval: true,
  members: [
    TransferTarget(id: 'm1', name: 'Asha'),
    TransferTarget(id: 'm2', name: 'Ravi'),
  ],
  teams: [TransferTarget(id: 't1', name: 'Team Delta')],
);

void main() {
  Future<String?> openSheet(WidgetTester tester, _FakeApi api) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showModalBottomSheet<String>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => TransferSheet(api: api, leadId: 'L1', leadName: 'Suguna', targets: _targets),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('sheet: search, pick, send shows the waiting message', (tester) async {
    final api = _FakeApi();
    await openSheet(tester, api);

    expect(tester.widget<FilledButton>(find.byKey(const Key('transfer-send'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('transfer-search')), 'rav');
    await tester.pump();
    expect(find.text('Asha'), findsNothing);
    await tester.tap(find.byKey(const Key('transfer-target-m2')));
    await tester.enterText(find.byKey(const Key('transfer-reason')), 'wrong area');
    await tester.pump();
    await tester.tap(find.byKey(const Key('transfer-send')));
    await tester.pumpAndSettle();

    expect(api.calls, ['request L1 m2 wrong area']);
    expect(find.byKey(const Key('transfer-sheet')), findsNothing);
  });

  testWidgets('sheet: a server refusal is shown as written and the sheet stays', (tester) async {
    final api = _FakeApi(requestError: 'This lead already has an open transfer.');
    await openSheet(tester, api);
    await tester.tap(find.byKey(const Key('transfer-target-m1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('transfer-send')));
    await tester.pumpAndSettle();

    expect(find.text('This lead already has an open transfer.'), findsOneWidget);
    expect(find.byKey(const Key('transfer-sheet')), findsOneWidget);
  });

  Future<void> pumpCard(WidgetTester tester, _FakeApi api) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [transferApiProvider.overrideWithValue(api)],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: TransferRequestsCard())),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('card: hidden when there is nothing', (tester) async {
    await pumpCard(tester, _FakeApi());
    expect(find.byKey(const Key('transfer-requests-card')), findsNothing);
  });

  testWidgets('card: incoming shows a badge and Accept calls the server then reloads', (tester) async {
    final api = _FakeApi(
      home_: const TransferHome(
        awaitingMe: 1,
        incoming: [TransferRequestRow(id: 'r1', leadName: 'Suguna', status: 'awaiting_accept', fromName: 'Ravi')],
      ),
    );
    await pumpCard(tester, api);
    expect(find.byKey(const Key('transfer-badge')), findsOneWidget);

    await tester.tap(find.byKey(const Key('transfer-accept-r1')));
    await tester.pumpAndSettle();

    expect(api.calls, ['accept r1 true']);
    expect(find.byKey(const Key('transfer-requests-card')), findsNothing);
  });

  testWidgets('card: outgoing shows a status chip and Withdraw cancels', (tester) async {
    final api = _FakeApi(
      home_: const TransferHome(
        outgoing: [TransferRequestRow(id: 'r2', leadName: 'Kumar', status: 'awaiting_accept', toName: 'Asha')],
      ),
    );
    await pumpCard(tester, api);
    expect(find.byKey(const Key('transfer-status-awaiting_accept')), findsOneWidget);

    await tester.tap(find.byKey(const Key('transfer-withdraw-r2')));
    await tester.pumpAndSettle();
    expect(api.calls, ['cancel r2']);
  });

  testWidgets('card: a head rejects with a note', (tester) async {
    final api = _FakeApi(
      home_: const TransferHome(
        approvals: [TransferRequestRow(id: 'r3', leadName: 'Meena', status: 'pending', fromName: 'A', toName: 'B')],
      ),
    );
    await pumpCard(tester, api);
    await tester.tap(find.byKey(const Key('transfer-reject-r3')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('transfer-reject-note')), 'not now');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Reject'));
    await tester.pumpAndSettle();
    expect(api.calls, ['decide r3 false not now']);
  });

  testWidgets('sheet: another team needs a reason of 3+ characters, then goes to the head', (tester) async {
    final api = _FakeApi();
    await openSheet(tester, api);
    await tester.tap(find.byKey(const Key('transfer-team-any')));
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byKey(const Key('transfer-send'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('transfer-reason')), 'ab');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byKey(const Key('transfer-send'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('transfer-reason')), 'not my area');
    await tester.pump();
    await tester.tap(find.byKey(const Key('transfer-send')));
    await tester.pumpAndSettle();
    expect(api.calls, ['request L1  team any not my area']);
  });

  test('parsers read the new shapes', () {
    final t = parseTargets({
      'can_move_directly': true,
      'can_send_to_other_team': true,
      'other_team_needs_approval': true,
      'members': [
        {'member_id': 'a', 'name': 'Asha'},
        {'name': 'no id'},
      ],
      'teams': [
        {'team_head_id': 'h', 'name': 'Delta'},
      ],
    });
    expect(t.allowed, isTrue);
    expect(t.members.map((e) => e.id), ['a']);
    expect(t.teams.single.id, 'h');
    final h = parseHome({
      'awaiting_me': 2,
      'received': [
        {'id': 'x', 'lead_name': 'L', 'from_name': 'F', 'lead_phone': '123'},
      ],
      'sent_out': [
        {'id': 'y', 'lead_name': 'M', 'status': 'approved'},
      ],
      'approvals': [
        {'id': 'z', 'kind': 'cross_team', 'lead_name': 'N', 'to_team_name': 'Delta'},
      ],
    });
    expect(h.awaitingMe, 2);
    expect(h.received.single.fromName, 'F');
    expect(h.sentOut, hasLength(1));
    expect(h.approvals.single.toTeamName, 'Delta');
    expect(const TransferHome().isEmpty, isTrue);
  });
}
