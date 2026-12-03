import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app.dart';
import '../app/app_controller.dart';
import '../app/theme.dart';
import '../app/widgets.dart';
import '../data/stats.dart';
import 'goal_ui.dart';
import 'login_screen.dart';

enum _Step { welcome, privacy, login, theme, notifications, permissions, goal, done }

/// First-run setup: welcome, privacy, log in, theme, notifications, goal,
/// permissions, then "You're all set" with a transition into the app.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, this.initialStep = 0});

  /// For previews/tests: start on a later page.
  final int initialStep;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> with TickerProviderStateMixin {
  late final PageController _pages = PageController(initialPage: widget.initialStep);
  late int _index = widget.initialStep;
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );

  List<_Step> _steps(AppController app) => [
        _Step.welcome,
        _Step.privacy,
        _Step.login,
        _Step.theme,
        _Step.notifications,
        // Only for people who said yes to notifications.
        if (!app.isDemo && app.settings.notifyNewMarks && app.passwordRemembered) _Step.permissions,
        _Step.goal,
        _Step.done,
      ];

  @override
  void dispose() {
    _pages.dispose();
    _reveal.dispose();
    super.dispose();
  }

  void _go(int delta) {
    final steps = _steps(AppScope.read(context));
    final next = (_index + delta).clamp(0, steps.length - 1);
    setState(() => _index = next);
    _pages.animateToPage(next, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
  }

  Future<void> _finish() async {
    await _reveal.forward();
    if (mounted) await AppScope.read(context).completeOnboarding();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final colors = AppColors.of(context);
    final steps = _steps(app);
    final index = _index.clamp(0, steps.length - 1);
    final step = steps[index];
    final showChrome = step != _Step.welcome && step != _Step.done;

    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            child: Column(
              children: [
                AnimatedOpacity(
                  opacity: showChrome ? 1 : 0,
                  duration: const Duration(milliseconds: 250),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 20, 0),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Back',
                          onPressed: showChrome ? () => _go(-1) : null,
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(end: index / (steps.length - 1)),
                              duration: const Duration(milliseconds: 380),
                              builder: (_, v, _) =>
                                  LinearProgressIndicator(value: v, minHeight: 6, backgroundColor: colors.track),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: PageView(
                    controller: _pages,
                    physics: const NeverScrollableScrollPhysics(),
                    clipBehavior: Clip.none,
                    children: [
                      for (final s in steps) _page(s, app),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // The coral circle that sweeps over the screen at the end.
          IgnorePointer(
            child: AnimatedBuilder(
              animation: _reveal,
              builder: (context, _) => _reveal.value == 0
                  ? const SizedBox.shrink()
                  : CustomPaint(
                      size: Size.infinite,
                      painter: _RevealPainter(Curves.easeInCubic.transform(_reveal.value)),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _page(_Step step, AppController app) => switch (step) {
        _Step.welcome => _WelcomePage(onNext: () => _go(1), returning: app.previousUsername != null),
        _Step.privacy => _PrivacyPage(onNext: () => _go(1)),
        _Step.login => _LoginPage(onNext: () => _go(1)),
        _Step.theme => _ThemePage(onNext: () => _go(1)),
        _Step.notifications => _NotificationsPage(onNext: () => _go(1)),
        _Step.goal => _GoalPage(onNext: () => _go(1)),
        _Step.permissions => _PermissionsPage(onNext: () => _go(1)),
        _Step.done => _DonePage(onFinish: _finish),
      };
}

// ---------------------------------------------------------------------------
// Page scaffolding
// ---------------------------------------------------------------------------

/// Icon in a soft circle, title, text, content, and buttons pinned at the
/// bottom.
class _StepPage extends StatelessWidget {
  const _StepPage({
    required this.icon,
    required this.title,
    this.body,
    this.content,
    required this.actions,
  });

  final IconData icon;
  final String title;
  final String? body;
  final Widget? content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 20),
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(color: colors.softFill, borderRadius: BorderRadius.circular(22)),
                    child: Icon(icon, color: Palette.coral, size: 30),
                  ),
                  const SizedBox(height: 22),
                  Text(title, style: text.headlineSmall),
                  if (body != null) ...[
                    const SizedBox(height: 10),
                    Text(body!, style: text.bodyMedium?.copyWith(color: colors.muted)),
                  ],
                  if (content != null) ...[
                    const SizedBox(height: 24),
                    content!,
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          for (final (i, a) in actions.indexed) ...[if (i > 0) const SizedBox(height: 4), a],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Pages
// ---------------------------------------------------------------------------

class _WelcomePage extends StatelessWidget {
  const _WelcomePage({required this.onNext, required this.returning});
  final VoidCallback onNext;
  final bool returning;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        const Positioned(top: -80, left: 0, right: 0, height: 420, child: Blobs(style: BlobStyle.header)),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(flex: 3),
              const Align(alignment: Alignment.centerLeft, child: AppLogo(size: 72)),
              const SizedBox(height: 28),
              Text('Welcome to\nTeach Assist Plus', style: text.headlineMedium),
              const SizedBox(height: 12),
              Text(
                'Your TeachAssist marks in a cleaner, smarter app. Let\'s get you set up; '
                'it only takes a minute.',
                style: text.bodyLarge?.copyWith(color: colors.muted, height: 1.45),
              ),
              if (returning) ...[
                const SizedBox(height: 18),
                const LoginNotice(
                  'The app has a new setup. Please log in again; your mark history has been kept.',
                ),
              ],
              const Spacer(flex: 4),
              FilledButton(onPressed: onNext, child: const Text('Get started')),
            ],
          ),
        ),
      ],
    );
  }
}

class _PrivacyPage extends StatelessWidget {
  const _PrivacyPage({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return _StepPage(
      icon: Icons.shield_outlined,
      title: 'Your data stays yours',
      content: Column(
        children: [
          const _Point(Icons.cloud_off_rounded, 'No servers',
              'The app talks straight to TeachAssist. It also asks GitHub if there\'s a new version; nothing about you is sent.'),
          const _Point(Icons.lock_outline_rounded, 'Encrypted on your phone',
              'Your password is only saved if you choose "Remember me", encrypted with a key that never leaves this phone.'),
          const _Point(Icons.block_rounded, 'No ads, no tracking', 'No analytics, no ads, nothing sold.'),
          _Point(
            Icons.code_rounded,
            'Free and open source',
            'MIT licensed. Anyone can read exactly what the app does.',
            action: TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 36)),
              onPressed: () => launchUrl(
                Uri.parse('https://github.com/ThatCanadiankid/TeachAssistPlus'),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('View the code on GitHub'),
            ),
          ),
          const _Point(Icons.info_outline_rounded, 'Unofficial',
              'Made by students. Not affiliated with YRDSB or the TeachAssist Foundation.'),
        ],
      ),
      actions: [FilledButton(onPressed: onNext, child: const Text('Sounds good'))],
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.icon, this.title, this.text, {this.action});
  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Palette.coral, size: 22),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(text, style: TextStyle(color: colors.muted, fontSize: 13, height: 1.4)),
                ?action,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LoginPage extends StatelessWidget {
  const _LoginPage({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (app.auth == AuthState.signedIn) {
      return _StepPage(
        icon: Icons.verified_user_outlined,
        title: app.isDemo ? 'Using the demo' : 'You\'re logged in',
        body: app.isDemo
            ? 'You\'re trying the app with made-up marks. You can log in with your real account any time.'
            : 'Logged in as ${app.savedUsername}.',
        actions: [
          FilledButton(onPressed: onNext, child: const Text('Continue')),
          TextButton(onPressed: app.signOut, child: const Text('Use a different account')),
        ],
      );
    }
    return _StepPage(
      icon: Icons.login_rounded,
      title: 'Log in to TeachAssist',
      body: 'Use your YRDSB TeachAssist student number and password.',
      content: LoginForm(onSuccess: onNext, onDemo: onNext),
      actions: const [],
    );
  }
}

class _ThemePage extends StatelessWidget {
  const _ThemePage({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final current = app.settings.themeMode;
    void pick(String mode) => app.updateSettings(app.settings.copyWith(themeMode: mode));
    return _StepPage(
      icon: Icons.palette_outlined,
      title: 'Pick a look',
      body: 'You can change this later in Settings.',
      content: Row(
        children: [
          for (final (i, (mode, label)) in const [('system', 'System'), ('light', 'Light'), ('dark', 'Dark')].indexed) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(child: _ThemeOption(mode: mode, label: label, selected: current == mode, onTap: () => pick(mode))),
          ],
        ],
      ),
      actions: [FilledButton(onPressed: onNext, child: const Text('Continue'))],
    );
  }
}

class _ThemeOption extends StatelessWidget {
  const _ThemeOption({required this.mode, required this.label, required this.selected, required this.onTap});
  final String mode;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Widget mini(Color bg, Color card, Color ink) => Container(
          color: bg,
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(height: 6, width: 36, decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(3))),
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(8)),
                  alignment: Alignment.bottomRight,
                  padding: const EdgeInsets.all(6),
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: const BoxDecoration(color: Palette.coral, shape: BoxShape.circle),
                  ),
                ),
              ),
            ],
          ),
        );
    final light = mini(Palette.paper, Colors.white, Palette.charcoal);
    final dark = mini(Palette.nightBg, Palette.nightCard, const Color(0xFFF3E7E0));
    final preview = switch (mode) {
      'light' => light,
      'dark' => dark,
      _ => Row(children: [
          Expanded(child: ClipRect(child: Align(alignment: Alignment.centerLeft, widthFactor: 1, child: light))),
          Expanded(child: ClipRect(child: Align(alignment: Alignment.centerRight, widthFactor: 1, child: dark))),
        ]),
    };
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: 130,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: selected ? Palette.coral : AppColors.of(context).track, width: selected ? 3 : 1.5),
            ),
            child: ClipRRect(borderRadius: BorderRadius.circular(15), child: preview),
          ),
          const SizedBox(height: 10),
          Text(label, style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
        ],
      ),
    );
  }
}

