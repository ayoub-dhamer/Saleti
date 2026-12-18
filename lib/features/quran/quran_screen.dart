import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quran/quran.dart' as quran;
import 'package:saleti/data/surah_pages.dart';
import 'package:saleti/features/quran/bookmarks_screen.dart';
import 'package:saleti/features/quran/dua_notes_screen.dart';
import 'package:saleti/features/quran/khatm_screen.dart';
import 'package:saleti/features/quran/mushaf_page_screen.dart';
import 'package:saleti/features/quran/reminders_screen.dart';
import 'package:saleti/features/quran/surah_goals_screen.dart';
import 'package:saleti/features/quran/surah_list_screen.dart';
import 'package:saleti/utils/khatm_service.dart';
import 'package:saleti/utils/reminder_service.dart';
import 'package:saleti/utils/surah_goal_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Color _primaryGreen = Color(0xFF1FA45B);
const Color _secondaryGreen = Color(0xFF4FC3A1);
const Color _gold = Color(0xFFE0A526);
const LinearGradient _brandGradient = LinearGradient(
  colors: [_primaryGreen, _secondaryGreen],
);

List<BoxShadow> _cardShadows(bool isDark, [Color accent = _primaryGreen]) => [
  BoxShadow(
    color: accent.withValues(alpha: isDark ? 0.12 : 0.09),
    blurRadius: 16,
    spreadRadius: 1,
  ),
  BoxShadow(
    color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
    blurRadius: 12,
    offset: const Offset(0, 6),
  ),
];

class QuranScreen extends StatefulWidget {
  const QuranScreen({super.key});

  // Kept for any external references to QuranScreen.primaryGreen.
  static const Color primaryGreen = _primaryGreen;
  static const Color secondaryGreen = _secondaryGreen;

  @override
  State<QuranScreen> createState() => _QuranScreenState();
}

class _KhatmInfo {
  final double progress;
  final String cycles;
  final int diff; // pages ahead (+) or behind (-)
  const _KhatmInfo({
    required this.progress,
    required this.cycles,
    required this.diff,
  });
}

class _GoalsInfo {
  final int active;
  final int completed;
  final double progress; // across active goals
  const _GoalsInfo({
    required this.active,
    required this.completed,
    required this.progress,
  });
}

class _QuranScreenState extends State<QuranScreen> {
  int? _lastPage;
  int _bookmarks = 0;
  int _duas = 0;
  int _activeReminders = 0;
  _KhatmInfo? _khatm;
  _GoalsInfo? _goals;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  /// Every source is loaded independently, so one failing never blanks the
  /// rest of the screen.
  Future<void> _loadStats() async {
    final prefs = await SharedPreferences.getInstance();
    final lastPage = prefs.getInt('last_read_general');
    final bookmarks = prefs.getStringList('mushaf_bookmarks')?.length ?? 0;
    final duas = prefs.getStringList('dua_notes_v2')?.length ?? 0;

    _KhatmInfo? khatm;
    try {
      final service = KhatmService();
      await service.rolloverIfNeeded();
      final y = await service.getActiveYear();
      if (y != null) {
        final total = y.targetCompletions * 604;
        final done = (y.completedCycles * 604) + y.pagesReadTotal;
        khatm = _KhatmInfo(
          progress: total == 0 ? 0 : (done / total).clamp(0.0, 1.0),
          cycles: '${y.completedCycles}/${y.targetCompletions} cycles',
          diff: done - y.expectedPages(DateTime.now()),
        );
      }
    } catch (e) {
      debugPrint('Khatm stats failed: $e');
    }

    int reminders = 0;
    try {
      final list = await ReminderService.load();
      reminders = list.where((r) => r.enabled && !r.isPassed).length;
    } catch (e) {
      debugPrint('Reminder stats failed: $e');
    }

    _GoalsInfo? goals;
    try {
      final all = await SurahGoalService().getGoals();
      final active = all.where((g) => !g.isCompleted && !g.isExpired).toList();
      final completed = all.where((g) => g.isCompleted).length;
      final target = active.fold<int>(0, (s, g) => s + g.targetCount);
      final done = active.fold<int>(0, (s, g) => s + g.completedCount);
      if (all.isNotEmpty) {
        goals = _GoalsInfo(
          active: active.length,
          completed: completed,
          progress: target == 0 ? 0 : (done / target).clamp(0.0, 1.0),
        );
      }
    } catch (e) {
      debugPrint('Goal stats failed: $e');
    }

    if (!mounted) return;
    setState(() {
      _lastPage = lastPage;
      _bookmarks = bookmarks;
      _duas = duas;
      _activeReminders = reminders;
      _khatm = khatm;
      _goals = goals;
    });
  }

