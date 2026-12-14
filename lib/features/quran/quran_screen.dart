import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:saleti/features/quran/dua_notes_screen.dart';
import 'package:saleti/features/quran/khatm_screen.dart';
import 'package:saleti/features/quran/reminders_screen.dart';
import 'package:saleti/features/quran/surah_goals_screen.dart';
import 'package:saleti/features/quran/surah_list_screen.dart';
import 'package:saleti/features/quran/mushaf_page_screen.dart';
import 'package:saleti/features/quran/bookmarks_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Color _primaryGreen = Color(0xFF1FA45B);
const Color _secondaryGreen = Color(0xFF4FC3A1);
const LinearGradient _brandGradient = LinearGradient(
  colors: [_primaryGreen, _secondaryGreen],
);

class QuranScreen extends StatefulWidget {
  const QuranScreen({super.key});

  // Kept for any external references to QuranScreen.primaryGreen.
  static const Color primaryGreen = _primaryGreen;
  static const Color secondaryGreen = _secondaryGreen;

  @override
  State<QuranScreen> createState() => _QuranScreenState();
}

class _QuranScreenState extends State<QuranScreen> {
  static const List<_QuranItem> _items = [
    _QuranItem(
      icon: Icons.menu_book_rounded,
      title: 'Surah List',
      subtitle: 'Browse all 114 surahs',
      routeBuilder: SurahListScreen.new,
    ),
    _QuranItem(
      icon: Icons.bookmark_rounded,
      title: 'Bookmarks',
      subtitle: 'Saved Mushaf pages',
      routeBuilder: BookmarksScreen.new,
    ),
    _QuranItem(
      icon: Icons.track_changes_rounded,
      title: 'Qur\'an Khatm',
      subtitle: 'Yearly plan & progress',
      routeBuilder: KhatmScreen.new,
    ),
    _QuranItem(
      icon: Icons.flag_rounded,
      title: 'Surah Goals',
      subtitle: 'Track surah goals',
      routeBuilder: SurahGoalsScreen.new,
    ),
    _QuranItem(
      icon: Icons.note_alt_rounded,
      title: 'Du\'a Notes',
      subtitle: 'Your personal du\'as',
      routeBuilder: DuaNotesScreen.new,
    ),
    _QuranItem(
      icon: Icons.notifications_active_rounded,
      title: 'Reminders',
      subtitle: 'Extra prayers, fasts & more',
      routeBuilder: RemindersScreen.new,
    ),
  ];

  int? _lastPage;

  @override
  void initState() {
    super.initState();
    _loadLastPage();
  }

  Future<void> _loadLastPage() async {
    final prefs = await SharedPreferences.getInstance();
    final page = prefs.getInt('last_read_general');
    if (!mounted) return;
    setState(() => _lastPage = page);
  }

  Future<void> _open(Widget screen) async {
    HapticFeedback.selectionClick();
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    // The reader saves the last page as it goes, so refresh on return.
    if (mounted) _loadLastPage();
  }

