import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'route_paths.dart';

/// Back one screen, or to Home when this screen is the only one on the stack.
///
/// A screen can be the only one on the stack: Android may clear the app from memory while the member is in
/// another app (the phone's call screen after tapping Call, a share sheet, ...), and the app then reopens
/// straight onto the screen they were on, with nothing underneath. A plain `pop()` has nowhere to go there
/// (the arrow does nothing) and the phone's back key closes the whole app.
void goBackOrHome(GoRouter router) {
  if (router.canPop()) {
    router.pop();
  } else {
    router.go(RoutePaths.app);
  }
}

/// [goBackOrHome] for a screen's own back arrow. Outside the router (a screen shown on its own, in a test)
/// it falls back to an ordinary back.
void goBackFrom(BuildContext context) {
  final router = GoRouter.maybeOf(context);
  if (router == null) {
    Navigator.maybePop(context);
  } else {
    goBackOrHome(router);
  }
}

/// Makes the phone's back key on this screen behave like its back arrow ([goBackOrHome]) instead of closing
/// the app when there is nothing underneath. Wrap a screen that draws its own back arrow; screens built with
/// `brandAppBar` already get this.
class BackOrHomeScope extends StatelessWidget {
  const BackOrHomeScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router == null) return child;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) goBackOrHome(router);
      },
      child: child,
    );
  }
}
