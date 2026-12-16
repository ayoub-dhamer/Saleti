import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive/hive.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:saleti/widgets/icon_action.dart';
import '../../utils/khatm_service.dart';
import 'mushaf_page_screen.dart';
import 'package:saleti/utils/hold_to_delete_button.dart';
part 'khatm_screen.g.dart';

enum KhatmStatus { ahead, onTrack, behind }

enum ReadingMode { free, khatm, pointer, goal }

@HiveType(typeId: 20)
class KhatmYear extends HiveObject {
  @HiveField(0)
  int year;

  @HiveField(1)
  int targetCompletions;

  @HiveField(2)
  int pagesPerDay;

  // FIXED (polish #4): defaultValue added to every field below that was
  // optional in this class's own constructor (same default in both
  // places) — without it, hive_generator emits a bare `fields[N] as T`,
  // which throws reading any record written by a version of the app from
  // before that field existed (numOfFields on disk is smaller than the
  // adapter now expects, so fields[N] decodes as null). startFromYearStart
  // (field 8) is the one originally flagged — it was added after this
  // class's initial release — but the same risk applies to any field
  // added later, so the others below get the same treatment defensively.
  @HiveField(3, defaultValue: 0)
  int pagesReadTotal;

  @HiveField(4, defaultValue: 0)
  int completedCycles;

  @HiveField(5, defaultValue: true)
  bool isActive;

  @HiveField(6)
  DateTime startDate;

  @HiveField(7)
  DateTime? endDate;

  @HiveField(8, defaultValue: false)
  bool startFromYearStart;

  KhatmYear({
    required this.year,
    required this.targetCompletions,
    required this.pagesPerDay,
    required this.startDate,
    this.pagesReadTotal = 0,
    this.completedCycles = 0,
    this.isActive = true,
    this.endDate,
    this.startFromYearStart = false,
  });

  DateTime get planEndDate {
    if (startFromYearStart) return DateTime(year, 12, 31);

    // FIXED: previously DateTime(startDate.year + 1, startDate.month, startDate.day)
    // silently rolled Feb 29 -> Mar 1 in non-leap target years. Clamp instead.
    final targetYear = startDate.year + 1;
    final daysInTargetMonth = DateTime(targetYear, startDate.month + 1, 0).day;
    final day = startDate.day > daysInTargetMonth
        ? daysInTargetMonth
        : startDate.day;
    return DateTime(targetYear, startDate.month, day);
  }
}

@HiveType(typeId: 21)
class DailyKhatmLog extends HiveObject {
  @HiveField(0)
  int year;

  @HiveField(1)
  String date;

  @HiveField(2)
  int pagesRead;

  DailyKhatmLog({
    required this.year,
    required this.date,
    required this.pagesRead,
  });
}

const Color primaryGreen = Color(0xFF1FA45B);
const Color secondaryGreen = Color(0xFF4FC3A1);

const Color _gold = Color(0xFFE0A526);

const LinearGradient _brandGradient = LinearGradient(
  colors: [primaryGreen, secondaryGreen],
);

class KhatmScreen extends StatefulWidget {
  const KhatmScreen({super.key});

  @override
  State<KhatmScreen> createState() => _KhatmScreenState();
}

class _KhatmScreenState extends State<KhatmScreen> {
  final KhatmService _service = KhatmService();

  final Set<int> _expandedYears = {};

  KhatmYear? _activeYear;
  List<KhatmYear> _history = [];

