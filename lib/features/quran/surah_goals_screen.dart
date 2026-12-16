import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive/hive.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:quran/quran.dart' as quran;
import 'package:saleti/features/quran/khatm_screen.dart';
import 'package:saleti/utils/date_helpers.dart';
import 'package:saleti/utils/surah_goal_service.dart';
import 'package:saleti/features/quran/mushaf_page_screen.dart';
import 'package:saleti/data/surah_pages.dart';
import 'package:saleti/utils/hold_to_delete_button.dart';
import 'package:saleti/widgets/icon_action.dart';
import 'package:saleti/widgets/tap_scale.dart';
part 'surah_goals_screen.g.dart';

@HiveType(typeId: 30)
class SurahGoal extends HiveObject {
  @HiveField(0)
  int surahNumber;

  @HiveField(1)
  String surahName;

  @HiveField(2)
  int targetCount;

  // FIXED (polish #4): defaultValue added to the two fields below that
  // can plausibly be missing from an older record — completedCount
  // already defaulted to 0 in this class's own constructor; label is
  // `required` here (every goal created through the app always has one)
  // but still needs a safe fallback for Hive specifically, in case it
  // was added after this class's initial release — without one,
  // hive_generator's bare `fields[N] as T` throws reading any record
  // written before that field existed.
  @HiveField(3, defaultValue: 0)
  int completedCount;

  @HiveField(4)
  DateTime? deadline;

  @HiveField(5, defaultValue: '')
  String label;

  SurahGoal({
    required this.surahNumber,
    required this.surahName,
    required this.targetCount,
    this.completedCount = 0,
    this.deadline,
    required this.label,
  });

  bool get isExpired =>
      !isCompleted && deadline != null && DateTime.now().isAfter(deadline!);

  bool get isCompleted => completedCount >= targetCount;

  double get progress => targetCount == 0 ? 0 : completedCount / targetCount;
}

const Color primaryGreen = Color(0xFF1FA45B);
const Color secondaryGreen = Color(0xFF4FC3A1);

const Color _gold = Color(0xFFE0A526);

const LinearGradient _brandGradient = LinearGradient(
  colors: [primaryGreen, secondaryGreen],
);

class SurahGoalsScreen extends StatefulWidget {
  const SurahGoalsScreen({super.key});

  @override
  State<SurahGoalsScreen> createState() => _SurahGoalsScreenState();
}

