import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../router/back_navigation.dart';
import '../router/route_paths.dart';
import '../theme/app_colors.dart';

/// Height of every screen's top bar — matches the Allocations header.
const double kBrandAppBarHeight = 64;

/// The brand-gradient decoration used behind every top bar (and the
/// Allocations header, which has its own layout): the panel's
/// `--gradient-brand`, top-left to bottom-right, with a soft shadow.
const BoxDecoration brandHeaderDecoration = BoxDecoration(
  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: AppColors.gradientBrand),
  boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 6, offset: Offset(0, 2))],
);

/// The four bottom-bar tabs' root screens. They have no back arrow — going back from one leaves the app.
const Set<String> _tabRootPaths = {RoutePaths.app, RoutePaths.leads, RoutePaths.customers, RoutePaths.menu};

/// A top bar with the brand-gradient background — every screen's top bar
/// goes through this, so the whole app reads as one product. White title
/// and icons come from `AppTheme`'s `appBarTheme`, so they apply here and
/// to any plain `AppBar` alike; this only adds the gradient and the
/// shared height.
///
/// It also owns the back behaviour of every screen inside the app (anything under `/app/` that is not
/// one of the four tab roots): the arrow and the phone's back key both go back one screen, or to Home
/// when there is no earlier screen to return to. That happens when the app is reopened or restored
/// straight onto a screen such as Notifications — Flutter then still draws an arrow, but popping does
/// nothing and the back key closes the whole app.
PreferredSizeWidget brandAppBar({
  Key? key,
  Widget? title,
  List<Widget>? actions,
  Widget? leading,
  PreferredSizeWidget? bottom,
  bool automaticallyImplyLeading = true,
}) {
  return _BrandAppBar(
    key: key,
    title: title,
    actions: actions,
    leading: leading,
    bottom: bottom,
    automaticallyImplyLeading: automaticallyImplyLeading,
  );
}

class _BrandAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _BrandAppBar({super.key, this.title, this.actions, this.leading, this.bottom, required this.automaticallyImplyLeading});

  final Widget? title;
  final List<Widget>? actions;
  final Widget? leading;
  final PreferredSizeWidget? bottom;
  final bool automaticallyImplyLeading;

  @override
  Size get preferredSize => Size.fromHeight(kBrandAppBarHeight + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    final handlesBack = router != null && leading == null && automaticallyImplyLeading && _isInnerScreen(context);

    final bar = AppBar(
      title: title,
      actions: actions,
      leading: handlesBack ? BackButton(onPressed: () => _goBack(router)) : leading,
      bottom: bottom,
      automaticallyImplyLeading: automaticallyImplyLeading,
      toolbarHeight: kBrandAppBarHeight,
      flexibleSpace: const DecoratedBox(decoration: brandHeaderDecoration, child: SizedBox.expand()),
    );
    if (!handlesBack) return bar;

    // Takes over the phone's back key for this screen so it matches the arrow.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBack(router);
      },
      child: bar,
    );
  }

  /// True for a screen inside the app that is not a tab root.
  ///
  /// `GoRouterState.of(context)` is not reliable for this: for a screen that sits on top of another one
  /// (or that the app was restored onto) it can still report the screen underneath, e.g. "/app" for the
  /// Number page, which left that page with no working back arrow or back key. So the location the router
  /// is actually showing is used as well, and a screen counts as inner when either says so.
  static bool _isInnerScreen(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router == null) return false; // Not built by the router (e.g. a dialog or a test): leave Flutter's default alone.
    bool inner(String path) => path.startsWith('${RoutePaths.app}/') && !_tabRootPaths.contains(path);
    try {
      if (inner(GoRouterState.of(context).uri.path)) return true;
    } catch (_) {
      // No state for this context: fall through to the router's own location.
    }
    final current = ModalRoute.of(context)?.isCurrent ?? true;
    return current && inner(router.routerDelegate.currentConfiguration.uri.path);
  }

  static void _goBack(GoRouter router) => goBackOrHome(router);
}