  int cyclePages = 604;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _service.rolloverIfNeeded();
    final active = await _service.getActiveYear();
    final history = await _service.getHistory();
    // FIXED (Battery/CPU #7): this screen can be popped (e.g. the user
    // navigates back) while these three Hive lookups are in flight —
    // setState after that throws on an unmounted State.
    if (!mounted) return;
    setState(() {
      _activeYear = active;
      _history = history;
    });
  }

  Future<void> _confirmDeleteYear(int year) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context); // fresh, tied to the dialog
        return AlertDialog(
          backgroundColor: theme.cardColor, // CHANGED
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            'Delete Record',
            style: TextStyle(color: theme.textTheme.bodyLarge?.color),
          ), // CHANGED
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Are you sure you want to delete the khatm record for $year?\n\n'
                'This will permanently delete the plan and all reading logs for that year.',
                style: TextStyle(
                  color: theme.textTheme.bodyMedium?.color?.withValues(
                    alpha: 0.7,
                  ),
                ), // CHANGED
              ),
              const SizedBox(height: 8),
              const Text(
                "Hold to delete",
                style: TextStyle(fontSize: 12, color: Colors.redAccent),
              ),
            ],
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            HoldToDeleteButton(onConfirmed: () => Navigator.pop(context, true)),
          ],
        );
      },
    );

    if (confirm == true) {
      await _service.deleteYear(year);
      await _load();
    }
  }

  Future<void> _confirmAddCycle() async {
    final active = _activeYear;
    if (active == null) return;

    final totalCycles = active.targetCompletions;
    final currentCycles = active.completedCycles;
    final isLastCycle = currentCycles + 1 >= totalCycles;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        return AlertDialog(
          backgroundColor: theme.cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: Text(
            'Confirm Cycle Completion',
            style: TextStyle(color: theme.textTheme.bodyLarge?.color),
          ),
          content: Text(
            isLastCycle
                ? 'This will finish the FINAL cycle and complete the year. Continue?'
                : 'This will move you to the next cycle while keeping your current page. Continue?',
            style: TextStyle(
              color: theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.7),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: primaryGreen),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text(
                'Confirm',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    await _addCycleToActiveYear();
  }

  Future<void> _addCycleToActiveYear() async {
    final active = _activeYear;
    if (active == null) return;

    final int currentCycle = active.completedCycles;
    final int totalCycles = active.targetCompletions;
    final bool isLastCycle = currentCycle + 1 >= totalCycles;

    if (!isLastCycle) {
      active.completedCycles += 1;
    } else {
      active.pagesReadTotal = 0;
      active.completedCycles = totalCycles;
      active.isActive = false;
      active.endDate = DateTime.now();
    }

    await active.save();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final a = _activeYear;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Column(
          children: [
            _Header(
              subtitle: a == null
                  ? 'Track and complete the Qur\'an with a yearly plan'
                  : '${a.year}  ·  ${a.completedCycles}/${a.targetCompletions} cycles',
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                children: [
                  a != null
                      ? _activeYearCard(theme, isDark)
                      : _noPlanCard(theme, isDark),
                  const SizedBox(height: 12),
                  _historySection(theme, isDark),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _activeYearCard(ThemeData theme, bool isDark) {
    final a = _activeYear;
    if (a == null) return const SizedBox();

    final totalTargetPages = a.targetCompletions * cyclePages;
    final pagesReadInYear = (a.completedCycles * cyclePages) + a.pagesReadTotal;
    final pagesInCurrentCycle = a.pagesReadTotal.toDouble();
    final remainingPages = totalTargetPages - pagesReadInYear;

    final now = DateTime.now();
    final endDate = a.planEndDate;
    final daysRemaining = endDate.difference(now).inDays.clamp(1, 9999);
    final catchUpPagesPerDay = (remainingPages / daysRemaining).ceil();

    // Synchronous: _activeYear is already a live Hive object, so no
    // FutureBuilder / extra Hive read is needed on every rebuild.
    final diff = _pagesAheadOrBehind;
    KhatmStatus status;
    if (diff == 0) {
      status = KhatmStatus.onTrack;
    } else if (diff > 0) {
      status = KhatmStatus.ahead;
    } else {
      status = KhatmStatus.behind;
    }

    Color statusColor;
    String statusLabel;
    IconData statusIcon;
    switch (status) {
      case KhatmStatus.ahead:
        statusColor = primaryGreen;
        statusLabel = 'Ahead by $diff pages';
        statusIcon = Icons.trending_up_rounded;
        break;
      case KhatmStatus.behind:
        statusColor = Colors.red.shade600;
        statusLabel = 'Behind by ${diff.abs()} pages';
        statusIcon = Icons.trending_down_rounded;
        break;
      case KhatmStatus.onTrack:
        statusColor = Colors.indigo.shade600;
        statusLabel = 'On track';
        statusIcon = Icons.flag_rounded;
    }

    final currentCycleProgress = (pagesInCurrentCycle / cyclePages).clamp(
      0.0,
      1.0,
    );
    final yearProgress = (pagesReadInYear / totalTargetPages).clamp(0.0, 1.0);
    final isFinished = pagesReadInYear >= totalTargetPages;
    final muted = theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.55);

    return _card(
      theme: theme,
      isDark: isDark,
      accent: statusColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Title row ──
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [primaryGreen, secondaryGreen],
                  ),
                  borderRadius: BorderRadius.circular(15),
                  boxShadow: [
                    BoxShadow(
                      color: primaryGreen.withValues(alpha: 0.3),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.menu_book_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${a.year}',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: theme.textTheme.bodyLarge?.color,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${a.targetCompletions}× target · ${a.pagesPerDay} pages/day',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                  ],
                ),
              ),
              IconAction(
                label: 'Delete khatm record for ${a.year}',
                onTap: () => _confirmDeleteYear(a.year),
                child: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.delete_outline_rounded,
                    color: Colors.redAccent,
                    size: 19,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),

          // ── Hero: ring + status ──
          Row(
            children: [
              SizedBox(
                width: 116,
                height: 116,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: yearProgress),
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeOutCubic,
                  builder: (context, v, _) => Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: 1,
                          strokeWidth: 10,
                          color: statusColor.withValues(alpha: 0.12),
                        ),
                      ),
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: v,
                          strokeWidth: 10,
                          strokeCap: StrokeCap.round,
                          color: statusColor,
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${(v * 100).round()}%',
                            textDirection: TextDirection.ltr,
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              color: theme.textTheme.bodyLarge?.color,
                              height: 1.1,
                            ),
                          ),
                          Text(
                            'of the year',
                            style: TextStyle(fontSize: 10.5, color: muted),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      transitionBuilder: (child, anim) => FadeTransition(
                        opacity: anim,
                        child: ScaleTransition(scale: anim, child: child),
                      ),
                      child: Container(
                        key: ValueKey(statusLabel),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: statusColor.withValues(alpha: 0.3),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(statusIcon, color: Colors.white, size: 16),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                statusLabel,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '$pagesReadInYear / $totalTargetPages pages',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: theme.textTheme.bodyLarge?.color,
                      ),
                    ),
                    if (status == KhatmStatus.behind) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Catch-up pace: $catchUpPagesPerDay pages/day',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.red.shade400,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),

          // ── Stats ──
          Row(
            children: [
              Expanded(
                child: _statChip(
                  Icons.loop_rounded,
                  'Cycles',
                  '${a.completedCycles}/${a.targetCompletions}',
                  isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _statChip(
                  Icons.event_rounded,
                  'Started',
                  DateFormat('MMM d').format(a.startDate),
                  isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _statChip(
                  Icons.speed_rounded,
                  'Pages/day',
                  '${a.pagesPerDay}',
                  isDark,
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),

          // ── Current cycle ──
          Text(
            'Current Cycle',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: theme.textTheme.bodyLarge?.color,
            ),
          ),
          const SizedBox(height: 8),
          _buildProgressBar(
            currentCycleProgress,
            statusColor,
            pagesInCurrentCycle.toInt(),
            cyclePages,
            isDark,
          ),

          const SizedBox(height: 18),

          // ── Actions ──
          Row(
            children: [
              Expanded(
                child: Opacity(
                  opacity: isFinished ? 0.55 : 1,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: isFinished ? null : _brandGradient,
                      color: isFinished
                          ? (isDark ? Colors.white12 : Colors.grey.shade200)
                          : null,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: isFinished
                          ? null
                          : [
                              BoxShadow(
                                color: primaryGreen.withValues(alpha: 0.3),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                    ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: isFinished ? null : _startReading,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                isFinished
                                    ? Icons.check_circle_rounded
                                    : Icons.menu_book_rounded,
                                size: 19,
                                color: isFinished
                                    ? theme.textTheme.bodyMedium?.color
                                    : Colors.white,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                isFinished
                                    ? 'Year Complete'
                                    : 'Continue Reading',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: isFinished
                                      ? theme.textTheme.bodyMedium?.color
                                      : Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              IconAction(
                label: 'Log a completed reading cycle',
                onTap: _confirmAddCycle,
                child: Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: primaryGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: primaryGreen.withValues(alpha: 0.3),
                    ),
                  ),
                  child: const Icon(Icons.add_rounded, color: primaryGreen),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statChip(IconData icon, String label, String value, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : const Color(0xFFF4F6F8),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 12, color: primaryGreen),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: isDark ? Colors.white60 : Colors.grey.shade600,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textDirection: TextDirection.ltr,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressBar(
    double progress,
    Color color,
    int pages,
    int totalPages,
    bool isDark,
  ) {
    final accent2 = Color.lerp(color, Colors.white, 0.3)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: progress),
          duration: const Duration(milliseconds: 700),
          curve: Curves.easeOutCubic,
          builder: (context, value, _) {
            return Row(
              children: [
                Expanded(
                  child: Container(
                    height: 10,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.grey.shade200,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: value,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            gradient: LinearGradient(colors: [color, accent2]),
                            boxShadow: value > 0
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
                  width: 38,
                  child: Text(
                    '${(value * 100).toStringAsFixed(0)}%',
                    textAlign: TextAlign.right,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 5),
        Text(
          '$pages / $totalPages pages',
          textDirection: TextDirection.ltr,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: isDark ? Colors.white70 : Colors.black54,
          ),
        ),
      ],
    );
  }

  // FIXED (Battery/CPU #7): the synchronous replacement for
  // KhatmService.pagesAheadOrBehind() used above — same calculation,
  // just reading _activeYear's fields directly instead of going through
  // an async Hive lookup for data this screen already has in hand.
  int get _pagesAheadOrBehind {
    final active = _activeYear;
    if (active == null) return 0;

    final today = DateTime.now();
    final daysElapsed = today.isBefore(active.startDate)
        ? 0
        : today.difference(active.startDate).inDays + 1;

    final expectedPages = daysElapsed * active.pagesPerDay;
    final actualPages =
        (active.completedCycles * cyclePages) + active.pagesReadTotal;

    return actualPages -
        expectedPages.clamp(0, cyclePages * active.targetCompletions);
  }

  Widget _noPlanCard(ThemeData theme, bool isDark) {
    final now = DateTime.now().year;

    final hasCurrentYearPlan =
        (_activeYear != null && _activeYear!.year == now) ||
        _history.any((y) => y.year == now);

    bool currentYearFinished = false;
    if (_activeYear != null && _activeYear!.year == now) {
      final totalPagesInYear = _activeYear!.targetCompletions * cyclePages;
      final pagesReadInYear =
          (_activeYear!.completedCycles * cyclePages) +
          _activeYear!.pagesReadTotal;
      currentYearFinished = pagesReadInYear >= totalPagesInYear;
    }

    final canCreatePlan = !hasCurrentYearPlan || currentYearFinished;

    return _card(
      theme: theme,
      isDark: isDark,
      child: Column(
        children: [
          const SizedBox(height: 4),
          SizedBox(
            width: 140,
            height: 140,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 140,
                  height: 140,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: primaryGreen.withValues(alpha: 0.05),
                  ),
                ),
                Container(
                  width: 102,
                  height: 102,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: primaryGreen.withValues(alpha: 0.09),
                  ),
                ),
                Container(
                  width: 70,
                  height: 70,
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
                    Icons.track_changes_rounded,
                    color: Colors.white,
                    size: 32,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'No active Khatm plan',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: theme.textTheme.bodyLarge?.color,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            canCreatePlan
                ? 'Create a yearly plan to track your Qur\'an reading.'
                : 'You already have a Khatm record for $now. Finish or delete it to start a new one.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.55),
              fontSize: 13.5,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: Tooltip(
              message: canCreatePlan
                  ? 'Create a new plan'
                  : 'Finish or delete the current year record first.',
              child: Opacity(
                opacity: canCreatePlan ? 1 : 0.55,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: canCreatePlan ? _brandGradient : null,
                    color: canCreatePlan
                        ? null
                        : (isDark ? Colors.white12 : Colors.grey.shade200),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: canCreatePlan
                        ? [
                            BoxShadow(
                              color: primaryGreen.withValues(alpha: 0.3),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: canCreatePlan ? _configurePlan : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.add_rounded,
                              size: 20,
                              color: canCreatePlan
                                  ? Colors.white
                                  : theme.textTheme.bodyMedium?.color,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Create Plan',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                                color: canCreatePlan
                                    ? Colors.white
                                    : theme.textTheme.bodyMedium?.color,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _historySection(ThemeData theme, bool isDark) {
    if (_history.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: primaryGreen.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.history_rounded,
                  size: 28,
                  color: primaryGreen.withValues(alpha: 0.5),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'No previous years yet',
                style: TextStyle(
                  color: theme.textTheme.bodyMedium?.color?.withValues(
                    alpha: 0.55,
                  ),
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final dateFmt = DateFormat('MMM d, y');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 12, top: 4),
          child: Row(
            children: [
              Container(
                width: 4,
                height: 16,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [primaryGreen, secondaryGreen],
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'History',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: theme.textTheme.bodyLarge?.color,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: primaryGreen.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${_history.length}',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                    color: primaryGreen,
                  ),
                ),
              ),
            ],
          ),
        ),
        ..._history.asMap().entries.map((entry) {
          final index = entry.key;
          final y = entry.value;
          final expanded = _expandedYears.contains(y.year);

          final pagesReadInYear =
              (y.completedCycles * cyclePages) + y.pagesReadTotal;
          final totalTargetPages = y.targetCompletions * cyclePages;
          final yearProgress = (pagesReadInYear / totalTargetPages)
              .clamp(0, 1)
              .toDouble();
          final completed = pagesReadInYear >= totalTargetPages;
          final accent = completed ? _gold : Colors.indigo.shade600;

          return TweenAnimationBuilder<double>(
            key: ValueKey('history_${y.year}'),
            tween: Tween(begin: 0, end: 1),
            duration: Duration(milliseconds: 300 + (index.clamp(0, 6) * 40)),
            curve: Curves.easeOutCubic,
            builder: (context, t, child) => Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, (1 - t) * 14),
                child: child,
              ),
            ),
            child: _card(
              theme: theme,
              isDark: isDark,
              accent: accent,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  expanded
                      ? _expandedYears.remove(y.year)
                      : _expandedYears.add(y.year);
                });
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          gradient: completed
                              ? const LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [_gold, Color(0xFFF2C94C)],
                                )
                              : null,
                          color: completed
                              ? null
                              : (isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : Colors.grey.shade100),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Icon(
                          completed
                              ? Icons.emoji_events_rounded
                              : Icons.menu_book_rounded,
                          size: 21,
                          color: completed
                              ? Colors.white
                              : (isDark
                                    ? Colors.white54
                                    : Colors.grey.shade500),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              y.year.toString(),
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 17,
                                color: theme.textTheme.bodyLarge?.color,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              completed
                                  ? 'Completed · ${y.targetCompletions}× khatm'
                                  : '${y.completedCycles}/${y.targetCompletions} cycles',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: completed
                                    ? _gold
                                    : theme.textTheme.bodyMedium?.color
                                          ?.withValues(alpha: 0.55),
                              ),
                            ),
                          ],
                        ),
                      ),
                      AnimatedRotation(
                        turns: expanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(
                          Icons.expand_more_rounded,
                          color: theme.textTheme.bodyMedium?.color?.withValues(
                            alpha: 0.45,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconAction(
                        label: 'Delete khatm record for ${y.year}',
                        onTap: () => _confirmDeleteYear(y.year),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.redAccent.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: const Icon(
                            Icons.delete_outline_rounded,
                            color: Colors.redAccent,
                            size: 17,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _buildProgressBar(
                    yearProgress,
                    accent,
                    pagesReadInYear,
                    totalTargetPages,
                    isDark,
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeOutCubic,
                    child: expanded
                        ? Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Divider(
                                  height: 16,
                                  color: primaryGreen.withValues(alpha: 0.15),
                                ),
                                _row(
                                  Icons.flag_rounded,
                                  'Target Khatms',
                                  y.targetCompletions.toString(),
                                  theme,
                                ),
                                _row(
                                  Icons.speed_rounded,
                                  'Pages / Day',
                                  y.pagesPerDay.toString(),
                                  theme,
                                ),
                                _row(
                                  Icons.loop_rounded,
                                  'Completed Cycles',
                                  y.completedCycles.toString(),
                                  theme,
                                ),
                                _row(
                                  Icons.auto_stories_rounded,
                                  'Pages Read',
                                  y.pagesReadTotal.toString(),
                                  theme,
                                ),
                                _row(
                                  Icons.play_circle_outline_rounded,
                                  'Start Date',
                                  dateFmt.format(y.startDate),
                                  theme,
                                ),
                                if (y.endDate != null)
                                  _row(
                                    Icons.stop_circle_outlined,
                                    'End Date',
                                    dateFmt.format(y.endDate!),
                                    theme,
                                  ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Future<void> _startReading() async {
    final refreshNeeded = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MushafPageScreen(
          storageKey: 'last_read_khatm',
          readingMode: ReadingMode.khatm,
        ),
      ),
    );

    if (refreshNeeded == true) {
      _load();
    }
  }

  Future<void> _configurePlan() async {
    final activeYear = _activeYear;

    if (activeYear != null) {
      final totalPages = activeYear.targetCompletions * 604;
      final pagesDone =
          (activeYear.completedCycles * 604) + activeYear.pagesReadTotal;

      if (pagesDone < totalPages) {
        await showDialog(
          context: context,
          builder: (dialogContext) {
            final theme = Theme.of(dialogContext);
            return AlertDialog(
              backgroundColor: theme.cardColor,

              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              title: Text(
                "Active Plan Exists",
                style: TextStyle(color: theme.textTheme.bodyLarge?.color),
              ), // CHANGED
              content: Text(
                "You already have an active Khatm plan for ${activeYear.year}. You must complete this plan before starting a new one.",
                style: TextStyle(
                  color: theme.textTheme.bodyMedium?.color?.withValues(
                    alpha: 0.7,
                  ),
                ), // CHANGED
              ),
              actions: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryGreen,
                  ),
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text(
                    "OK",
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            );
          },
        );
        return;
      }
    }

    final result = await showGeneralDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Khatm Plan',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (context, anim1, anim2) => const SizedBox.shrink(),
      transitionBuilder: (context, anim, secondaryAnim, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
        return Transform.scale(
          scale: 0.9 + (0.1 * curved.value.clamp(0.0, 1.0)),
          child: Opacity(
            opacity: anim.value.clamp(0.0, 1.0),
            child: _KhatmPlanDialog(
              initialCycles: activeYear?.targetCompletions.toString() ?? '',
            ),
          ),
        );
      },
    );

    if (result != null) {
      final cycles = result["cycles"];
      final startFromYearStart = result["startFromYearStart"];

      if (cycles != null && cycles > 0) {
        await _service.startYear(
          DateTime.now().year,
          cycles,
          startFromYearStart: startFromYearStart,
        );
        await _load();
      }
    }
  }

  Widget _card({
    required Widget child,
    required ThemeData theme,
    required bool isDark,
    Color accent = primaryGreen,
    VoidCallback? onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: isDark ? 0.12 : 0.09),
            blurRadius: 18,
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
          child: Stack(
            children: [
              // accent strip on the left edge
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 5,
                child: Container(color: accent),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 18, 18, 18),
                child: child,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(IconData icon, String label, String value, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 15, color: primaryGreen),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: theme.textTheme.bodyMedium?.color?.withValues(
                  alpha: 0.6,
                ),
                fontSize: 13,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: theme.textTheme.bodyLarge?.color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Restyled Khatm plan creation/edit dialog.
class _KhatmPlanDialog extends StatefulWidget {
  final String initialCycles;

  const _KhatmPlanDialog({required this.initialCycles});

  @override
  State<_KhatmPlanDialog> createState() => _KhatmPlanDialogState();
}

class _KhatmPlanDialogState extends State<_KhatmPlanDialog> {
  late final TextEditingController _controller;
  bool _startFromYearStart = false;

  static const List<int> _presets = [1, 2, 3, 5, 12];

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialCycles);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // FIXED (bug #12): was missing an upper bound entirely — nothing stopped
  // an absurd value like "999999" completions/year, which flows straight
  // into pagesPerDay = ceil(604 * targetCompletions / remainingDays) in
  // KhatmService.startYear. 99 (roughly a full Qur'an every 3-4 days) is
  // already far beyond realistic use.
  static const int _maxCyclesPerYear = 99;

  int? get _parsedCycles => int.tryParse(_controller.text.trim());

  bool get _canSubmit {
    final cycles = _parsedCycles;
    return cycles != null && cycles > 0 && cycles <= _maxCyclesPerYear;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final fieldFill = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFFF4F6F8);
    final textColor = theme.textTheme.bodyLarge?.color;

    Widget label(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 13,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [primaryGreen, secondaryGreen],
              ),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            t,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: textColor,
            ),
          ),
        ],
      ),
    );

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.15),
              blurRadius: 30,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── Header ──
              Container(
                padding: const EdgeInsets.fromLTRB(20, 20, 12, 16),
                decoration: const BoxDecoration(
                  gradient: _brandGradient,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.track_changes_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Khatm Plan',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close,
                          color: Colors.white,
                          size: 18,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label('Completions per year'),
                    TextField(
                      controller: _controller,
                      keyboardType: TextInputType.number,
                      // keyboardType only hints which soft keyboard to show;
                      // digitsOnly is the actual guard against pastes.
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(2),
                      ],
                      onChanged: (_) => setState(() {}),
                      cursorColor: primaryGreen,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: textColor,
                      ),
                      decoration: InputDecoration(
                        hintText: 'e.g. 1, 2, 3...',
                        hintStyle: TextStyle(
                          color: theme.textTheme.bodyMedium?.color?.withValues(
                            alpha: 0.35,
                          ),
                        ),
                        errorText: _controller.text.isNotEmpty && !_canSubmit
                            ? 'Enter 1-$_maxCyclesPerYear'
                            : null,
                        filled: true,
                        fillColor: fieldFill,
                        prefixIcon: const Icon(
                          Icons.repeat_rounded,
                          color: primaryGreen,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide(
                            color: primaryGreen.withValues(alpha: 0.5),
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final p in _presets)
                          GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _controller.text = '$p');
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                gradient: _parsedCycles == p
                                    ? _brandGradient
                                    : null,
                                color: _parsedCycles == p
                                    ? null
                                    : primaryGreen.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Text(
                                '$p×',
                                textDirection: TextDirection.ltr,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: _parsedCycles == p
                                      ? Colors.white
                                      : primaryGreen,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    label('Start counting from'),
                    Row(
                      children: [
                        Expanded(
                          child: _optionTile(
                            Icons.calendar_month_rounded,
                            'January 1st',
                            true,
                            isDark,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _optionTile(
                            Icons.today_rounded,
                            'Today',
                            false,
                            isDark,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // ── Buttons ──
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(context),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          side: BorderSide(
                            color: isDark
                                ? Colors.white24
                                : Colors.grey.shade300,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: Text(
                          'Cancel',
                          style: TextStyle(
                            color: theme.textTheme.bodyMedium?.color
                                ?.withValues(alpha: 0.7),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 200),
                        opacity: _canSubmit ? 1 : 0.5,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: _canSubmit ? _brandGradient : null,
                            color: _canSubmit
                                ? null
                                : (isDark
                                      ? Colors.white12
                                      : Colors.grey.shade300),
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: _canSubmit
                                ? [
                                    BoxShadow(
                                      color: primaryGreen.withValues(
                                        alpha: 0.3,
                                      ),
                                      blurRadius: 12,
                                      offset: const Offset(0, 5),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: _canSubmit
                                  ? () => Navigator.pop(context, {
                                      "cycles": _parsedCycles!,
                                      "startFromYearStart": _startFromYearStart,
                                    })
                                  : null,
                              child: const Padding(
                                padding: EdgeInsets.symmetric(vertical: 14),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.check_rounded,
                                      color: Colors.white,
                                      size: 19,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'Save',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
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
      ),
    );
  }

  Widget _optionTile(IconData icon, String label, bool value, bool isDark) {
    final selected = _startFromYearStart == value;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _startFromYearStart = value);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          gradient: selected ? _brandGradient : null,
          color: selected
              ? null
              : (isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : const Color(0xFFF4F6F8)),
          borderRadius: BorderRadius.circular(16),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: primaryGreen.withValues(alpha: 0.3),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Column(
          children: [
            Icon(
              icon,
              size: 22,
              color: selected
                  ? Colors.white
                  : (isDark ? Colors.white54 : Colors.grey.shade500),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: selected
                    ? Colors.white
                    : (isDark ? Colors.white60 : Colors.grey.shade600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String subtitle;

  const _Header({required this.subtitle});

  @override
  Widget build(BuildContext context) {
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
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
        boxShadow: [
          BoxShadow(
            color: primaryGreen.withValues(alpha: 0.28),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
        child: Stack(
          children: [
            Positioned(right: -30, top: -50, child: circle(140, 0.08)),
            Positioned(left: -24, bottom: -56, child: circle(120, 0.06)),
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
                          'Qur\'an Khatm',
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
                              onPressed: () => Navigator.of(context).maybePop(),
                            ),
                          ),
                      ],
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
                                'Your Khatm Journey',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 26,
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
                                child: Text(
                                  subtitle,
                                  style: const TextStyle(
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
}