  Future<void> _open(Widget screen) async {
    HapticFeedback.selectionClick();
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    // Reader, plans and lists change while away, so refresh on return.
    if (mounted) _loadStats();
  }

  void _openMushaf() => _open(
    const MushafPageScreen(
      storageKey: 'last_read_general',
      useLastReadPosition: true,
    ),
  );

  String _surahForPage(int page) {
    for (int i = 114; i >= 1; i--) {
      if (page >= (surahStartPages[i] ?? 1)) return quran.getSurahName(i);
    }
    return quran.getSurahName(1);
  }

  String _plural(int n, String one, String many) => n == 1 ? one : many;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // Tiles grow slightly with the system font size so text never clips.
    final textScale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final tileH = 124.0 + (textScale.clamp(1.0, 1.5) - 1.0) * 70;

    final tiles = <_TileData>[
      _TileData(
        icon: Icons.menu_book_rounded,
        title: 'Surah List',
        subtitle: 'All 114 surahs',
        build: SurahListScreen.new,
      ),
      _TileData(
        icon: Icons.bookmark_rounded,
        title: 'Bookmarks',
        subtitle: _bookmarks == 0
            ? 'Saved Mushaf pages'
            : '$_bookmarks saved ${_plural(_bookmarks, 'page', 'pages')}',
        highlight: _bookmarks > 0,
        build: BookmarksScreen.new,
      ),
      _TileData(
        icon: Icons.note_alt_rounded,
        title: 'Du\'a Notes',
        subtitle: _duas == 0
            ? 'Your personal du\'as'
            : '$_duas ${_plural(_duas, 'du\'a', 'du\'as')}',
        highlight: _duas > 0,
        build: DuaNotesScreen.new,
      ),
      _TileData(
        icon: Icons.notifications_active_rounded,
        title: 'Reminders',
        subtitle: _activeReminders == 0
            ? 'Extra prayers, fasts & more'
            : '$_activeReminders active',
        highlight: _activeReminders > 0,
        build: RemindersScreen.new,
      ),
    ];

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Column(
          children: [
            _header(),
            Expanded(
              child: RefreshIndicator(
                color: _primaryGreen,
                onRefresh: _loadStats,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                  children: [
                    _Reveal(index: 0, child: _hero(theme, isDark)),
                    const SizedBox(height: 22),
                    _sectionLabel(theme, 'Plan & Progress'),
                    const SizedBox(height: 12),
                    _Reveal(index: 1, child: _khatmCard(theme, isDark)),
                    const SizedBox(height: 12),
                    _Reveal(index: 2, child: _goalsCard(theme, isDark)),
                    const SizedBox(height: 22),
                    _sectionLabel(theme, 'Library & Tools'),
                    const SizedBox(height: 12),
                    for (int r = 0; r < 2; r++) ...[
                      if (r > 0) const SizedBox(height: 12),
                      SizedBox(
                        height: tileH,
                        child: Row(
                          children: [
                            for (int k = 0; k < 2; k++) ...[
                              if (k > 0) const SizedBox(width: 12),
                              Expanded(
                                child: _Reveal(
                                  index: 3 + r * 2 + k,
                                  child: _MenuCard(
                                    data: tiles[r * 2 + k],
                                    theme: theme,
                                    isDark: isDark,
                                    onTap: () =>
                                        _open(tiles[r * 2 + k].build()),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ───────────────────────── Header ─────────────────────────

  Widget _header() {
    final top = MediaQuery.of(context).padding.top;
    final theme = Theme.of(context);

    Widget circle(double size, double alpha) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: alpha),
      ),
    );

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: _brandGradient,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: _primaryGreen.withValues(alpha: 0.28),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
        child: Stack(
          children: [
            Positioned(right: -30, top: -50, child: circle(140, 0.08)),
            Positioned(left: -24, bottom: -56, child: circle(110, 0.06)),
            Padding(
              padding: EdgeInsets.only(top: top),
              child: Column(
                children: [
                  SizedBox(
                    height: kToolbarHeight,
                    child: Center(
                      child: Text(
                        'Al-Qur\'an',
                        style:
                            (theme.appBarTheme.titleTextStyle ??
                                    theme.textTheme.titleLarge)
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 6, 18, 22),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Read & Explore',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 24,
                                  fontWeight: FontWeight.bold,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: const Text(
                                  'The Holy Qur\'an at your fingertips',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.18),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white30),
                          ),
                          child: const Icon(
                            Icons.auto_stories_rounded,
                            color: Colors.white,
                            size: 22,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 16,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [_primaryGreen, _secondaryGreen],
              ),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            text,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: theme.textTheme.bodyLarge?.color,
            ),
          ),
        ],
      ),
    );
  }

  // ───────────────────────── Hero ─────────────────────────

  Widget _hero(ThemeData theme, bool isDark) {
    final page = _lastPage;
    final hasPage = page != null && page > 0;
    final progress = hasPage ? (page / 604).clamp(0.0, 1.0) : 0.0;
    final surah = hasPage ? _surahForPage(page) : 'Read Mushaf';

    Widget circle(double size, double alpha) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: alpha),
      ),
    );

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: _primaryGreen.withValues(alpha: isDark ? 0.25 : 0.35),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [_primaryGreen, _secondaryGreen],
            ),
          ),
          child: InkWell(
            onTap: _openMushaf,
            child: Semantics(
              button: true,
              label: hasPage
                  ? 'Continue reading $surah, page $page of 604'
                  : 'Start reading the Mushaf',
              excludeSemantics: true,
              child: Stack(
                children: [
                  Positioned(right: -34, top: -44, child: circle(160, 0.09)),
                  Positioned(left: -28, bottom: -54, child: circle(130, 0.07)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 18, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.auto_stories_rounded,
                                color: Colors.white,
                                size: 14,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                hasPage
                                    ? 'Continue where you left off'
                                    : 'Begin your journey',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    surah,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 26,
                                      fontWeight: FontWeight.bold,
                                      height: 1.15,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    hasPage
                                        ? 'Page $page of 604'
                                        : '604-page standard Madani layout',
                                    textDirection: TextDirection.ltr,
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.85,
                                      ),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            _progressRing(progress, hasPage),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(30),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.12),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                hasPage ? 'Continue reading' : 'Start reading',
                                style: const TextStyle(
                                  color: _primaryGreen,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14.5,
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Icon(
                                Icons.arrow_forward_rounded,
                                color: _primaryGreen,
                                size: 19,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _progressRing(double progress, bool hasPage) {
    return SizedBox(
      width: 78,
      height: 78,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: progress),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => Stack(
          alignment: Alignment.center,
          children: [
            SizedBox.expand(
              child: CircularProgressIndicator(
                value: 1,
                strokeWidth: 7,
                color: Colors.white.withValues(alpha: 0.22),
              ),
            ),
            SizedBox.expand(
              child: CircularProgressIndicator(
                value: v,
                strokeWidth: 7,
                strokeCap: StrokeCap.round,
                color: Colors.white,
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  hasPage ? '${(v * 100).round()}%' : '0%',
                  textDirection: TextDirection.ltr,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    height: 1.1,
                  ),
                ),
                Text(
                  'read',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ───────────────────────── Feature cards ─────────────────────────

  Widget _khatmCard(ThemeData theme, bool isDark) {
    final k = _khatm;

    Widget? badge;
    Color accent = _primaryGreen;
    if (k != null) {
      final String text;
      if (k.diff > 0) {
        text = '${k.diff} ahead';
        accent = _primaryGreen;
      } else if (k.diff < 0) {
        text = '${k.diff.abs()} behind';
        accent = Colors.red.shade600;
      } else {
        text = 'On track';
        accent = Colors.indigo.shade600;
      }
      badge = _StatusPill(text: text, color: accent);
    }

    return _FeatureCard(
      icon: Icons.track_changes_rounded,
      title: 'Qur\'an Khatm',
      subtitle: k == null ? 'Create a yearly reading plan' : k.cycles,
      progress: k?.progress,
      badge: badge,
      accent: accent,
      theme: theme,
      isDark: isDark,
      onTap: () => _open(const KhatmScreen()),
    );
  }

  Widget _goalsCard(ThemeData theme, bool isDark) {
    final g = _goals;

    return _FeatureCard(
      icon: Icons.flag_rounded,
      title: 'Surah Goals',
      subtitle: g == null
          ? 'Set a recitation goal for any surah'
          : '${g.active} active  ·  ${g.completed} completed',
      progress: (g != null && g.active > 0) ? g.progress : null,
      badge: (g != null && g.active == 0 && g.completed > 0)
          ? const _StatusPill(text: 'All done', color: _gold)
          : null,
      accent: (g != null && g.active == 0 && g.completed > 0)
          ? _gold
          : _primaryGreen,
      theme: theme,
      isDark: isDark,
      onTap: () => _open(const SurahGoalsScreen()),
    );
  }
}

// ───────────────────────── Building blocks ─────────────────────────

class _TileData {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool highlight;
  final Widget Function() build;

  const _TileData({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.build,
    this.highlight = false,
  });
}

/// Fade + slide-up entrance, staggered by [index].
class _Reveal extends StatelessWidget {
  final int index;
  final Widget child;

  const _Reveal({required this.index, required this.child});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 320 + (index.clamp(0, 7) * 55)),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 14),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String text;
  final Color color;

  const _StatusPill({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}

/// Wide card with a live progress bar.
class _FeatureCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final double? progress;
  final Widget? badge;
  final Color accent;
  final ThemeData theme;
  final bool isDark;
  final VoidCallback onTap;

  const _FeatureCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.theme,
    required this.isDark,
    required this.onTap,
    this.progress,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final muted = theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.6);
    final accent2 = Color.lerp(accent, Colors.white, 0.3)!;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: _cardShadows(isDark, accent),
      ),
      child: Material(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Semantics(
            button: true,
            label: '$title. $subtitle',
            excludeSemantics: true,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 5,
                  child: Container(color: accent),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
                  child: Row(
                    children: [
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [accent, accent2],
                          ),
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.3),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Icon(icon, color: Colors.white, size: 25),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.bold,
                                      color: theme.textTheme.bodyLarge?.color,
                                    ),
                                  ),
                                ),
                                if (badge != null) ...[
                                  const SizedBox(width: 8),
                                  badge!,
                                ],
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.3,
                                color: muted,
                              ),
                            ),
                            if (progress != null) ...[
                              const SizedBox(height: 11),
                              _ProgressBar(
                                progress: progress!,
                                color: accent,
                                color2: accent2,
                                isDark: isDark,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: theme.textTheme.bodyMedium?.color?.withValues(
                          alpha: 0.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProgressBar extends StatelessWidget {
  final double progress;
  final Color color;
  final Color color2;
  final bool isDark;

  const _ProgressBar({
    required this.progress,
    required this.color,
    required this.color2,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: progress),
      duration: const Duration(milliseconds: 800),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => Row(
        children: [
          Expanded(
            child: Container(
              height: 8,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.grey.shade200,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: v,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      gradient: LinearGradient(colors: [color, color2]),
                      boxShadow: v > 0
                          ? [
                              BoxShadow(
                                color: color.withValues(alpha: 0.35),
                                blurRadius: 6,
                                offset: const Offset(0, 2),
                              ),
                            ]
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 36,
            child: Text(
              '${(v * 100).round()}%',
              textAlign: TextAlign.right,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Grid tile: gradient icon, live subtitle, faded watermark icon.
class _MenuCard extends StatelessWidget {
  final _TileData data;
  final ThemeData theme;
  final bool isDark;
  final VoidCallback onTap;

  const _MenuCard({
    required this.data,
    required this.theme,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: _cardShadows(isDark),
      ),
      child: Material(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Semantics(
            button: true,
            label: '${data.title}. ${data.subtitle}',
            excludeSemantics: true,
            child: Stack(
              children: [
                Positioned(
                  right: -14,
                  bottom: -16,
                  child: Icon(
                    data.icon,
                    size: 88,
                    color: _primaryGreen.withValues(
                      alpha: isDark ? 0.07 : 0.06,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              gradient: _brandGradient,
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: [
                                BoxShadow(
                                  color: _primaryGreen.withValues(alpha: 0.3),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Icon(
                              data.icon,
                              color: Colors.white,
                              size: 23,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: _primaryGreen.withValues(alpha: 0.10),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.arrow_forward_rounded,
                              size: 15,
                              color: _primaryGreen,
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        data.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.bold,
                          color: theme.textTheme.bodyLarge?.color,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        data.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: data.highlight
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: data.highlight
                              ? _primaryGreen
                              : theme.textTheme.bodyMedium?.color?.withValues(
                                  alpha: 0.6,
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
