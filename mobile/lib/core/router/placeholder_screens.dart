import 'package:flutter/material.dart';

import '../constants/app_constants.dart';

/// Shown while auth/workspace state is being resolved (session restore,
/// membership loading) — real content lives in the feature screens.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // The logo's own background colour, so no box shows around the picture.
    return Scaffold(
      backgroundColor: const Color(0xFFFCFCFF),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/App Logo/Sales CRM Growth Logo.png',
              key: const Key('splash-logo'),
              width: 240,
              height: 240,
              semanticLabel: AppConstants.appName,
              errorBuilder: (_, _, _) => Text(AppConstants.appName, style: Theme.of(context).textTheme.headlineMedium),
            ),
            const SizedBox(height: 16),
            const CircularProgressIndicator(),
          ],
        ),
      ),
    );
  }
}
