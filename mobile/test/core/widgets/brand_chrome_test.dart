import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/core/theme/app_theme.dart';
import 'package:mobile/core/widgets/widgets.dart';

Widget _app({required Widget home}) => MaterialApp(theme: AppTheme.light, home: home);

void main() {
  group('AppBottomNavBar', () {
    Future<List<AppNavTab>> pumpBar(WidgetTester tester, {AppNavTab current = AppNavTab.home}) async {
      final tapped = <AppNavTab>[];
      await tester.pumpWidget(
        _app(
          home: Scaffold(
            bottomNavigationBar: AppBottomNavBar(currentTab: current, onSelect: tapped.add),
            floatingActionButton: AppCallFab(onPressed: () {}),
            floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
          ),
        ),
      );
      return tapped;
    }

    testWidgets('lays out without overflow and shows all four tabs', (tester) async {
      // An overflow would be reported as a test exception.
      await pumpBar(tester);

      for (final label in ['Home', 'Allocations', 'Customers', 'Menu']) {
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('the bar is brand blue', (tester) async {
      await pumpBar(tester);

      final bar = tester.widget<BottomAppBar>(find.byType(BottomAppBar));
      expect(bar.color, AppColors.accent);
    });

    testWidgets('the selected tab is full white, the others soft white', (tester) async {
      await pumpBar(tester, current: AppNavTab.allocations);

      Color? colorOf(String label) => tester.widget<Text>(find.text(label)).style?.color;
      expect(colorOf('Allocations'), Colors.white);
      expect(colorOf('Home'), Colors.white.withValues(alpha: 0.7));
    });

    testWidgets('tapping a tab reports it', (tester) async {
      final tapped = await pumpBar(tester);

      await tester.tap(find.text('Customers'));
      await tester.tap(find.text('Menu'));

      expect(tapped, [AppNavTab.customers, AppNavTab.menu]);
    });

    testWidgets('the call button is white with a blue phone, so it stands out on the blue bar', (tester) async {
      await pumpBar(tester);

      final fab = tester.widget<FloatingActionButton>(find.byType(FloatingActionButton));
      expect(fab.backgroundColor, Colors.white);
      expect(fab.foregroundColor, AppColors.accent);
    });
  });

  group('brandAppBar', () {
    testWidgets('paints the brand gradient and shows a white title and icons', (tester) async {
      await tester.pumpWidget(
        _app(
          home: Scaffold(
            appBar: brandAppBar(
              title: const Text('Reports'),
              actions: [IconButton(icon: const Icon(Icons.search), onPressed: () {})],
            ),
          ),
        ),
      );

      final decorated = tester.widgetList<DecoratedBox>(find.descendant(of: find.byType(AppBar), matching: find.byType(DecoratedBox)));
      final gradient = decorated
          .map((d) => d.decoration)
          .whereType<BoxDecoration>()
          .map((d) => d.gradient)
          .whereType<LinearGradient>()
          .single;
      expect(gradient.colors, AppColors.gradientBrand);

      expect(tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight, kBrandAppBarHeight);
      expect(DefaultTextStyle.of(tester.element(find.text('Reports'))).style.color, Colors.white);
      expect(IconTheme.of(tester.element(find.byIcon(Icons.search))).color, Colors.white);
    });

    group('back behaviour inside the app', () {
      Widget screen(String name) => Scaffold(
        appBar: brandAppBar(title: Text(name)),
        body: Text('$name body'),
      );

      GoRouter routerAt(String initial) => GoRouter(
        initialLocation: initial,
        routes: [
          GoRoute(path: '/app', builder: (_, _) => screen('Home')),
          GoRoute(path: '/app/menu', builder: (_, _) => screen('Menu')),
          GoRoute(path: '/app/notifications', builder: (_, _) => screen('Notifications')),
        ],
      );

      Future<GoRouter> pumpAt(WidgetTester tester, String initial) async {
        final router = routerAt(initial);
        await tester.pumpWidget(MaterialApp.router(theme: AppTheme.light, routerConfig: router));
        await tester.pumpAndSettle();
        return router;
      }

      testWidgets('a screen opened with nothing under it still has a working arrow that goes Home', (tester) async {
        // The restored-onto-Notifications case: a single page on the stack.
        final router = await pumpAt(tester, '/app/notifications');

        expect(find.byType(BackButton), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(router.routeInformationProvider.value.uri.path, '/app');
        expect(find.text('Home body'), findsOneWidget);
      });

      testWidgets('the phone back key on that screen goes Home instead of leaving the app', (tester) async {
        final router = await pumpAt(tester, '/app/notifications');

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(router.routeInformationProvider.value.uri.path, '/app');
        expect(find.text('Home body'), findsOneWidget);
      });

      testWidgets('a pushed screen goes back to the screen it came from', (tester) async {
        final router = await pumpAt(tester, '/app/menu');
        unawaited(router.push('/app/notifications'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(find.text('Menu body'), findsOneWidget);
      });

      testWidgets('a pushed screen also goes back with the phone back key', (tester) async {
        final router = await pumpAt(tester, '/app/menu');
        unawaited(router.push('/app/notifications'));
        await tester.pumpAndSettle();

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(find.text('Menu body'), findsOneWidget);
      });

      testWidgets('a tab root has no arrow and the back key is left to the system', (tester) async {
        await pumpAt(tester, '/app/menu');

        expect(find.byType(BackButton), findsNothing);
        // Nothing to go back to: the key is not handled, so the system would close the app.
        expect(await tester.binding.handlePopRoute(), isFalse);
      });

      testWidgets('an explicit leading widget is never replaced', (tester) async {
        final router = GoRouter(
          initialLocation: '/app/notifications',
          routes: [
            GoRoute(
              path: '/app/notifications',
              builder: (_, _) => Scaffold(
                appBar: brandAppBar(
                  title: const Text('Custom'),
                  leading: const Icon(Icons.close, key: Key('custom-leading')),
                ),
              ),
            ),
          ],
        );
        await tester.pumpWidget(MaterialApp.router(theme: AppTheme.light, routerConfig: router));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('custom-leading')), findsOneWidget);
        expect(find.byType(BackButton), findsNothing);
      });
    });

    testWidgets('a plain AppBar in the theme is still white-on-blue', (tester) async {
      await tester.pumpWidget(
        _app(
          home: Scaffold(appBar: AppBar(title: const Text('Plain'))),
        ),
      );

      final theme = AppTheme.light.appBarTheme;
      expect(theme.backgroundColor, AppColors.accent);
      expect(theme.foregroundColor, Colors.white);
    });
  });
}