  void _openMushaf() => _open(
    const MushafPageScreen(
      storageKey: 'last_read_general',
      useLastReadPosition: true,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,

      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Column(
          children: [
            _header(),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  const hPad = 16.0;
                  const vPad = 14.0;
                  const gap = 12.0;
                  const labelH = 24.0;
                  const rows = 3;

                  // Space left once padding, label and gaps are taken out.
                  final available = c.maxHeight - vPad * 2 - labelH - gap * 2;
                  final heroH = (available * 0.36).clamp(140.0, 190.0);

                  return Padding(
                    padding: const EdgeInsets.fromLTRB(hPad, vPad, hPad, vPad),
                    child: Column(
                      children: [
                        SizedBox(
                          height: heroH,
                          width: double.infinity,
                          child: _heroCard(theme, isDark),
                        ),
                        const SizedBox(height: gap),
                        SizedBox(
                          height: labelH,
                          child: _sectionLabel(theme, 'Explore'),
                        ),
                        const SizedBox(height: gap),
                        Expanded(
                          child: Column(
                            children: [
                              for (int r = 0; r < rows; r++) ...[
                                if (r > 0) const SizedBox(height: gap),
                                Expanded(
                                  child: Row(
                                    children: [
                                      for (int k = 0; k < 2; k++) ...[
                                        if (k > 0) const SizedBox(width: gap),
                                        Expanded(
                                          child: _MenuCard(
                                            index: r * 2 + k,
                                            icon: _items[r * 2 + k].icon,
                                            title: _items[r * 2 + k].title,
                                            subtitle:
                                                _items[r * 2 + k].subtitle,
                                            theme: theme,
                                            isDark: isDark,
                                            onTap: () => _open(
                                              _items[r * 2 + k].routeBuilder!(),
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
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 🌿 Top header
  /// 🌿 Top header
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
                  // Same height and title style as the old AppBar.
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
                    padding: const EdgeInsets.fromLTRB(22, 6, 18, 24),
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

  /// Hero card: continue reading the Mushaf.
  Widget _heroCard(ThemeData theme, bool isDark) {
    final page = _lastPage;
    final hasPage = page != null && page > 0;
    final progress = hasPage ? (page / 604).clamp(0.0, 1.0) : 0.0;

    Widget circle(double size, double alpha) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: alpha),
      ),
    );

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 14),
          child: child,
        ),
      ),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          boxShadow: [
            BoxShadow(
              color: _primaryGreen.withValues(alpha: isDark ? 0.25 : 0.35),
              blurRadius: 20,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(26),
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
              child: Stack(
                children: [
                  Positioned(right: -30, top: -40, child: circle(150, 0.09)),
                  Positioned(left: -26, bottom: -50, child: circle(120, 0.07)),
                  // FittedBox is a safety net: on a very short screen the
                  // content scales down instead of overflowing.
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 14, 16, 14),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: MediaQuery.of(context).size.width - 32 - 34,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 44,
                                          height: 44,
                                          decoration: BoxDecoration(
                                            color: Colors.white.withValues(
                                              alpha: 0.2,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                            border: Border.all(
                                              color: Colors.white.withValues(
                                                alpha: 0.3,
                                              ),
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.auto_stories_rounded,
                                            color: Colors.white,
                                            size: 24,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              const Text(
                                                'Read Mushaf',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 19,
                                                  fontWeight: FontWeight.bold,
                                                  height: 1.2,
                                                ),
                                              ),
                                              Text(
                                                // 604 pages is the standard
                                                // Madani page count this
                                                // app's layout follows.
                                                '604-page standard Madani layout',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: Colors.white
                                                      .withValues(alpha: 0.8),
                                                  fontSize: 11.5,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 14),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(30),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.12,
                                            ),
                                            blurRadius: 10,
                                            offset: const Offset(0, 4),
                                          ),
                                        ],
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            hasPage
                                                ? 'Continue reading'
                                                : 'Start reading',
                                            style: const TextStyle(
                                              color: _primaryGreen,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          const Icon(
                                            Icons.arrow_forward_rounded,
                                            color: _primaryGreen,
                                            size: 18,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              _progressRing(progress, page, hasPage),
                            ],
                          ),
                        ),
                      ),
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

  Widget _progressRing(double progress, int? page, bool hasPage) {
    return SizedBox(
      width: 84,
      height: 84,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: progress),
        duration: const Duration(milliseconds: 800),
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
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                    height: 1.1,
                  ),
                ),
                Text(
                  hasPage ? 'page $page' : 'new',
                  textDirection: TextDirection.ltr,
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
}

class _QuranItem {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget Function()? routeBuilder;

  const _QuranItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.routeBuilder,
  });
}

/// Grid tile with an entrance animation, theme-aware. It fills the space it
/// is given and switches to a compact layout on short screens.
class _MenuCard extends StatelessWidget {
  final int index;
  final IconData icon;
  final String title;
  final String subtitle;
  final ThemeData theme;
  final bool isDark;
  final VoidCallback onTap;

  const _MenuCard({
    required this.index,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.theme,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 300 + (index.clamp(0, 6) * 50)),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 14),
          child: child,
        ),
      ),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: _primaryGreen.withValues(alpha: isDark ? 0.12 : 0.09),
              blurRadius: 16,
              spreadRadius: 1,
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
              blurRadius: 12,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Material(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: LayoutBuilder(
              builder: (context, c) {
                final compact = c.maxHeight < 112;
                final iconBox = compact ? 38.0 : 46.0;

                return Stack(
                  children: [
                    // faded watermark icon
                    Positioned(
                      right: -14,
                      bottom: -16,
                      child: Icon(
                        icon,
                        size: 88,
                        color: _primaryGreen.withValues(
                          alpha: isDark ? 0.07 : 0.06,
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.all(compact ? 10 : 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: iconBox,
                                height: iconBox,
                                decoration: BoxDecoration(
                                  gradient: _brandGradient,
                                  borderRadius: BorderRadius.circular(14),
                                  boxShadow: [
                                    BoxShadow(
                                      color: _primaryGreen.withValues(
                                        alpha: 0.3,
                                      ),
                                      blurRadius: 10,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: Icon(
                                  icon,
                                  color: Colors.white,
                                  size: compact ? 20 : 24,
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
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 15 : 16,
                              fontWeight: FontWeight.bold,
                              color: theme.textTheme.bodyLarge?.color,
                            ),
                          ),
                          if (!compact) ...[
                            const SizedBox(height: 3),
                            Text(
                              subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.3,
                                color: theme.textTheme.bodyMedium?.color
                                    ?.withValues(alpha: 0.6),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
