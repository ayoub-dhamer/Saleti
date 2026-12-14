import 'package:flutter/material.dart';

import 'package:flutter/services.dart';

import 'package:quran/quran.dart' as quran;

import 'package:saleti/data/footer_list.dart';

import 'package:saleti/data/surah_pages.dart';

import 'package:saleti/features/quran/khatm_screen.dart';

import 'package:saleti/features/quran/surah_goals_screen.dart';

import 'package:saleti/utils/khatm_service.dart';

import 'package:saleti/utils/surah_goal_service.dart';

import 'package:saleti/widgets/icon_action.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:saleti/utils/mushaf_data_service.dart';

import 'package:saleti/features/quran/mushaf_text_page.dart';

import 'dart:math' as math;

import 'package:saleti/utils/mushaf_color_settings.dart';

class MushafPageScreen extends StatefulWidget {
  final int startPage;

  final int? endPage;

  final ReadingMode readingMode;

  final SurahGoal? surahGoal;

  final String storageKey;

  final bool useLastReadPosition;

  const MushafPageScreen({
    super.key,

    this.startPage = 1,

    this.endPage,

    this.readingMode = ReadingMode.free,

    this.storageKey = 'last_read_general',

    this.surahGoal,

    this.useLastReadPosition = false,
  });

  @override
  State<MushafPageScreen> createState() => _MushafPageScreenState();
}

