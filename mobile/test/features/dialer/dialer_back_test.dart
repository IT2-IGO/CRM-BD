import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/utils/external_url_launcher.dart';
import 'package:mobile/features/dialer/presentation/providers/dialer_providers.dart';
import 'package:mobile/features/dialer/presentation/providers/native_dialer_providers.dart';
import 'package:mobile/features/dialer/presentation/screens/dialer_screen.dart';
import 'package:mobile/features/sim/presentation/providers/sim_providers.dart';

import '../sim/sim_fakes.dart';
import 'fake_native_dialer_service.dart';

class _Launcher implements ExternalUrlLauncher {
  @override
  Future<bool> launch(Uri uri) async => true;
}

/// The dialer's own back arrow and the phone's back key. The dialer can be the ONLY screen: Android may
/// clear the app from memory while the member is in the phone's call screen, and the app then reopens
/// straight onto the dialer. Back must then go Home instead of doing nothing / closing the app.
void main() {
  Future<GoRouter> pumpAt(WidgetTester tester, String initial) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        nativeDialerServiceProvider.overrideWithValue(FakeNativeDialerService()),
        dialerUrlLauncherProvider.overrideWithValue(_Launcher()),
        simPlatformSourceProvider.overrideWithValue(FakeSimPlatformSource()),
        simSelectionStorageProvider.overrideWithValue(FakeSimSelectionStorage()),
      ],
    );
    addTearDown(container.dispose);

    final router = GoRouter(
      initialLocation: initial,
      routes: [
        GoRoute(
          path: '/app',
          builder: (_, _) => const Scaffold(body: Text('Home body')),
        ),
        GoRoute(path: '/app/dialer', builder: (_, _) => const DialerScreen()),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  String path(GoRouter router) => router.routeInformationProvider.value.uri.path;

  testWidgets('the dialer as the only screen: the arrow goes Home', (tester) async {
    final router = await pumpAt(tester, '/app/dialer');

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(path(router), '/app');
    expect(find.text('Home body'), findsOneWidget);
  });

  testWidgets('the dialer as the only screen: the phone back key goes Home instead of leaving the app', (tester) async {
    final router = await pumpAt(tester, '/app/dialer');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(path(router), '/app');
    expect(find.text('Home body'), findsOneWidget);
  });

  testWidgets('the dialer opened from Home: the arrow goes back to Home', (tester) async {
    final router = await pumpAt(tester, '/app');
    unawaited(router.push('/app/dialer'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(find.text('Home body'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back), findsNothing);
  });

  testWidgets('the dialer opened from Home: the phone back key goes back to Home', (tester) async {
    final router = await pumpAt(tester, '/app');
    unawaited(router.push('/app/dialer'));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Home body'), findsOneWidget);
  });
}
