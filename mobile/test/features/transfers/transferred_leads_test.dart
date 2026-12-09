import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/transfers/data/transfer_api.dart';
import 'package:mobile/features/transfers/presentation/screens/transfer_screens.dart';

TransferRequestRow _row(String id, String status, {DateTime? at}) =>
    TransferRequestRow(id: id, leadName: 'Lead $id', status: status, at: at);

void main() {
  test('an approved lead leaves the open requests and is counted as transferred', () {
    final home = TransferHome(
      outgoing: [_row('a', 'pending'), _row('b', 'awaiting_accept'), _row('c', 'approved'), _row('d', 'rejected')],
      sentOut: [_row('e', 'sent_out'), _row('c', 'sent_out')],
      incoming: [_row('f', 'awaiting_accept')],
    );

    expect(home.openRequestCount, 3);
    expect(home.openOutgoing.map((r) => r.id), ['a', 'b']);
    expect(home.transferred.map((r) => r.id), ['e', 'c']);
  });

  test('the date range keeps both end days and rows without a date', () {
    final rows = [
      _row('in', 'sent_out', at: DateTime(2026, 12, 8, 23, 30)),
      _row('start', 'sent_out', at: DateTime(2026, 12, 7, 0, 5)),
      _row('before', 'sent_out', at: DateTime(2026, 12, 6, 23, 59)),
      _row('after', 'sent_out', at: DateTime(2026, 12, 9)),
      _row('nodate', 'sent_out'),
    ];

    final kept = transferredInRange(rows, DateTimeRange(start: DateTime(2026, 12, 7), end: DateTime(2026, 12, 8)));

    expect(kept.map((r) => r.id), ['in', 'start', 'nodate']);
    expect(transferredInRange(rows, null), rows);
  });
}