class _MushafPageScreenState extends State<MushafPageScreen>
    with WidgetsBindingObserver {
  PageController? _pageController;

  int _currentPage = 1;

  Set<int> _bookmarkedPages = {};

  bool _isLectureMode = false;

  bool _isLastPage = false;

  bool _isPageSettled = true;

  KhatmYear? _khatmYear;

  static const Color primaryGreen = Color(0xFF1FA45B);

  static const Color secondaryGreen = Color(0xFF4FC3A1);

  static const LinearGradient _brandGradient = LinearGradient(
    colors: [primaryGreen, secondaryGreen],
  );

  int get _firstPage {
    if (widget.readingMode == ReadingMode.free) {
      return 1;
    }

    if (widget.readingMode == ReadingMode.khatm) {
      return _sessionStartPage;
    }

    return widget.startPage;
  }

  int get _lastPage {
    if (widget.readingMode == ReadingMode.free ||
        widget.readingMode == ReadingMode.pointer) {
      return 604;
    }

    return widget.endPage ?? 604;
  }

  int get _pageCount => _lastPage - _firstPage + 1;

  int _sessionStartPage = 1;

  int _sessionEndPage = 1;

  // FIXED (bug #7): tracks how far Khatm progress has actually been

  // persisted into KhatmService so far *this session*, separately from

  // _sessionStartPage (which must stay fixed — it anchors _firstPage and

  // the PageView's index mapping for the whole life of this screen).

  // Advances every time _checkpointKhatmProgress succeeds, so a periodic

  // checkpoint, a pause, and the final pop-time flush never re-count the

  // same pages twice.

  int _lastCheckpointedPage = 1;

  bool _isCheckpointing = false;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    WakelockPlus.enable();

    _initPage();

    _loadBookmarks();

    _initPageController();

    if (widget.readingMode == ReadingMode.khatm) {
      _loadKhatmYear();
    }

    MushafDataService().load().then((_) {
      if (mounted) setState(() {});
    });

    MushafDataService().addListener(_onMushafDataChanged); //  ADD
  }

  // FIXED (bug #7): previously, Khatm progress for the whole session was

  // only ever written to KhatmService from the back-button's PopScope

  // handler — a process kill, a swipe-away from recents, or a crash while

  // reading discarded the entire session's progress even though

  // _saveLastPage had already correctly remembered which page to resume

  // from. AppLifecycleState.paused fires reliably before Android is free

  // to kill the process (unlike a plain dispose(), which isn't guaranteed

  // to run at all), so flushing here — in addition to the periodic

  // checkpoint in onPageChanged below — shrinks the at-risk window from

  // "the whole session" to "at most a few pages".

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _checkpointKhatmProgress();
    }
  }

  void _onMushafDataChanged() {
    // ADD

    if (mounted) setState(() {});
  }

  Future<void> _loadKhatmYear() async {
    final year = await KhatmService().getActiveYear();

    if (mounted) setState(() => _khatmYear = year);
  }

  int? get _khatmPaceDiff {
    final year = _khatmYear;

    if (year == null) return null;

    final today = DateTime.now();

    final daysElapsed = today.isBefore(year.startDate)
        ? 0
        : today.difference(year.startDate).inDays + 1;

    final expectedPages = (daysElapsed * year.pagesPerDay).clamp(
      0,

      604 * year.targetCompletions,
    );

    // FIXED (bug #7): was _calculatePagesRead(_sessionStartPage, _currentPage).

    // Now that progress checkpoints periodically into year.pagesReadTotal

    // (read live below, since KhatmService mutates the same cached Hive

    // object this screen already holds), counting from _sessionStartPage

    // again here would double-count whatever's already been checkpointed.

    // _lastCheckpointedPage tracks exactly what's left to add on top.

    final pagesReadThisSession = _calculatePagesRead(
      _lastCheckpointedPage,

      _currentPage,
    );

    final liveActualPages =
        (year.completedCycles * 604) +
        year.pagesReadTotal +
        pagesReadThisSession;

    return liveActualPages - expectedPages;
  }

  Future<void> _initPageController() async {
    if (widget.readingMode != ReadingMode.goal) {
      final int initialPage;

      if (widget.readingMode == ReadingMode.khatm ||
          widget.useLastReadPosition) {
        initialPage = await _loadLastPage();
      } else {
        initialPage = widget.startPage;
      }

      _currentPage = initialPage;

      _sessionStartPage = initialPage;

      _sessionEndPage = initialPage;

      _lastCheckpointedPage = initialPage;

      final initialIndex = initialPage - _firstPage;

      _pageController = PageController(initialPage: initialIndex);

      _isLastPage =
          widget.readingMode == ReadingMode.khatm && _currentPage == 604;
    } else {
      final initialIndex = widget.readingMode == ReadingMode.free
          ? widget.startPage - 1
          : 0;

      _pageController = PageController(initialPage: initialIndex);

      _currentPage = _firstPage + initialIndex;
    }

    _pageController!.addListener(_handleScrollSettleCheck);

    setState(() {});
  }

  void _handleScrollSettleCheck() {
    final controller = _pageController;

    if (controller == null || !controller.hasClients) return;

    final rawPage = controller.page;

    if (rawPage == null) return;

    final settled = (rawPage - rawPage.roundToDouble()).abs() < 0.001;

    if (settled != _isPageSettled) {
      setState(() => _isPageSettled = settled);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    MushafDataService().removeListener(_onMushafDataChanged); //  ADD
    WakelockPlus.disable();

    if (_isLectureMode) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }

    _pageController?.removeListener(_handleScrollSettleCheck);

    _pageController?.dispose();

    super.dispose();
  }

  Future<void> _initPage() async {
    final initialPage = await _loadLastPage();

    _sessionStartPage = initialPage;

    _sessionEndPage = initialPage;

    _lastCheckpointedPage = initialPage;

    setState(() {});
  }

  void _toggleLectureMode(bool enable) {
    HapticFeedback.lightImpact();

    setState(() => _isLectureMode = enable);

    if (enable) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  Future<bool> _confirm({
    required IconData icon,
    required String title,
    required String message,
    String confirmLabel = 'Yes',
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final t = Theme.of(dialogContext);
        return AlertDialog(
          backgroundColor: t.cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          icon: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: primaryGreen.withValues(alpha: 0.12),
            ),
            child: Icon(icon, color: primaryGreen, size: 28),
          ),
          title: Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: t.textTheme.bodyLarge?.color,
            ),
          ),
          content: Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              height: 1.4,
              color: t.textTheme.bodyMedium?.color?.withValues(alpha: 0.7),
            ),
          ),
          actionsAlignment: MainAxisAlignment.center,
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(
                confirmLabel,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );
    return ok == true;
  }

  Future<void> _loadBookmarks() async {
    final prefs = await SharedPreferences.getInstance();

    final list = prefs.getStringList('mushaf_bookmarks') ?? [];

    final pages = <int>{};

    for (final item in list) {
      final parts = item.split('|');

      if (parts.length == 3) {
        final page = int.tryParse(parts[0]);

        if (page != null) pages.add(page);
      }
    }

    setState(() => _bookmarkedPages = pages);
  }

  Future<void> _saveLastPage(int page) async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setInt(widget.storageKey, page);
  }

  Future<int> _loadLastPage({int? overridePage}) async {
    final prefs = await SharedPreferences.getInstance();

    if (overridePage != null) return overridePage;

    return prefs.getInt(widget.storageKey) ?? widget.startPage;
  }

  Future<void> _toggleBookmark(int page) async {
    final prefs = await SharedPreferences.getInstance();

    final list = prefs.getStringList('mushaf_bookmarks') ?? [];

    final existsIndex = list.indexWhere(
      (e) => e.split('|')[0] == page.toString(),
    );

    if (existsIndex >= 0) {
      list.removeAt(existsIndex);
    } else {
      final now = DateTime.now();

      final dateTime =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

      final surahName = _getSurahNameFromPage(page);

      list.add('$page|$surahName|$dateTime');
    }

    await prefs.setStringList('mushaf_bookmarks', list);

    await _loadBookmarks();
  }

  String _getSurahNameFromPage(int page) {
    for (int i = 114; i >= 1; i--) {
      final start = surahStartPages[i] ?? 1;

      if (page >= start) return quran.getSurahName(i);
    }

    return 'Unknown Surah';
  }

  Future<void> _goToFirstPage() async {
    if (widget.readingMode != ReadingMode.khatm) return;

    // FIXED (bug #7): was _calculatePagesRead(_sessionStartPage,

    // _sessionEndPage + 1) — logging the whole session from its start

    // again here, ignoring anything periodic/pause checkpoints had

    // already flushed via _lastCheckpointedPage, would double-count them.

    await _checkpointKhatmProgress(upToPage: _sessionEndPage + 1);

    _sessionStartPage = 1;

    _sessionEndPage = 1;

    _lastCheckpointedPage = 1;

    await _saveLastPage(1);

    _pageController?.jumpToPage(0);

    setState(() {
      _currentPage = 1;

      _isLastPage = false;
    });
  }

  /// FIXED (bug #7): single place that persists Khatm progress, used by

  /// the periodic per-page checkpoint, the app-pause checkpoint, the

  /// pop-time flush, and _goToFirstPage — instead of each of those

  /// re-deriving "pages read" from _sessionStartPage independently (which

  /// is what let a process kill discard everything, since only the pop

  /// handler ever actually saved it). Guarded against re-entrancy and

  /// against no-op (already caught up) calls.

  Future<void> _checkpointKhatmProgress({int? upToPage}) async {
    if (widget.readingMode != ReadingMode.khatm || _isCheckpointing) return;

    final target = upToPage ?? _currentPage;

    final pagesRead = _calculatePagesRead(_lastCheckpointedPage, target);

    if (pagesRead <= 0) return;

    _isCheckpointing = true;

    try {
      await KhatmService().logPagesRead(pagesRead);

      _lastCheckpointedPage = target;
    } catch (e) {
      debugPrint('Failed to save khatm progress: $e');
    } finally {
      _isCheckpointing = false;
    }
  }

  int _calculatePagesRead(int start, int end) {
    if (end >= start) {
      return end - start;
    } else {
      return (604 - start) + end;
    }
  }

  Future<bool> _isLastKhatmCycle() async {
    final service = KhatmService();

    final active = await service.getActiveYear();

    if (active == null) return false;

    final totalPagesTarget = 604 * active.targetCompletions;

    final actualPages = (active.completedCycles * 604) + active.pagesReadTotal;

    // FIXED (bug #7): was `604 - _sessionStartPage + 1`. active.pagesReadTotal

    // above is read live off the same Hive object KhatmService mutates, so

    // it already reflects anything this session's periodic/pause

    // checkpoints have flushed. Counting the full span from

    // _sessionStartPage again would double-count that portion —

    // _lastCheckpointedPage is the actual not-yet-recorded remainder.

    return (actualPages + (604 - _lastCheckpointedPage + 1)) >=
        totalPagesTarget;
  }

  bool get _isLastSurahPage {
    if (widget.endPage == null) return false;

    return _currentPage == widget.endPage;
  }

  Widget _header() {
    final top = MediaQuery.of(context).padding.top;
    final theme = Theme.of(context);
    final isBookmarked = _bookmarkedPages.contains(_currentPage);
    final surahName = _getSurahNameFromPage(_currentPage);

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
            color: primaryGreen.withValues(alpha: 0.28),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
        child: Stack(
          children: [
            Positioned(right: -30, top: -50, child: circle(130, 0.08)),
            Positioned(left: -24, bottom: -56, child: circle(110, 0.06)),
            Padding(
              padding: EdgeInsets.only(top: top),
              child: Column(
                children: [
                  // Same height and title style as the old AppBar,
                  // with its back button.
                  SizedBox(
                    height: kToolbarHeight,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Text(
                          'Al-Qur\'an',
                          style:
                              (theme.appBarTheme.titleTextStyle ??
                                      theme.textTheme.titleLarge)
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                        ),
                        if (Navigator.of(context).canPop())
                          Align(
                            alignment: Alignment.centerLeft,
                            child: IconButton(
                              tooltip: 'Back',
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                color: Colors.white,
                              ),
                              // maybePop respects the Khatm PopScope flush.
                              onPressed: () => Navigator.of(context).maybePop(),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 14, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                transitionBuilder: (child, anim) =>
                                    FadeTransition(opacity: anim, child: child),
                                child: Text(
                                  surahName,
                                  key: ValueKey(surahName),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                    height: 1.2,
                                  ),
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
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.auto_stories_rounded,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      'Page $_currentPage / 604',
                                      textDirection: TextDirection.ltr,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconAction(
                          label: 'Full screen',
                          onTap: () => _toggleLectureMode(true),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white30),
                            ),
                            child: const Icon(
                              Icons.fullscreen_rounded,
                              color: Colors.white,
                              size: 22,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _toggleBookmark(_currentPage);
                          },
                          child: TweenAnimationBuilder<double>(
                            key: ValueKey(isBookmarked),
                            tween: Tween(begin: 0.8, end: 1.0),
                            duration: const Duration(milliseconds: 280),
                            curve: Curves.elasticOut,
                            builder: (context, scale, child) =>
                                Transform.scale(scale: scale, child: child),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 250),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: isBookmarked
                                    ? Colors.amber.shade400
                                    : Colors.white.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(30),
                                border: Border.all(
                                  color: isBookmarked
                                      ? Colors.transparent
                                      : Colors.white30,
                                ),
                                boxShadow: isBookmarked
                                    ? [
                                        BoxShadow(
                                          color: Colors.amber.withValues(
                                            alpha: 0.4,
                                          ),
                                          blurRadius: 10,
                                          offset: const Offset(0, 3),
                                        ),
                                      ]
                                    : null,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isBookmarked
                                        ? Icons.bookmark_rounded
                                        : Icons.bookmark_outline_rounded,
                                    size: 18,
                                    color: isBookmarked
                                        ? Colors.black
                                        : Colors.white,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    isBookmarked ? 'Saved' : 'Save',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                      color: isBookmarked
                                          ? Colors.black
                                          : Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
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

  Widget _bookFlip({
    required int index,
    required Widget flat, // this page, fully built
    Widget? previous, // the page before it (index - 1), body only
  }) {
    final controller = _pageController!;

    return AnimatedBuilder(
      animation: controller,
      child: RepaintBoundary(child: flat),
      builder: (context, cachedFlat) {
        final page =
            (controller.hasClients && controller.position.haveDimensions)
            ? (controller.page ?? controller.initialPage.toDouble())
            : controller.initialPage.toDouble();
        final delta = page - index;

        // Outgoing page (going forward): the page above covers it, so skip it.
        if (delta > 0.001) return const SizedBox.shrink();
        // Too far away to be visible.
        if (delta <= -1) return const SizedBox.shrink();

        // 0 → 1 as the previous page lifts away to the right.
        final p = (1 + delta).clamp(0.0, 1.0);
        final settled = delta.abs() <= 0.001;

        Widget content = cachedFlat!;

        if (!settled && previous != null) {
          content = Stack(
            fit: StackFit.expand,
            children: [
              // This page, with a shadow that fades as it gets uncovered
              cachedFlat,
              IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.35 * (1 - p)),
                ),
              ),
              // The previous page, lifting around the right-hand spine
              if (p < 0.999)
                Transform(
                  alignment: Alignment.centerRight,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.0012) // perspective
                    ..rotateY(-p * math.pi / 2),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      previous,
                      IgnorePointer(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: 0.25 * p),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        }

        // PageView slides each page by delta * width; cancel that so only the
        // rotation is visible.
        return LayoutBuilder(
          builder: (context, constraints) => Transform.translate(
            offset: Offset(-delta * constraints.maxWidth, 0),
            child: content,
          ),
        );
      },
    );
  }

  Widget _pageBody(
    int pageNumber,
    Color lectureTextColor,
    Color lectureBgColor,
  ) {
    return Padding(
      padding: EdgeInsets.fromLTRB(0, 0, 0, _isLectureMode ? 0 : 64),
      child: Container(
        color: _isLectureMode
            ? lectureBgColor
            : Theme.of(context).scaffoldBackgroundColor,
        child: MushafTextPage(
          pageNumber: pageNumber,
          isLectureMode: _isLectureMode,
          textColor: _isLectureMode
              ? lectureTextColor
              : (Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black),
          accentColor: primaryGreen,
        ),
      ),
    );
  }

  // In mushaf_page_screen.dart - Replace the Stack children overlay in build():

  // In mushaf_page_screen.dart

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final isDarkMode = theme.brightness == Brightness.dark;

    // Resolve background and text colors dynamically for lecture mode

    final lectureBgColor = theme.scaffoldBackgroundColor;

    final lectureTextColor = isDarkMode ? Colors.white : Colors.black;

    if (_pageController == null || !MushafDataService().isLoaded) {
      return Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 130,
                height: 130,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 130,
                      height: 130,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: primaryGreen.withValues(alpha: 0.06),
                      ),
                    ),
                    Container(
                      width: 92,
                      height: 92,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: primaryGreen.withValues(alpha: 0.10),
                      ),
                    ),
                    Container(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: _brandGradient,
                        boxShadow: [
                          BoxShadow(
                            color: primaryGreen.withValues(alpha: 0.35),
                            blurRadius: 16,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.menu_book_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  color: primaryGreen,
                  strokeWidth: 3,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Opening the Mushaf...',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: theme.textTheme.bodyMedium?.color?.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return PopScope(
      // FIXED (bug #7): was unconditionally `false`, which also disables

      // Android 13+'s predictive-back preview in every reading mode, even

      // the ones (free/pointer/goal) that have no async work to do before

      // popping. Only Khatm mode still needs to intercept the pop to

      // flush progress first.
      canPop: widget.readingMode != ReadingMode.khatm,

      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;

        // FIXED (bug #7): wrapped in try/finally so a failure in the

        // checkpoint (e.g. a Hive write error) can never leave this

        // screen stuck refusing to pop — the whole point of canPop:false

        // here is to delay the pop briefly, not to block it. Most of a

        // session's progress is normally already saved by the periodic

        // and pause checkpoints above by the time this runs, so this is

        // now a small top-up flush rather than the only save point.

        try {
          await _checkpointKhatmProgress();
        } finally {
          if (context.mounted) Navigator.pop(context, true);
        }
      },

      child: Stack(
        children: [
          Scaffold(
            // Use theme scaffold background color instead of hardcoded black
            backgroundColor: theme.scaffoldBackgroundColor,

            body: AnnotatedRegion<SystemUiOverlayStyle>(
              value: _isLectureMode
                  ? (isDarkMode
                        ? SystemUiOverlayStyle.light
                        : SystemUiOverlayStyle.dark)
                  : SystemUiOverlayStyle.light,
              child: Column(
                children: [
                  AnimatedSize(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 220),
                      opacity: _isLectureMode ? 0 : 1,
                      child: _isLectureMode
                          ? const SizedBox.shrink()
                          : _header(),
                    ),
                  ),
                  Expanded(
                    child: Container(
                      color: theme.scaffoldBackgroundColor,
                      child: _buildReadingArea(
                        lectureTextColor,
                        lectureBgColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // TOP BAR OVERLAY FOR LECTURE MODE
          if (_isLectureMode)
            Positioned(
              top: MediaQuery.of(context).padding.top + 8,
              left: 12,
              right: 12,
              child: Row(
                children: [
                  IconAction(
                    label: 'Exit full screen',
                    onTap: () => _toggleLectureMode(false),
                    child: Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: isDarkMode ? Colors.black54 : Colors.white70,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isDarkMode ? Colors.white24 : Colors.black12,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.12),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: Icon(
                        Icons.fullscreen_exit_rounded,
                        color: isDarkMode ? Colors.white : Colors.black,
                        size: 22,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (widget.readingMode == ReadingMode.khatm) ...[
                    _buildKhatmPaceIndicator(
                      BoxDecoration(
                        color: isDarkMode
                            ? Colors.white.withValues(alpha: 0.18)
                            : Colors.black.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isDarkMode ? Colors.white24 : Colors.black12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: isDarkMode ? Colors.black54 : Colors.white70,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isDarkMode ? Colors.white24 : Colors.black12,
                      ),
                    ),
                    child: Text(
                      '$_currentPage / 604',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        color: isDarkMode ? Colors.white : Colors.black,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          if (_isLastPage &&
              _isPageSettled &&
              widget.readingMode == ReadingMode.khatm)
            Positioned(
              bottom: _isLectureMode ? 10 : 67,

              left: 10,

              child: SizedBox(
                height: 35,

                child: _AnimatedActionButton(
                  label: 'Restart Cycle',
                  icon: Icons.refresh_rounded,
                  onTap: () async {
                    final confirm = await _confirm(
                      icon: Icons.refresh_rounded,
                      title: 'Finish Cycle?',
                      message:
                          'You have reached the last page. Do you want to finish this cycle and go back to page 1?',
                      confirmLabel: 'Yes, finish',
                    );

                    if (confirm == true) {
                      final isLastCycle = await _isLastKhatmCycle();

                      await _goToFirstPage();

                      if (!context.mounted) return;

                      if (isLastCycle) {
                        Navigator.pop(context, true);
                      }
                    }
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildReadingArea(Color lectureTextColor, Color lectureBgColor) {
    return Stack(
      children: [
        PageView.builder(
          controller: _pageController,
          reverse: true,
          itemCount: _pageCount,
          onPageChanged: (index) {
            final page = _firstPage + index;

            setState(() {
              _currentPage = page;
              _sessionEndPage = page;
              _isLastPage = page == 604;
            });

            _saveLastPage(page);

            // Periodic Khatm checkpoint every ~5 pages, so a process kill
            // mid-session loses at most a handful of pages.
            if (widget.readingMode == ReadingMode.khatm &&
                _calculatePagesRead(_lastCheckpointedPage, page) >= 5) {
              _checkpointKhatmProgress();
            }
          },
          itemBuilder: (context, index) {
            final pageNumber = _firstPage + index;

            final flat = Stack(
              fit: StackFit.expand,
              children: [
                _pageBody(pageNumber, lectureTextColor, lectureBgColor),

                if (_isLastSurahPage &&
                    _isPageSettled &&
                    widget.surahGoal != null)
                  Positioned(
                    bottom: _isLectureMode ? 10 : 67,
                    left: 10,
                    child: SizedBox(
                      height: 35,
                      child: _AnimatedActionButton(
                        label: 'Count Recitation',
                        icon: Icons.check_rounded,
                        onTap: () async {
                          final confirm = await _confirm(
                            icon: Icons.check_circle_outline_rounded,
                            title: 'Mark Surah Completed?',
                            message:
                                'You reached the end of ${widget.surahGoal!.surahName}. Do you want to count this recitation toward your goal?',
                            confirmLabel: 'Count it',
                          );

                          if (confirm == true) {
                            final service = SurahGoalService();
                            await service.incrementProgress(widget.surahGoal!);
                            if (!context.mounted) return;
                            Navigator.pop(context, true);
                          }
                        },
                      ),
                    ),
                  ),
              ],
            );

            // Animation off: plain PageView slide, and the extra "previous"
            // page is never built.
            if (!MushafColorSettings().pageFlip) return flat;

            return _bookFlip(
              index: index,
              previous: index > 0
                  ? _pageBody(pageNumber - 1, lectureTextColor, lectureBgColor)
                  : null,
              flat: flat,
            );
          },
        ),

        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: AnimatedSlide(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            offset: _isLectureMode ? const Offset(0, 1) : Offset.zero,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: _isLectureMode ? 0 : 1,
              child: _buildFooter(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFooter() {
    final footer = footerList[_currentPage];

    if (footer == null) return const SizedBox.shrink();

    final List<String> surahsInFooter = List<String>.from(
      footer['surahs'] ?? const [],
    );

    final String? nextSurah = footer['nextSurah'];

    final bool isKhatm = widget.readingMode == ReadingMode.khatm;

    final badgeDecoration = BoxDecoration(
      color: Colors.white.withValues(alpha: 0.20),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: Colors.white.withValues(alpha: 0.30), width: 1),
    );

    final Widget infoRow = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,

      children: [
        Expanded(
          flex: 1,

          child: Align(
            alignment: Alignment.centerLeft,

            child: widget.readingMode == ReadingMode.goal || nextSurah == null
                ? const SizedBox.shrink()
                : Container(
                    height: 24,

                    padding: const EdgeInsets.symmetric(horizontal: 6),

                    decoration: badgeDecoration,

                    child: Row(
                      mainAxisSize: MainAxisSize.min,

                      children: [
                        const Text(
                          'Next',

                          style: TextStyle(
                            color: Colors.white,

                            fontSize: 8.5,

                            fontWeight: FontWeight.bold,

                            letterSpacing: 0.4,
                          ),
                        ),

                        const SizedBox(width: 5),

                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,

                            child: Text(
                              nextSurah,

                              maxLines: 1,

                              style: const TextStyle(
                                color: Colors.white,

                                fontSize: 9.5,

                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),

        const SizedBox(width: 6),

        Expanded(
          flex: surahsInFooter.length > 1 ? 2 : 1,

          child: Align(
            alignment: Alignment.centerRight,

            child: () {
              if (widget.readingMode == ReadingMode.goal &&
                  widget.surahGoal != null) {
                final liveProgress = getSurahProgressFromPage(
                  _currentPage,

                  widget.surahGoal!.surahNumber,
                );

                final String arabicName = quran.getSurahNameArabic(
                  widget.surahGoal!.surahNumber,
                );

                if (liveProgress != null) {
                  final current = liveProgress['current'];

                  final total = liveProgress['total'];

                  return _buildFooterSurahBox(
                    name: arabicName,

                    current: current,

                    total: total,

                    badgeDecoration: badgeDecoration,
                  );
                } else {
                  return _buildFooterSurahBox(
                    name: arabicName,

                    badgeDecoration: badgeDecoration,
                  );
                }
              } else {
                if (surahsInFooter.isEmpty) return const SizedBox.shrink();

                final boxes = <Widget>[];

                for (int i = 0; i < surahsInFooter.length; i++) {
                  if (i > 0) boxes.add(const SizedBox(width: 4));

                  final parsed = parseSurah(surahsInFooter[i]);

                  boxes.add(
                    Flexible(
                      child: _buildFooterSurahBox(
                        name: parsed.name,

                        current: parsed.current > 0 ? parsed.current : null,

                        total: parsed.total > 0 ? parsed.total : null,

                        badgeDecoration: badgeDecoration,
                      ),
                    ),
                  );
                }

                return Row(
                  mainAxisSize: MainAxisSize.min,

                  mainAxisAlignment: MainAxisAlignment.end,

                  children: boxes,
                );
              }
            }(),
          ),
        ),
      ],
    );

    // CHANGED: Khatm mode stacks a small plain-text pace label above the

    // existing info row — no box, no full-width stretch, footer height untouched.

    final Widget content = isKhatm
        ? Column(
            mainAxisAlignment: MainAxisAlignment.center,

            mainAxisSize: MainAxisSize.min,

            children: [
              _buildKhatmPaceText(),

              const SizedBox(height: 2),

              SizedBox(height: 24, child: infoRow),
            ],
          )
        : SizedBox(height: 24, child: infoRow);

    const radius = BorderRadius.only(
      topLeft: Radius.circular(20),
      topRight: Radius.circular(20),
    );

    return Container(
      height: 64,
      decoration: BoxDecoration(
        gradient: _brandGradient,
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: primaryGreen.withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Center(child: content),
              ),
            ),
            // thin reading-progress line; grows from the right like the pages
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 3,
              child: ColoredBox(
                color: Colors.white.withValues(alpha: 0.15),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: (_currentPage / 604).clamp(0.0, 1.0),
                    child: const ColoredBox(color: Colors.white70),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Updated Khatm Pace Indicator matching height & background decoration

  Widget _buildKhatmPaceIndicator(BoxDecoration badgeDecoration) {
    final data = _khatmPaceLabelAndColor();

    if (data == null) return const SizedBox.shrink();

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),

      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,

        child: ScaleTransition(scale: anim, child: child),
      ),

      child: Container(
        key: ValueKey(data.label),

        height: 24,

        padding: const EdgeInsets.symmetric(horizontal: 6),

        decoration: badgeDecoration,

        child: Center(
          child: Text(
            data.label,

            style: TextStyle(
              fontSize: 8.5,

              fontWeight: FontWeight.bold,

              letterSpacing: 0.4,

              color: data.color,

              decoration: TextDecoration.none,
            ),
          ),
        ),
      ),
    );
  }

  ({String label, Color color})? _khatmPaceLabelAndColor() {
    final diff = _khatmPaceDiff;

    if (diff == null) return null;

    final bool isAhead = diff > 0;

    final bool isBehind = diff < 0;

    // CHANGED: these now color a small icon only, not the label text itself,

    // so they can stay vivid without needing to double as body-text contrast.

    final Color color = isBehind
        ? const Color(0xFFFF8A80) //  bright coral — reads clearly on green/teal
        : isAhead
        ? const Color(0xFFFFD54F) //  gold — reads clearly on green/teal
        : Colors
              .white; //  CHANGED: was a lime-green that nearly matched the background
    final String label = isAhead
        ? '$diff ${diff == 1 ? 'page' : 'pages'} ahead'
        : isBehind
        ? '${diff.abs()} ${diff.abs() == 1 ? 'page' : 'pages'} behind'
        : 'On track';

    return (label: label, color: color);
  }

  Widget _buildKhatmPaceText() {
    final data = _khatmPaceLabelAndColor();

    if (data == null) return const SizedBox.shrink();

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),

      transitionBuilder: (child, anim) =>
          FadeTransition(opacity: anim, child: child),

      child: Row(
        key: ValueKey(data.label),

        mainAxisSize: MainAxisSize.min,

        children: [
          const SizedBox(width: 4),

          Text(
            data.label,

            style: const TextStyle(
              fontSize: 9.5,

              fontWeight: FontWeight.bold,

              letterSpacing: 0.3,

              color: Colors
                  .white, //  CHANGED: always solid white now, not color-coded — guarantees readability against the gradient regardless of status
              decoration: TextDecoration.none,

              shadows: [
                Shadow(
                  color: Colors.black38,

                  blurRadius: 3,

                  offset: Offset(0, 1),
                ), //  ADD: lifts the text off the brightest part of the gradient
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooterSurahBox({
    required String name,

    int? current,

    int? total,

    required BoxDecoration badgeDecoration,
  }) {
    return Container(
      height: 24,

      padding: const EdgeInsets.symmetric(horizontal: 6),

      decoration: badgeDecoration,

      child: Row(
        mainAxisSize: MainAxisSize.min,

        crossAxisAlignment: CrossAxisAlignment.center,

        children: [
          Flexible(
            // CHANGED: was maxLines:1 + overflow:ellipsis, which cut names off.

            // FittedBox shrinks the whole name to fit instead, so it's always

            // fully readable — just smaller on tighter badges.
            child: FittedBox(
              fit: BoxFit.scaleDown,

              alignment: Alignment.centerRight,

              child: Text(
                name,

                maxLines: 1,

                textAlign: TextAlign.right,

                style: const TextStyle(
                  color: Colors.white,

                  fontSize: 9.5,

                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),

          if (current != null && total != null) ...[
            const SizedBox(width: 4),

            _compactProgressBar(current: current, total: total, dimmed: false),
          ],
        ],
      ),
    );
  }

  // Progress bar scaled for 24px container height

  Widget _compactProgressBar({
    required int current,
    required int total,
    bool dimmed = false,
  }) {
    final progress = total == 0 ? 0.0 : (current / total).clamp(0.0, 1.0);

    return SizedBox(
      width: 46,
      height: 12,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              backgroundColor: Colors.white24,
              valueColor: AlwaysStoppedAnimation<Color>(
                progress == 1
                    ? Colors.amber
                    : (dimmed ? Colors.white38 : Colors.white),
              ),
              minHeight: 12,
            ),
          ),
          Text(
            '$current/$total',
            textDirection: TextDirection.ltr,
            style: const TextStyle(
              fontSize: 7,
              fontWeight: FontWeight.bold,
              color: Color(0xFF0B3D22),
              height: 1,
            ),
          ),
        ],
      ),
    );
  }

  // CHANGED: was `getSurahProgressFromPage(int page, String englishName)`,

  // looking up the Arabic name via the `surahs` list. Now takes the surah

  // number directly (SurahGoal already stores it) and gets the Arabic name

  // from the quran package — no local surahs table needed.

  Map<String, int>? getSurahProgressFromPage(int page, int surahNumber) {
    final String arabicGoalName = quran.getSurahNameArabic(surahNumber);

    final pageData = footerList[page];

    if (pageData == null) return null;

    final List<String> surahsOnPage = List<String>.from(
      pageData['surahs'] ?? [],
    );

    final String match = surahsOnPage.firstWhere(
      (s) => s.contains(arabicGoalName),

      orElse: () => "",
    );

    if (match.isEmpty) return null;

    final regExp = RegExp(r'(\d+)\s*/\s*(\d+)');

    final helperMatch = regExp.firstMatch(match);

    if (helperMatch != null) {
      return {
        "current": int.parse(helperMatch.group(1)!),

        "total": int.parse(helperMatch.group(2)!),
      };
    }

    return null;
  }

  SurahProgress parseSurah(String input) {
    final regex = RegExp(r'(.+?)\s+(\d+)\s*/\s*(\d+)$');

    final match = regex.firstMatch(input.trim());

    if (match == null) {
      return SurahProgress(input, 0, 0);
    }

    return SurahProgress(
      match.group(1)!.trim(),

      int.parse(match.group(2)!),

      int.parse(match.group(3)!),
    );
  }

  Widget surahRowFromString(String raw, {bool dimmed = false}) {
    final parsed = parseSurah(raw);

    return SizedBox(
      height: 18,

      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,

        children: [
          Expanded(
            child: Text(
              parsed.name,

              maxLines: 1,

              overflow: TextOverflow.ellipsis,

              textAlign: TextAlign.right,

              style: TextStyle(
                color: dimmed ? Colors.white70 : Colors.white,

                fontSize: 11,

                fontWeight: FontWeight.w500,
              ),
            ),
          ),

          const SizedBox(width: 6),

          _compactProgressBar(
            current: parsed.current,

            total: parsed.total,

            dimmed: dimmed,
          ),
        ],
      ),
    );
  }
}

class _AnimatedActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _AnimatedActionButton({
    required this.label,
    required this.onTap,
    this.icon = Icons.check_rounded,
  });

  static const Color primaryGreen = Color(0xFF1FA45B);
  static const Color secondaryGreen = Color(0xFF4FC3A1);

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(20);

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      builder: (context, t, child) => Transform.translate(
        offset: Offset(0, (1 - t) * 12),
        child: Opacity(opacity: t.clamp(0, 1), child: child),
      ),
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [primaryGreen, secondaryGreen],
          ),
          borderRadius: radius,
          border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
          boxShadow: [
            BoxShadow(
              color: primaryGreen.withValues(alpha: 0.4),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: Colors.white),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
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
}

class SurahProgress {
  final String name;

  final int current;

  final int total;

  SurahProgress(this.name, this.current, this.total);
}