class _SurahGoalsScreenState extends State<SurahGoalsScreen>
    with SingleTickerProviderStateMixin {
  final SurahGoalService _service = SurahGoalService();

  List<SurahGoal> _goals = [];

  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadGoals();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadGoals() async {
    final goals = await _service.getGoals();
    // FIXED (Battery/CPU #7): called from initState, _confirmDelete, and
    // _addGoal — in every case the screen can be gone (navigated away
    // from) by the time this Hive read resolves. One check here covers
    // all three call sites.
    if (!mounted) return;
    setState(() {
      _goals = goals;
    });
  }

  Future<void> _confirmDelete(SurahGoal goal) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context); // fresh, tied to the dialog
        return AlertDialog(
          backgroundColor: theme.cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            "Delete Goal?",
            style: TextStyle(color: theme.textTheme.bodyLarge?.color),
          ), // CHANGED
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "Are you sure you want to delete the goal for ${goal.surahName}?",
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
              child: const Text("Cancel"),
            ),
            const SizedBox(width: 8),
            HoldToDeleteButton(onConfirmed: () => Navigator.pop(context, true)),
          ],
        );
      },
    );

    if (confirmed == true) {
      await _service.deleteGoal(goal);
      await _loadGoals();
    }
  }

  List<SurahGoal> get _activeGoals =>
      _goals.where((g) => !g.isCompleted && !g.isExpired).toList();

  List<SurahGoal> get _completedGoals =>
      _goals.where((g) => g.isCompleted).toList();

  List<SurahGoal> get _expiredGoals =>
      _goals.where((g) => g.isExpired && !g.isCompleted).toList();

  Future<void> _addGoal() async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => const _AddSurahGoalDialog(),
    );

    if (result == null) return;

    await _service.addGoal(
      result['surahNumber'],
      result['surahName'],
      result['targetCount'],
      deadline: result['deadline'],
      label: result['label'],
    );

    await _loadGoals();
  }

  Widget _goalCard(SurahGoal goal, int index, ThemeData theme, bool isDark) {
    final progress = goal.progress.clamp(0.0, 1.0);
    final Color accent = goal.isCompleted
        ? _gold
        : goal.isExpired
        ? Colors.redAccent
        : primaryGreen;
    final Color accent2 = goal.isCompleted
        ? const Color(0xFFF2C94C)
        : goal.isExpired
        ? const Color(0xFFFF8A80)
        : secondaryGreen;

    final IconData statusIcon = goal.isCompleted
        ? Icons.emoji_events_rounded
        : goal.isExpired
        ? Icons.timer_off_rounded
        : Icons.local_fire_department_rounded;
    final String statusText = goal.isCompleted
        ? 'Completed'
        : goal.isExpired
        ? 'Expired'
        : 'In progress';

    String? buildDeadlineIndicator(SurahGoal goal) {
      if (goal.deadline == null || goal.isCompleted) return null;

      final now = DateTime.now();
      final daysLeft =
          goal.deadline!
              .difference(DateTime(now.year, now.month, now.day))
              .inDays +
          1;

      if (daysLeft <= 0) return "Deadline passed";

      final remaining = goal.targetCount - goal.completedCount;
      if (remaining <= 0) return null;

      if (remaining >= daysLeft) {
        final perDay = (remaining / daysLeft).ceil();
        return "$perDay time${perDay > 1 ? 's' : ''} per day";
      }

      final everyDays = (daysLeft / remaining).ceil();
      return "1 time every $everyDays day${everyDays > 1 ? 's' : ''}";
    }

    final deadlineIndicator = buildDeadlineIndicator(goal);

    Future<void> openReader() async {
      final int startPage = surahStartPages[goal.surahNumber] ?? 1;
      final int endPage = surahEndPages[goal.surahNumber] ?? 604;

      final result = await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => MushafPageScreen(
            startPage: startPage,
            endPage: endPage,
            readingMode: ReadingMode.goal,
            storageKey: 'last_read_goals',
            surahGoal: goal,
          ),
        ),
      );
      if (result == true) _loadGoals();
    }

    Future<void> markOneDone() async {
      HapticFeedback.selectionClick();
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          final dialogTheme = Theme.of(dialogContext);
          return AlertDialog(
            backgroundColor: dialogTheme.cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            icon: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: primaryGreen.withValues(alpha: 0.12),
              ),
              child: const Icon(
                Icons.check_circle_outline_rounded,
                color: primaryGreen,
                size: 30,
              ),
            ),
            title: Text(
              'Confirm Recitation',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: dialogTheme.textTheme.bodyLarge?.color,
              ),
            ),
            content: Text(
              'Did you finish reciting ${goal.surahName}?',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: dialogTheme.textTheme.bodyMedium?.color?.withValues(
                  alpha: 0.7,
                ),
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
                child: const Text(
                  'Yes',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          );
        },
      );

      if (confirm == true) {
        await _service.incrementProgress(goal);
        await _loadGoals();
      }
    }

    final canAct = !goal.isCompleted && !goal.isExpired;

    return TweenAnimationBuilder<double>(
      key: ValueKey('goal_${goal.surahNumber}_${goal.label}'),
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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Title row ──
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [accent, accent2],
                    ),
                    borderRadius: BorderRadius.circular(15),
                    boxShadow: [
                      BoxShadow(
                        color: accent.withValues(alpha: 0.3),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Text(
                    '${goal.surahNumber}',
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        goal.surahName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: theme.textTheme.bodyLarge?.color,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Icon(statusIcon, size: 14, color: accent),
                          const SizedBox(width: 4),
                          Text(
                            statusText,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconAction(
                  label: 'Delete goal for ${goal.surahName}',
                  onTap: () => _confirmDelete(goal),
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

            const SizedBox(height: 14),

            // ── Stats ──
            Row(
              children: [
                Expanded(
                  child: _statChip(
                    Icons.flag_rounded,
                    'Target',
                    '${goal.targetCount}×',
                    isDark,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _statChip(
                    Icons.check_circle_rounded,
                    'Done',
                    '${goal.completedCount}×',
                    isDark,
                  ),
                ),
                if (goal.deadline != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: _statChip(
                      Icons.event_rounded,
                      'Deadline',
                      DateFormat('MMM d, y').format(goal.deadline!),
                      isDark,
                    ),
                  ),
                ],
              ],
            ),

            if (deadlineIndicator != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: Colors.blueGrey.withValues(
                    alpha: isDark ? 0.18 : 0.08,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: isDark
                          ? Colors.blueGrey.shade200
                          : Colors.blueGrey,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      deadlineIndicator,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? Colors.blueGrey.shade200
                            : Colors.blueGrey,
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 16),

            // ── Progress ──
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: progress),
              duration: const Duration(milliseconds: 800),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) {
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
                                gradient: LinearGradient(
                                  colors: [accent, accent2],
                                ),
                                boxShadow: value > 0
                                    ? [
                                        BoxShadow(
                                          color: accent.withValues(alpha: 0.35),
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
                          color: accent,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),

            const SizedBox(height: 16),

            // ── Actions ──
            Row(
              children: [
                Expanded(
                  child: Opacity(
                    opacity: goal.isCompleted ? 0.55 : 1,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: goal.isCompleted ? null : _brandGradient,
                        color: goal.isCompleted
                            ? (isDark ? Colors.white12 : Colors.grey.shade200)
                            : null,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: goal.isCompleted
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
                          onTap: goal.isCompleted ? null : openReader,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  goal.isCompleted
                                      ? Icons.check_rounded
                                      : Icons.menu_book_rounded,
                                  size: 19,
                                  color: goal.isCompleted
                                      ? theme.textTheme.bodyMedium?.color
                                      : Colors.white,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  goal.isCompleted ? 'Completed' : 'Read',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: goal.isCompleted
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
                  label: goal.isCompleted
                      ? '${goal.surahName} goal already completed'
                      : goal.isExpired
                      ? '${goal.surahName} goal expired'
                      : 'Mark one recitation of ${goal.surahName} complete',
                  onTap: canAct ? markOneDone : () {},
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: canAct
                          ? primaryGreen.withValues(alpha: 0.12)
                          : (isDark
                                ? Colors.white.withValues(alpha: 0.06)
                                : Colors.grey.shade100),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: canAct
                            ? primaryGreen.withValues(alpha: 0.3)
                            : Colors.transparent,
                      ),
                    ),
                    child: Icon(
                      Icons.add_rounded,
                      color: canAct
                          ? primaryGreen
                          : (isDark ? Colors.white38 : Colors.grey.shade400),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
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

  Widget _card({
    required Widget child,
    required ThemeData theme,
    required bool isDark,
    Color accent = primaryGreen,
  }) {
    return Container(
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
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Container(
          color: theme.cardColor,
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
                padding: const EdgeInsets.fromLTRB(21, 16, 16, 16),
                child: child,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _goalsList(
    List<SurahGoal> goals, {
    required int tabIndex,
    required ThemeData theme,
    required bool isDark,
  }) {
    if (goals.isEmpty) {
      return _emptyState(tabIndex, theme);
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      itemCount: goals.length,
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: _goalCard(goals[i], i, theme, isDark),
      ),
    );
  }

  Widget _emptyState(int tabIndex, ThemeData theme) {
    final config = switch (tabIndex) {
      0 => (
        Icons.flag_rounded,
        'No active goals',
        'Set a target and start tracking your recitation.',
      ),
      1 => (
        Icons.emoji_events_rounded,
        'No completed goals yet',
        'Finished goals will show up here.',
      ),
      _ => (
        Icons.timer_off_rounded,
        'No expired goals',
        'Goals that pass their deadline appear here.',
      ),
    };

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 150,
              height: 150,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 150,
                    height: 150,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: primaryGreen.withValues(alpha: 0.05),
                    ),
                  ),
                  Container(
                    width: 110,
                    height: 110,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: primaryGreen.withValues(alpha: 0.09),
                    ),
                  ),
                  Container(
                    width: 74,
                    height: 74,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [primaryGreen, secondaryGreen],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: primaryGreen.withValues(alpha: 0.35),
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Icon(config.$1, color: Colors.white, size: 34),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Text(
              config.$2,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 18,
                color: theme.textTheme.bodyLarge?.color,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              config.$3,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: theme.textTheme.bodyMedium?.color?.withValues(
                  alpha: 0.55,
                ),
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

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
            _Header(
              onAdd: _addGoal,
              goalCount: _goals.length,
              activeCount: _activeGoals.length,
              completedCount: _completedGoals.length,
            ),
            _tabBar(theme, isDark),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _goalsList(
                    _activeGoals,
                    tabIndex: 0,
                    theme: theme,
                    isDark: isDark,
                  ),
                  _goalsList(
                    _completedGoals,
                    tabIndex: 1,
                    theme: theme,
                    isDark: isDark,
                  ),
                  _goalsList(
                    _expiredGoals,
                    tabIndex: 2,
                    theme: theme,
                    isDark: isDark,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabBar(ThemeData theme, bool isDark) {
    final labels = ['Active', 'Completed', 'Expired'];
    final counts = [
      _activeGoals.length,
      _completedGoals.length,
      _expiredGoals.length,
    ];

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: primaryGreen.withValues(alpha: isDark ? 0.2 : 0.1),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth / 3;
          return AnimatedBuilder(
            animation: _tabController.animation!,
            builder: (context, _) {
              final v = _tabController.animation!.value;
              return SizedBox(
                height: 44,
                child: Stack(
                  children: [
                    Positioned(
                      left: v * w,
                      top: 0,
                      bottom: 0,
                      width: w,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: _brandGradient,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: primaryGreen.withValues(alpha: 0.3),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Row(
                      children: List.generate(3, (i) {
                        final selection = (1 - (v - i).abs()).clamp(0.0, 1.0);
                        final fg = Color.lerp(
                          isDark ? Colors.white60 : Colors.grey.shade600,
                          Colors.white,
                          selection,
                        );
                        return Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              _tabController.animateTo(i);
                            },
                            child: Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    labels[i],
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: fg,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Color.lerp(
                                        primaryGreen.withValues(alpha: 0.12),
                                        Colors.white.withValues(alpha: 0.25),
                                        selection,
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '${counts[i]}',
                                      textDirection: TextDirection.ltr,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: Color.lerp(
                                          primaryGreen,
                                          Colors.white,
                                          selection,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final VoidCallback onAdd;
  final int goalCount;
  final int activeCount;
  final int completedCount;

  const _Header({
    required this.onAdd,
    required this.goalCount,
    required this.activeCount,
    required this.completedCount,
  });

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

    final subtitle = goalCount == 0
        ? 'Track your Surah recitation goals'
        : '$activeCount active  ·  $completedCount completed';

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
                  SizedBox(
                    height: kToolbarHeight,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Text(
                          'Surah Goals',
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
                                'Your Goals',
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
                        IconAction(
                          label: 'Add a new surah goal',
                          onTap: () {
                            HapticFeedback.selectionClick();
                            onAdd();
                          },
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white30),
                            ),
                            child: const Icon(
                              Icons.add_rounded,
                              color: Colors.white,
                              size: 22,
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
}

class _AddSurahGoalDialog extends StatefulWidget {
  const _AddSurahGoalDialog();

  @override
  State<_AddSurahGoalDialog> createState() => _AddSurahGoalDialogState();
}

class _AddSurahGoalDialogState extends State<_AddSurahGoalDialog> {
  int? _selectedSurah;
  final TextEditingController _targetController = TextEditingController();
  DateTime? _deadline;
  final TextEditingController _labelController = TextEditingController();

  final List<Map<String, dynamic>> _surahs = List.generate(
    114,
    (i) => {"number": i + 1, "name": quran.getSurahName(i + 1)},
  );

  static const List<int> _presets = [1, 3, 7, 10, 33];

  // FIXED (Battery/CPU #7): neither controller was ever disposed — every
  // time this dialog opened and closed, two TextEditingControllers (and
  // their underlying platform text-input bindings) leaked. The dialog
  // itself is short-lived, so this never crashed anything outright, but
  // it's a real, fully avoidable leak that adds up over a reading
  // session with many added goals.
  @override
  void dispose() {
    _targetController.dispose();
    _labelController.dispose();
    super.dispose();
  }

  Future<void> _pickDeadline() async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime.now(),
      lastDate: DateTime(2100),
      // FIXED (polish #7): only the date matters here (showDatePicker
      // ignores time-of-day), but addDays is used everywhere else this
      // pattern appeared, for consistency.
      initialDate: addDays(DateTime.now(), 7),
    );

    // FIXED (Battery/CPU #7): showDatePicker's await can outlive this
    // dialog — e.g. the user backgrounds the app, or otherwise closes
    // this dialog, while the picker is still up. Calling setState after
    // that throws on an unmounted State.
    if (!mounted) return;

    if (picked != null) {
      setState(() {
        _deadline = picked;
        _labelController.text = _buildLabel();
      });
    }
  }

  String _buildLabel() {
    if (_selectedSurah == null) return "";
    final surah = _surahs.firstWhere((s) => s["number"] == _selectedSurah);
    if (_deadline == null) return surah["name"];
    final d = _deadline!;
    final date =
        "${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";
    return "${surah["name"]} · $date";
  }

  void _submit() {
    // FIXED (bug #12): _canSubmit already guards the button, but _submit
    // can still be reached other ways (e.g. a text field's submit
    // action), so this re-validates rather than trusting the caller.
    final target = _parsedTarget;
    if (_selectedSurah == null ||
        target == null ||
        target <= 0 ||
        _labelController.text.trim().isEmpty) {
      return;
    }
    final surah = _surahs.firstWhere((s) => s["number"] == _selectedSurah);
    HapticFeedback.selectionClick();
    Navigator.pop(context, {
      "surahNumber": surah["number"],
      "surahName": surah["name"],
      "targetCount": target,
      "deadline": _deadline,
      "label": _labelController.text.trim(),
    });
  }

  Future<void> _pickSurah() async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _SurahSearchDialog(surahs: _surahs),
    );

    // FIXED (Battery/CPU #7): same reasoning as _pickDeadline above —
    // this dialog can be gone by the time the nested search dialog's
    // await resolves.
    if (!mounted) return;

    if (result != null) {
      setState(() {
        _selectedSurah = result["number"];
        _labelController.text = _buildLabel();
      });
    }
  }

  int? get _parsedTarget => int.tryParse(_targetController.text.trim());

  // FIXED (bug #12): was `_targetController.text.trim().isNotEmpty` — any
  // non-numeric paste made _submit()'s int.parse throw, and "0" (or a
  // negative number, if a hardware keyboard or paste got one past the
  // digits-only formatter added below) passed this check straight through.
  // isCompleted is `completedCount >= targetCount`, so a target of 0
  // marked the goal complete the instant it was created.
  bool get _canSubmit {
    final target = _parsedTarget;
    return _selectedSurah != null && target != null && target > 0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final fieldFill = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFFF4F6F8);
    final textColor = theme.textTheme.bodyLarge?.color;
    final muted = theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.55);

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

    final selectedName = _selectedSurah == null
        ? null
        : _surahs.firstWhere((s) => s["number"] == _selectedSurah)["name"]
              as String;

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
                        Icons.flag_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        "New Surah Goal",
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
                    // ── Surah ──
                    label('Surah'),
                    TapScale(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _pickSurah();
                      },
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: fieldFill,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: _selectedSurah != null
                                ? primaryGreen.withValues(alpha: 0.4)
                                : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                gradient: _selectedSurah != null
                                    ? _brandGradient
                                    : null,
                                color: _selectedSurah == null
                                    ? primaryGreen.withValues(alpha: 0.12)
                                    : null,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: _selectedSurah == null
                                  ? const Icon(
                                      Icons.menu_book_rounded,
                                      color: primaryGreen,
                                      size: 19,
                                    )
                                  : Text(
                                      '$_selectedSurah',
                                      textDirection: TextDirection.ltr,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                selectedName ?? "Select Surah",
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: _selectedSurah == null
                                      ? muted
                                      : textColor,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: isDark
                                  ? Colors.white24
                                  : Colors.grey.shade400,
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    // ── Target ──
                    label('Target count'),
                    TextField(
                      controller: _targetController,
                      keyboardType: TextInputType.number,
                      // keyboardType only hints which soft keyboard to show;
                      // digitsOnly is the actual guard against pastes.
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(3),
                      ],
                      onChanged: (_) => setState(() {}),
                      cursorColor: primaryGreen,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: textColor,
                      ),
                      decoration: InputDecoration(
                        hintText: "e.g. 3",
                        hintStyle: TextStyle(
                          color: theme.textTheme.bodyMedium?.color?.withValues(
                            alpha: 0.35,
                          ),
                        ),
                        errorText:
                            _targetController.text.isNotEmpty && !_canSubmit
                            ? 'Enter a number of 1 or more'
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
                              setState(() => _targetController.text = '$p');
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                gradient: _parsedTarget == p
                                    ? _brandGradient
                                    : null,
                                color: _parsedTarget == p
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
                                  color: _parsedTarget == p
                                      ? Colors.white
                                      : primaryGreen,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),

                    const SizedBox(height: 18),

                    // ── Deadline ──
                    label('Deadline (optional)'),
                    TapScale(
                      onTap: _pickDeadline,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: fieldFill,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: _deadline != null
                                ? primaryGreen.withValues(alpha: 0.4)
                                : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: primaryGreen.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.calendar_today_rounded,
                                color: primaryGreen,
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _deadline == null
                                    ? "No deadline"
                                    : DateFormat(
                                        'EEE, MMM d, y',
                                      ).format(_deadline!),
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: _deadline == null ? muted : textColor,
                                ),
                              ),
                            ),
                            if (_deadline == null)
                              const Text(
                                "Pick date",
                                style: TextStyle(
                                  color: primaryGreen,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              )
                            else
                              GestureDetector(
                                onTap: () => setState(() {
                                  _deadline = null;
                                  _labelController.text = _buildLabel();
                                }),
                                child: Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    color: Colors.redAccent.withValues(
                                      alpha: 0.12,
                                    ),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.close_rounded,
                                    size: 15,
                                    color: Colors.redAccent,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),

                    if (_selectedSurah != null &&
                        _labelController.text.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: primaryGreen.withValues(
                            alpha: isDark ? 0.15 : 0.08,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.label_rounded,
                              size: 16,
                              color: primaryGreen,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _labelController.text,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: textColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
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
                          "Cancel",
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
                              onTap: _canSubmit ? _submit : null,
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
                                      "Add Goal",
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
}

class _SurahSearchDialog extends StatefulWidget {
  final List<Map<String, dynamic>> surahs;

  const _SurahSearchDialog({required this.surahs});

  @override
  State<_SurahSearchDialog> createState() => _SurahSearchDialogState();
}

class _SurahSearchDialogState extends State<_SurahSearchDialog> {
  String _query = "";

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final q = _query.trim().toLowerCase();

    final filtered = widget.surahs
        .where(
          (s) =>
              (s["name"] as String).toLowerCase().contains(q) ||
              '${s["number"]}'.contains(q),
        )
        .toList();

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 60),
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── Gradient header ──
            Container(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 16),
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
                      Icons.menu_book_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      "Select Surah",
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

            // ── Search ──
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Container(
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : const Color(0xFFF4F6F8),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: TextField(
                  autofocus: true,
                  cursorColor: primaryGreen,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: theme.textTheme.bodyLarge?.color,
                  ),
                  decoration: InputDecoration(
                    hintText: "Search by name or number",
                    hintStyle: TextStyle(
                      color: theme.textTheme.bodyMedium?.color?.withValues(
                        alpha: 0.4,
                      ),
                    ),
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: primaryGreen,
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
            ),
            const SizedBox(height: 4),

            // Flexible + maxHeight lets the list use whatever space is
            // actually left when the keyboard is open.
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.45,
                ),
                child: filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.search_off_rounded,
                                size: 36,
                                color: primaryGreen.withValues(alpha: 0.4),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                "No results found",
                                style: TextStyle(
                                  color: theme.textTheme.bodyMedium?.color
                                      ?.withValues(alpha: 0.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final surah = filtered[index];
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  Navigator.pop(context, surah);
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: primaryGreen.withValues(
                                            alpha: isDark ? 0.18 : 0.10,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Text(
                                          "${surah['number']}",
                                          textDirection: TextDirection.ltr,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: primaryGreen,
                                            fontSize: 12.5,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          surah['name'],
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14.5,
                                            color: theme
                                                .textTheme
                                                .bodyLarge
                                                ?.color,
                                          ),
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: isDark
                                            ? Colors.white24
                                            : Colors.grey.shade400,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}
