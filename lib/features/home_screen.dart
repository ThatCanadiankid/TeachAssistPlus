import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/app_controller.dart';
import '../app/theme.dart';
import '../app/widgets.dart';
import '../ta/grade_math.dart';
import '../ta/models.dart';
import 'assistant/chat_screen.dart';
import 'course_screen.dart';
import 'goal_ui.dart';
import 'history_screens.dart';
import 'login_screen.dart';
import 'settings_screen.dart';
import 'update_ui.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final assistant = app.assistant;
    if (assistant == null) return _scaffold(context, app, null);
    return ListenableBuilder(
      listenable: assistant,
      builder: (context, _) => _scaffold(
        context,
        app,
        assistant.enabled || assistant.downloading
            ? FloatingActionButton.extended(
                heroTag: 'assistant',
                backgroundColor: Palette.coral,
                foregroundColor: Colors.white,
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const AssistantChatScreen())),
                icon: assistant.downloading
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          value: (assistant.downloadPercent ?? 0) / 100,
                          strokeWidth: 2.5,
                          color: Colors.white,
                          backgroundColor: Colors.white24,
                        ),
                      )
                    : const Icon(Icons.auto_awesome_rounded),
                label: Text(assistant.downloading ? '${assistant.downloadPercent ?? 0}%' : 'Ask'),
              )
            : null,
      ),
    );
  }

  Widget _scaffold(BuildContext context, AppController app, Widget? fab) {
    final snap = app.snapshot;
    final text = Theme.of(context).textTheme;
    final colors = AppColors.of(context);

    final groups = _group(snap?.home.courses ?? const [], app.settings.hidePlaceholders);
    final subtitle = [
      if (snap?.home.schoolName != null) snap!.home.schoolName!,
      if (snap?.home.dayCycle != null) snap!.home.dayCycle!,
    ].join(' · ');

    return Scaffold(
      floatingActionButton: fab,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: Palette.coral,
          onRefresh: app.refresh,
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 12, 20, fab == null ? 32 : 96),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Your marks', style: text.headlineMedium),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(subtitle, style: text.bodyMedium?.copyWith(color: colors.muted)),
                        ],
                      ],
                    ),
                  ),
                  _RoundButton(
                    icon: Icons.tune_rounded,
                    tooltip: 'Settings',
                    onTap: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              ..._banners(context, app),
              if (snap == null)
                _EmptyState(refreshing: app.refreshing)
              else ...[
                _AverageCard(courses: groups.current, app: app),
                const SizedBox(height: 26),
                ..._section(context, app, 'This semester', groups.current),
                ..._section(context, app, 'Coming up', groups.upcoming),
                ..._section(context, app, 'Earlier', groups.past),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    app.isDemo
                        ? 'Demo data · not real marks'
                        : 'Updated ${relativeTime(snap.fetchedAt)} · pull to refresh',
                    style: text.bodySmall?.copyWith(color: colors.muted),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _banners(BuildContext context, AppController app) {
    final out = <Widget>[];
    final update = app.availableUpdate;
    if (update != null) {
      out.add(
        _Banner(
          icon: Icons.system_update_rounded,
          message: update.isTestBuild ? 'Test build ${update.build} is ready.' : 'Version ${update.version} is available.',
          action: 'Update',
          onAction: () => openUpdate(context, update),
        ),
      );
    }
    if (app.isDemo) {
      out.add(
        _Banner(
          icon: Icons.visibility_outlined,
          message: "You're looking at the demo.",
          action: 'Log in',
          onAction: () => app.signOut(),
        ),
      );
    }
    if (app.needsLogin) {
      out.add(
        _Banner(
          icon: Icons.lock_clock_outlined,
          message: app.loginMessage ?? 'Log in again to refresh your marks.',
          action: 'Log in',
          onAction: () =>
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LoginScreen(isReauth: true))),
        ),
      );
    } else if (app.refreshError != null) {
      out.add(
        _Banner(icon: Icons.cloud_off_rounded, message: app.refreshError!, action: 'Retry', onAction: app.refresh),
      );
    }
    if (app.refreshing && app.snapshot != null) {
      out.add(
        const Padding(
          padding: EdgeInsets.only(bottom: 14),
          child: LinearProgressIndicator(minHeight: 3, borderRadius: BorderRadius.all(Radius.circular(2))),
        ),
      );
    }
    return [
      for (final w in out) ...[w, if (w is _Banner) const SizedBox(height: 14)],
    ];
  }

  List<Widget> _section(BuildContext context, AppController app, String title, List<Course> courses) {
    if (courses.isEmpty) return const [];
    final text = Theme.of(context).textTheme;
    return [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 12),
        child: Text(title, style: text.titleMedium),
      ),
      for (final c in courses) ...[_CourseCard(course: c, report: app.reportFor(c)), const SizedBox(height: 12)],
      const SizedBox(height: 14),
    ];
  }
}

class _Groups {
  final current = <Course>[];
  final upcoming = <Course>[];
  final past = <Course>[];
}

