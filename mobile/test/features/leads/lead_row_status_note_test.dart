import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/leads/presentation/widgets/lead_contact_actions.dart';

Future<void> _pump(WidgetTester tester, {String? note}) => tester.pumpWidget(
  ProviderScope(
    child: MaterialApp(
      home: Scaffold(
        body: LeadRowTrailing(
          phone: null,
          chip: const Chip(label: Text('Allocated')),
          statusNote: note,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('the Status picked after the call shows under the status chip', (tester) async {
    await _pump(tester, note: 'Shared details');

    expect(find.text('Allocated'), findsOneWidget);
    expect(find.byKey(const Key('lead-row-status-note')), findsOneWidget);
    expect(find.text('Shared details'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Shared details')).dy, greaterThan(tester.getTopLeft(find.text('Allocated')).dy));
  });

  testWidgets('with no Status picked, the chip stands alone', (tester) async {
    await _pump(tester);

    expect(find.byKey(const Key('lead-row-status-note')), findsNothing);
  });
}