class _NotificationsPage extends StatelessWidget {
  const _NotificationsPage({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    Future<void> choose(bool on) async {
      await app.updateSettings(app.settings.copyWith(notifyNewMarks: on));
      onNext();
    }

    if (app.isDemo) {
      return _StepPage(
        icon: Icons.notifications_none_rounded,
        title: 'Notifications',
        body: 'The demo has no real marks, so there\'s nothing to notify you about. '
            'Log in with your account to get new-mark alerts.',
        actions: [FilledButton(onPressed: onNext, child: const Text('Continue'))],
      );
    }
    if (!app.passwordRemembered) {
      return _StepPage(
        icon: Icons.notifications_off_outlined,
        title: 'Notifications need "Remember me"',
        body: 'To check for new marks while the app is closed, it has to log in by itself, and that needs '
            '"Remember me". You turned it off, so notifications are off. To change that, log in again '
            'with "Remember me" on.',
        actions: [FilledButton(onPressed: () => choose(false), child: const Text('Continue'))],
      );
    }
    return _StepPage(
      icon: Icons.notifications_active_outlined,
      title: 'Know when new marks arrive?',
      body: 'Every 30 minutes during the day (7 AM to 11 PM), the app quietly checks your course list on '
          'TeachAssist and lets you know when a mark changes.',
      actions: [
        FilledButton(onPressed: () => choose(true), child: const Text('Yes, notify me')),
        TextButton(onPressed: () => choose(false), child: const Text('No thanks')),
      ],
    );
  }
}

class _GoalPage extends StatefulWidget {
  const _GoalPage({required this.onNext});
  final VoidCallback onNext;

