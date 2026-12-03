/// Root widget: theme, and which screen to show for the current auth state.
library;

import 'package:material_ui/material_ui.dart';

import '../features/home_screen.dart';
import '../features/login_screen.dart';
import '../features/onboarding_screen.dart';
import '../features/update_ui.dart';
import 'app_controller.dart';
import 'theme.dart';

/// Makes the [AppController] available to every screen.
class AppScope extends InheritedNotifier<AppController> {
  const AppScope({super.key, required AppController controller, required super.child})
      : super(notifier: controller);

  static AppController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Read without subscribing to changes (for callbacks).
  static AppController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

class TeachAssistPlusApp extends StatelessWidget {
  const TeachAssistPlusApp({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => MaterialApp(
          title: 'Teach Assist Plus',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: controller.themeMode,
          // Cross-fade between splash, setup, login and the app (setup ends
          // with a coral sweep that fades into the course list).
          home: AnimatedSwitcher(
            duration: const Duration(milliseconds: 550),
            switchInCurve: Curves.easeOut,
            child: switch ((controller.auth, controller.needsOnboarding)) {
              (AuthState.loading, _) => const _Splash(key: ValueKey('splash')),
              (_, true) => const OnboardingScreen(key: ValueKey('setup')),
              (AuthState.signedOut, false) => const LoginScreen(key: ValueKey('login')),
              (AuthState.signedIn, false) => const UpdatePrompts(key: ValueKey('home'), child: HomeScreen()),
            },
          ),
        ),
      ),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(child: AppLogo(size: 72)),
      );
}

class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 56});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Palette.coral,
          borderRadius: BorderRadius.circular(size * 0.3),
          boxShadow: [
            BoxShadow(color: Palette.coral.withValues(alpha: 0.35), blurRadius: 18, offset: const Offset(0, 8)),
          ],
        ),
        alignment: Alignment.center,
        child: Text(
          'TA+',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: size * 0.34,
            letterSpacing: -0.5,
          ),
        ),
      );
}
