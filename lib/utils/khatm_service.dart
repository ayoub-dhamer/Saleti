import 'package:hive/hive.dart';
import 'package:collection/collection.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../features/quran/khatm_screen.dart';

class KhatmService {
  static const String _yearsBox = 'khatm_years';
  static const String _dailyLogBox = 'khatm_logs';

  KhatmYear? _activeYearCached;

  /// ====================
  /// Internal Box Helpers
  /// ====================
  Future<Box<KhatmYear>> get _yearBox async =>
      await Hive.openBox<KhatmYear>(_yearsBox);
  Future<Box<DailyKhatmLog>> get _logBox async =>
      await Hive.openBox<DailyKhatmLog>(_dailyLogBox);

  /// ====================
  /// Repository Methods
  /// ====================

  /// Get current active year
  Future<KhatmYear?> getActiveYear() async {
    final cached = _activeYearCached;
    if (cached != null && cached.isActive && cached.isInBox) return cached;
    final box = await _yearBox;
    final active = box.values.firstWhereOrNull((y) => y.isActive);
    _activeYearCached = active;
    return active;
  }

  /// Get history (all non-active years)
  Future<List<KhatmYear>> getHistory() async {
    final box = await _yearBox;
    final history = box.values.where((y) => !y.isActive).toList();
    history.sort((a, b) => b.year.compareTo(a.year));
    return history;
  }

  /// Save or update a year
  Future<void> saveYear(KhatmYear year) async => await year.save();

  /// Deactivate all active years
  Future<void> deactivateAll() async {
    final box = await _yearBox;
    for (final y in box.values) {
      if (y.isActive) {
        y.isActive = false;
        y.endDate = DateTime.now();
        await y.save();
      }
    }
    _activeYearCached = null;
  }

  /// ====================
  /// Service Methods
  /// ====================

  /// Start or update a khatm year
  Future<void> startYear(
    int year,
    int targetCompletions, {
    bool startFromYearStart = false,
  }) async {
    final box = await _yearBox;

    // Midnight-aligned start, so the day boundary doesn't depend on the
    // time of day the plan was created.
    final now = DateTime.now();
    final startDate = startFromYearStart
        ? DateTime(year, 1, 1)
        : DateTime(now.year, now.month, now.day);

    // Throwaway object, used only to get the plan length from the same
    // rule (planLastDay / totalPlanDays) that every screen uses.
    final plan = KhatmYear(
      year: year,
      targetCompletions: targetCompletions,
      pagesPerDay: 0,
      startDate: startDate,
      startFromYearStart: startFromYearStart,
    );
    final pagesPerDay = ((604 * targetCompletions) / plan.totalPlanDays).ceil();

    // A new or restarted plan always starts reading from page 1 again,
    // on both the new-year and reuse paths below.
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('last_read_khatm');

    final existing = box.values.firstWhereOrNull((y) => y.year == year);

    // Shared by both paths: deactivate whatever else is currently active,
    // so two records are never active at once. Skipped when the active year
    // is the very record being reused.
    final active = await getActiveYear();
    if (active != null && active.year != year) {
      active.isActive = false;
      active.endDate = DateTime.now();
      await active.save();
    }

    if (existing != null) {
      existing
        ..targetCompletions = targetCompletions
        ..pagesPerDay = pagesPerDay
        ..startDate = startDate
        ..startFromYearStart = startFromYearStart
        ..isActive = true
        ..endDate = null
        ..pagesReadTotal = 0
        ..completedCycles = 0;
      await existing.save();
      _activeYearCached = existing;
      return;
    }

    plan.pagesPerDay = pagesPerDay;
    await box.add(plan);
    _activeYearCached = plan;
  }

  /// Log pages read
  Future<void> logPagesRead(int pagesRead) async {
    final active = await getActiveYear();
    if (active == null) return;

    const int cyclePages = 604;

    active.pagesReadTotal += pagesRead;

    // Handle cycle completion
    while (active.pagesReadTotal >= cyclePages) {
      active.pagesReadTotal -= cyclePages;
      active.completedCycles += 1;
    }

    // If all cycles are done, mark year as completed
    final totalPagesInYear = active.targetCompletions * cyclePages;
    final pagesSoFar =
        (active.completedCycles * cyclePages) + active.pagesReadTotal;

    if (pagesSoFar >= totalPagesInYear) {
      active.pagesReadTotal = 0; // ✅ IMPORTANT
      active.completedCycles = active.targetCompletions; // safety clamp
      active.isActive = false;
      active.endDate = DateTime.now();
    }

    await active.save();
    _activeYearCached = active.isActive ? active : null;

    // Save daily log
    final logBox = await _logBox;
    final today = DateTime.now();
    final todayStr = '${today.year}-${today.month}-${today.day}';

    final existingLog = logBox.values.firstWhereOrNull(
      (l) => l.year == active.year && l.date == todayStr,
    );

    if (existingLog != null) {
      existingLog.pagesRead += pagesRead;
      await existingLog.save();
    } else {
      await logBox.add(
        DailyKhatmLog(year: active.year, date: todayStr, pagesRead: pagesRead),
      );
    }
  }

  /// Auto close year if needed
  Future<void> rolloverIfNeeded() async {
    final active = await getActiveYear();
    if (active == null) return;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final totalPages = 604 * active.targetCompletions;
    final actualPages = (active.completedCycles * 604) + active.pagesReadTotal;
    final finished = actualPages >= totalPages;

    if (today.isAfter(active.planLastDay) || finished) {
      active.isActive = false;
      active.endDate = finished ? now : active.planLastDay;
      await active.save();
      _activeYearCached = null;
    }
  }

  /// Delete a year and its logs
  Future<void> deleteYear(int year) async {
    final yearsBox = await _yearBox;
    final logsBox = await _logBox;

    final yearEntry = yearsBox.values.firstWhereOrNull((y) => y.year == year);
    if (yearEntry == null) return;

    final wasActive = yearEntry.isActive;

    await yearEntry.delete();

    final logsToDelete = logsBox.values.where((l) => l.year == year).toList();
    for (final log in logsToDelete) {
      await log.delete();
    }

    if (wasActive) {
      _activeYearCached = null;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('last_read_khatm');
    }
  }
}