  @override
  State<_GoalPage> createState() => _GoalPageState();
}

class _GoalPageState extends State<_GoalPage> {
  double? _goal;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final snap = app.snapshot;
    final current = snap == null ? null : semesterAverage(snap, at: DateTime.now());
    final goal = _goal ?? app.settings.averageGoal ?? 85;
    final colors = AppColors.of(context);
    return _StepPage(
      icon: Icons.flag_outlined,
      title: 'Got an average goal?',
      body: 'Set a target for your semester average and the app will show how close you are. '
          'You can also set goals for single courses later.',
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GoalPicker(value: goal, onChanged: (v) => setState(() => _goal = v)),
          if (current != null) ...[
            const SizedBox(height: 16),
            GoalTrack(current: current, goal: goal),
            const SizedBox(height: 6),
            Text('You\'re at ${formatPercent(current)}. ${goalCaption(current, goal)}',
                style: TextStyle(color: colors.muted, fontSize: 12.5)),
          ],
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () async {
            await app.setAverageGoal(goal);
            widget.onNext();
          },
          child: const Text('Set my goal'),
        ),
        TextButton(
          onPressed: () async {
            await app.setAverageGoal(null);
            widget.onNext();
          },
          child: const Text('No goal for now'),
        ),
      ],
    );
  }
}