_Groups _group(List<Course> courses, bool hidePlaceholders) {
  final g = _Groups();
  final today = DateTime.now();
  final day = DateTime(today.year, today.month, today.day);
  for (final c in courses) {
    if (hidePlaceholders && c.isPlaceholder) continue;
    if (c.startDate != null && c.startDate!.isAfter(day)) {
      g.upcoming.add(c);
    } else if (c.endDate != null && c.endDate!.isBefore(day)) {
      g.past.add(c);
    } else {
      g.current.add(c);
    }
  }
  return g;
}

class _AverageCard extends StatelessWidget {
  const _AverageCard({required this.courses, required this.app});
  final List<Course> courses;
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final marks = [for (final c in courses) ?coursePercent(c, app.reportFor(c))];
    final avg = marks.isEmpty ? null : marks.reduce((a, b) => a + b) / marks.length;
    final onStrong = colors.onStrong;
    final goal = app.settings.averageGoal;
    final reached = goal != null && avg != null && avg >= goal;
    // With a goal, the ring fills toward the goal (full = reached, in gold);
    // without one it fills toward 100%.
    final ringPercent = avg == null ? 0.0 : (goal == null ? avg : (avg / goal * 100).clamp(0.0, 100.0));

    return SizedBox(
      height: 168,
      child: SoftCard(
        color: colors.strong,
        padding: EdgeInsets.zero,
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AverageHistoryScreen())),
        child: Stack(
          children: [
            const Positioned.fill(child: Blobs(style: BlobStyle.card, seed: 1)),
            Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'Average this semester',
                                  style: TextStyle(color: onStrong.withValues(alpha: 0.7), fontSize: 13),
                                ),
                                const SizedBox(width: 6),
                                Icon(Icons.show_chart_rounded, size: 16, color: onStrong.withValues(alpha: 0.7)),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              avg == null ? '—' : formatPercent(avg),
                              style: TextStyle(
                                color: onStrong,
                                fontSize: 38,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -1,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              marks.isEmpty
                                  ? 'No marks posted yet'
                                  : goal != null
                                  ? goalCaption(avg, goal)
                                  : 'across ${marks.length} course${marks.length == 1 ? '' : 's'} with marks',
                              style: TextStyle(
                                color: reached ? Palette.goldLight : onStrong.withValues(alpha: 0.7),
                                fontSize: 12,
                                fontWeight: goal != null ? FontWeight.w600 : FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (avg != null)
                        TweenAnimationBuilder<double>(
                          tween: Tween(end: ringPercent),
                          duration: const Duration(milliseconds: 700),
                          curve: Curves.easeOutCubic,
                          builder: (context, p, _) => MarkRing(
                            percent: p,
                            size: 84,
                            trackColor: onStrong.withValues(alpha: 0.15),
                            color: reached ? Palette.gold : Palette.coral,
                            child: reached
                                ? const Icon(Icons.emoji_events_rounded, color: Palette.gold, size: 30)
                                : Text(
                                    'L${levelForPercent(avg)}',
                                    style: TextStyle(color: onStrong, fontWeight: FontWeight.w700, fontSize: 13),
                                  ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({required this.course, required this.report});
  final Course course;
  final CourseReport? report;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final percent = coursePercent(course, report);
    final label = MarkLabel.of(percent: percent, taText: course.currentMarkText ?? report?.reportedMarkText);
    final details = [
      course.baseCode,
      if (course.block != null) course.block!,
      if (course.room != null) 'Rm ${course.room}',
    ].join(' · ');

    return SoftCard(
      padding: const EdgeInsets.all(14),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CourseScreen(course: course))),
      child: Row(
        children: [
          SubjectTile(code: course.code),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  course.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
                const SizedBox(height: 4),
                Text(details, style: TextStyle(color: colors.muted, fontSize: 12.5)),
                if (course.midtermMark != null || course.finalMark != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    course.finalMark != null
                        ? 'Final ${course.finalMark!.round()}%'
                        : 'Midterm ${course.midtermMark!.round()}%',
                    style: TextStyle(color: colors.muted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (label != null)
            MarkPill(
              label: label.text,
              percent: label.isLevel ? 85 : percent,
              gold: switch (AppScope.of(context).courseGoal(course)) {
                final goal? => percent != null && percent >= goal,
                null => false,
              },
            )
          else
            Tooltip(
              message: 'Your teacher hasn\'t made this mark visible',
              child: Icon(Icons.visibility_off_outlined, color: colors.muted, size: 20),
            ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.message, this.action, this.onAction});
  final IconData icon;
  final String message;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
    decoration: BoxDecoration(color: Palette.coral.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
    child: Row(
      children: [
        Icon(icon, color: Palette.coral, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(message, style: const TextStyle(fontSize: 13))),
        if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
      ],
    ),
  );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.onTap, this.tooltip});
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip ?? '',
    child: SoftCard(padding: const EdgeInsets.all(12), radius: 16, onTap: onTap, child: Icon(icon, size: 22)),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.refreshing});
  final bool refreshing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 80),
    child: Center(
      child: refreshing
          ? const Column(children: [CircularProgressIndicator(), SizedBox(height: 16), Text('Fetching your marks…')])
          : const Text('No marks yet. Pull down to refresh.'),
    ),
  );
}