class _PermissionsPage extends StatefulWidget {
  const _PermissionsPage({required this.onNext});
  final VoidCallback onNext;

  @override
  State<_PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<_PermissionsPage> with WidgetsBindingObserver {
  bool _notifications = false;
  bool _background = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Coming back from Android's dialogs or settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final system = AppScope.read(context).system;
    final n = await system.notificationsAllowed();
    final b = await system.backgroundUnrestricted();
    if (mounted) {
      setState(() {
        _notifications = n;
        _background = b;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final system = AppScope.of(context).system;
    final colors = AppColors.of(context);
    final allDone = _notifications && _background;
    return _StepPage(
      icon: Icons.verified_outlined,
      title: 'Two quick permissions',
      body: 'So notifications can actually reach you.',
      content: Column(
        children: [
          _PermissionRow(
            icon: Icons.notifications_active_outlined,
            title: 'Show notifications',
            text: 'Lets the app tell you about new marks.',
            granted: _notifications,
            onAllow: () async {
              await system.requestNotifications();
              await _check();
            },
          ),
          const SizedBox(height: 12),
          _PermissionRow(
            icon: Icons.battery_charging_full_rounded,
            title: 'Check in the background',
            text: 'Android delays background checks for apps you don\'t open often, sometimes until you next '
                'open them. Allowing this keeps the 30-minute checks on time. It uses very little battery.',
            granted: _background,
            onAllow: system.requestBackgroundUnrestricted,
          ),
          const SizedBox(height: 14),
          Text(
            'Some phones (Samsung, Xiaomi, OnePlus...) have their own extra battery saver. If notifications '
            'still arrive late, look for Teach Assist Plus under Battery in your phone\'s settings and set '
            'it to "Unrestricted".',
            style: TextStyle(color: colors.muted, fontSize: 12),
          ),
        ],
      ),
      actions: [
        FilledButton(onPressed: widget.onNext, child: Text(allDone ? 'Continue' : 'Continue anyway')),
      ],
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.title,
    required this.text,
    required this.granted,
    required this.onAllow,
  });

  final IconData icon;
  final String title;
  final String text;
  final bool granted;
  final VoidCallback onAllow;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SoftCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Palette.coral),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(text, style: TextStyle(color: colors.muted, fontSize: 12.5, height: 1.4)),
                const SizedBox(height: 10),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: granted
                      ? const Row(
                          key: ValueKey('ok'),
                          children: [
                            Icon(Icons.check_circle_rounded, color: Palette.success, size: 20),
                            SizedBox(width: 6),
                            Text('Allowed', style: TextStyle(color: Palette.success, fontWeight: FontWeight.w700)),
                          ],
                        )
                      : FilledButton(
                          key: const ValueKey('ask'),
                          style: FilledButton.styleFrom(minimumSize: const Size(110, 42)),
                          onPressed: onAllow,
                          child: const Text('Allow'),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DonePage extends StatefulWidget {
  const _DonePage({required this.onFinish});
  final Future<void> Function() onFinish;

  @override
  State<_DonePage> createState() => _DonePageState();
}

class _DonePageState extends State<_DonePage> with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..forward();
  bool _leaving = false;

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final colors = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final s = app.settings;
    final chips = [
      switch (s.themeMode) { 'light' => 'Light theme', 'dark' => 'Dark theme', _ => 'System theme' },
      app.isDemo ? 'Demo account' : (s.notifyNewMarks && app.passwordRemembered ? 'Notifications on' : 'Notifications off'),
      if (s.averageGoal != null) 'Goal ${formatPercent(s.averageGoal!).replaceAll('.0%', '%')}',
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Spacer(flex: 3),
          Center(
            child: SizedBox(
              width: 220,
              height: 220,
              child: AnimatedBuilder(
                animation: _anim,
                builder: (context, _) => CustomPaint(
                  painter: _CelebrationPainter(_anim.value, colors.strong),
                  child: Center(
                    child: Transform.scale(
                      scale: Curves.elasticOut.transform(((_anim.value - 0.05) / 0.6).clamp(0.0, 1.0)),
                      child: Container(
                        width: 110,
                        height: 110,
                        decoration: BoxDecoration(
                          color: Palette.coral,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(color: Palette.coral.withValues(alpha: 0.35), blurRadius: 30, offset: const Offset(0, 12)),
                          ],
                        ),
                        child: Opacity(
                          opacity: ((_anim.value - 0.3) / 0.3).clamp(0.0, 1.0),
                          child: const Icon(Icons.check_rounded, color: Colors.white, size: 64),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),
          Text('You\'re all set!', textAlign: TextAlign.center, style: text.headlineMedium),
          const SizedBox(height: 10),
          Text(
            app.snapshot == null && !app.isDemo
                ? 'Your marks are loading. They\'ll be ready in a moment.'
                : 'Your marks are ready.',
            textAlign: TextAlign.center,
            style: text.bodyLarge?.copyWith(color: colors.muted),
          ),
          const SizedBox(height: 18),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in chips)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(color: colors.softFill, borderRadius: BorderRadius.circular(12)),
                  child: Text(c, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
          const Spacer(flex: 4),
          FilledButton(
            onPressed: _leaving
                ? null
                : () async {
                    setState(() => _leaving = true);
                    await widget.onFinish();
                  },
            child: const Text('Show me my marks'),
          ),
        ],
      ),
    );
  }
}

/// Dots bursting outward around the check mark.
class _CelebrationPainter extends CustomPainter {
  _CelebrationPainter(this.t, this.dark);
  final double t;
  final Color dark;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final p = Curves.easeOutCubic.transform(((t - 0.15) / 0.85).clamp(0.0, 1.0));
    if (p == 0) return;
    const count = 14;
    final palette = [Palette.coral, Palette.coralSoft, dark, Palette.peach];
    for (var i = 0; i < count; i++) {
      final angle = i / count * math.pi * 2 + (i.isEven ? 0.12 : -0.08);
      final dist = 62 + p * (i.isEven ? 44 : 34);
      final r = (i % 3 == 0 ? 6.0 : 4.0) * (1 - p * 0.35);
      final paint = Paint()..color = palette[i % palette.length].withValues(alpha: 1 - p * 0.5);
      canvas.drawCircle(c + Offset(math.cos(angle), math.sin(angle)) * dist, r, paint);
    }
  }

  @override
  bool shouldRepaint(_CelebrationPainter old) => old.t != t;
}

/// A coral circle growing from the bottom of the screen to cover it.
class _RevealPainter extends CustomPainter {
  _RevealPainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final origin = Offset(size.width / 2, size.height - 60);
    final maxR = math.sqrt(size.width * size.width + size.height * size.height);
    canvas.drawCircle(origin, maxR * t, Paint()..color = Palette.coral);
  }

  @override
  bool shouldRepaint(_RevealPainter old) => old.t != t;
}
