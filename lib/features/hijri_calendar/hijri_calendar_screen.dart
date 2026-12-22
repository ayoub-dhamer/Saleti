import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:hijri/hijri_calendar.dart';
import 'package:saleti/utils/religious_settings.dart';
import 'package:flutter/services.dart';
import 'package:saleti/widgets/icon_action.dart';

class HijriCalendarScreen extends StatefulWidget {
  const HijriCalendarScreen({super.key});

  @override
  State<HijriCalendarScreen> createState() => _HijriCalendarScreenState();
}

class _HijriCalendarScreenState extends State<HijriCalendarScreen> {
  late HijriCalendar _selectedHijri;
  DateTime _focusedDay = DateTime.now();
  DateTime? _selectedDay;

  // FIXED (polish #3): was a hard-coded DateTime(2020)/DateTime(2030) —
  // DateTime(2030) defaults month/day to 1/1, so lastDay was literally
  // January 1st, 2030: the calendar already couldn't navigate into the
  // rest of that year, let alone "break starting 2031" as originally
  // flagged. A window anchored to today's year never goes stale.
  final DateTime _firstDay = DateTime(DateTime.now().year - 10);
  final DateTime _lastDay = DateTime(DateTime.now().year + 10, 12, 31);

  static const Color primaryGreen = Color(0xFF1FA45B);
  static const Color secondaryGreen = Color(0xFF4FC3A1);

  static const Color _purple = Color(0xFF6B4EE6);

  static const LinearGradient _brandGradient = LinearGradient(
    colors: [primaryGreen, secondaryGreen],
  );

  static const List<String> _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static const List<String> _weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  @override
  void initState() {
    super.initState();
    _selectedHijri = ReligiousSettings.hijriForDate(_focusedDay);
  }

  final List<Map<String, dynamic>> islamicHolidays = [
    {"month": 1, "day": 1, "name": "Islamic New Year"},
    {"month": 1, "day": 10, "name": "Day of Ashura"},
    {"month": 3, "day": 12, "name": "Mawlid al-Nabi"},
    {"month": 9, "day": 1, "name": "Start of Ramadan"},
    {"month": 9, "day": 27, "name": "Lailat al-Qadr"},
    {"month": 10, "day": 1, "name": "Eid al-Fitr"},
    {"month": 12, "day": 8, "name": "Start of Hajj"},
    {"month": 12, "day": 9, "name": "Day of Arafah"},
    {"month": 12, "day": 10, "name": "Eid al-Adha"},
  ];

  bool _isHoliday(DateTime day) {
    final hijri = ReligiousSettings.hijriForDate(day);
    return islamicHolidays.any(
      (event) => event["day"] == hijri.hDay && event["month"] == hijri.hMonth,
    );
  }

  String? _holidayName(DateTime day) {
    final hijri = ReligiousSettings.hijriForDate(day);
    final match = islamicHolidays.firstWhere(
      (event) => event["day"] == hijri.hDay && event["month"] == hijri.hMonth,
      orElse: () => {},
    );
    return match.isEmpty ? null : match["name"];
  }

  bool get _isViewingCurrentMonth {
    final now = DateTime.now();
    return _focusedDay.year == now.year && _focusedDay.month == now.month;
  }

  void _jumpToToday() {
    final today = DateTime.now();
    setState(() {
      _focusedDay = today;
      _selectedDay = today;
      _selectedHijri = ReligiousSettings.hijriForDate(today);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Column(
          children: [
            _bigHeader(),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Enough room: the calendar stretches so the page fills the
                  // screen exactly, with no scrolling and no empty space.
                  // Very short screens fall back to scrolling.
                  final fill = constraints.maxHeight >= 560;

                  final content = Column(
                    mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
                    children: [
                      _infoCard(theme),
                      const SizedBox(height: 14),
                      if (fill)
                        Expanded(child: _calendarSection(theme, fill: true))
                      else
                        _calendarSection(theme, fill: false),
                      _legend(theme),
                    ],
                  );

                  const padding = EdgeInsets.fromLTRB(14, 16, 14, 16);
                  if (fill) return Padding(padding: padding, child: content);

                  return SingleChildScrollView(
                    padding: padding.copyWith(bottom: 24),
                    child: content,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bigHeader() {
    final top = MediaQuery.of(context).padding.top;
    final theme = Theme.of(context);
    final away = !_isViewingCurrentMonth;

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
                  // Same height and title style as the old AppBar.
                  SizedBox(
                    height: kToolbarHeight,
                    child: Center(
                      child: Text(
                        'Hijri Calendar',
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
                                'Explore Islamic dates',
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
                                  'Tap any date to view its Hijri equivalent',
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
                        const SizedBox(width: 8),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 250),
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: ScaleTransition(scale: anim, child: child),
                          ),
                          child: away
                              ? IconAction(
                                  key: const ValueKey('today'),
                                  label: 'Jump to today',
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    _jumpToToday();
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 11,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(30),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: 0.15,
                                          ),
                                          blurRadius: 10,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.today_rounded,
                                          color: primaryGreen,
                                          size: 18,
                                        ),
                                        SizedBox(width: 6),
                                        Text(
                                          'Today',
                                          style: TextStyle(
                                            color: primaryGreen,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : Container(
                                  key: const ValueKey('cal'),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.18),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white30),
                                  ),
                                  child: const Icon(
                                    Icons.calendar_month_rounded,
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

  // 💜 Info Card — deliberately unchanged, this purple card is a brand accent
  // color independent of theme, same treatment as the green gradient header.
  Widget _infoCard(ThemeData theme) {
    final holiday = _selectedDay != null ? _holidayName(_selectedDay!) : null;
    final greg = _selectedDay ?? DateTime.now();
    final gregText =
        '${_weekdays[greg.weekday - 1]}, ${greg.day} ${_months[greg.month - 1]} ${greg.year}';

    Widget circle(double size, double alpha) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: alpha),
      ),
    );

    return TweenAnimationBuilder<double>(
      key: ValueKey('${_selectedHijri.hDay}-${_selectedHijri.hMonth}'),
      tween: Tween(begin: 0.96, end: 1),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [_purple, Color(0xFF8B6FF0)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(26),
            boxShadow: [
              BoxShadow(
                color: _purple.withValues(alpha: 0.35),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26),
            child: Stack(
              children: [
                Positioned(right: -26, top: -40, child: circle(120, 0.08)),
                Positioned(left: -20, bottom: -44, child: circle(100, 0.06)),
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 68,
                            height: 68,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Text(
                              '${_selectedHijri.hDay}',
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 30,
                                fontWeight: FontWeight.bold,
                                height: 1,
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _selectedHijri.longMonthName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 21,
                                    fontWeight: FontWeight.bold,
                                    height: 1.2,
                                  ),
                                ),
                                Text(
                                  '${_selectedHijri.hYear} AH',
                                  textDirection: TextDirection.ltr,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.85),
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.event_rounded,
                                      size: 13,
                                      color: Colors.white.withValues(
                                        alpha: 0.75,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: Text(
                                        gregText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white.withValues(
                                            alpha: 0.8,
                                          ),
                                          fontSize: 12,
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
                      if (holiday != null && holiday.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.amber.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: Colors.amber.withValues(alpha: 0.5),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.star_rounded,
                                color: Colors.amber,
                                size: 16,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  holiday,
                                  style: const TextStyle(
                                    color: Colors.amber,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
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
              ],
            ),
          ),
        ),
      ),
    );
  }

  // 📅 Calendar
  Widget _calendarSection(ThemeData theme, {required bool fill}) {
    final isDark = theme.brightness == Brightness.dark;
    final bodyTextColor = theme.textTheme.bodyLarge?.color ?? Colors.black87;

    return Container(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 10),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: primaryGreen.withValues(alpha: isDark ? 0.18 : 0.10),
        ),
        boxShadow: [
          BoxShadow(
            color: primaryGreen.withValues(alpha: isDark ? 0.10 : 0.07),
            blurRadius: 18,
            spreadRadius: 1,
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: TableCalendar(
        firstDay: _firstDay,
        lastDay: _lastDay,
        focusedDay: _focusedDay,
        calendarFormat: CalendarFormat.month,
        startingDayOfWeek: StartingDayOfWeek.saturday,
        // Fill mode: always 6 rows, stretched to the space available, so the
        // height never changes from month to month. Otherwise fixed rows.
        shouldFillViewport: fill,
        sixWeekMonthsEnforced: fill,
        rowHeight: 54,
        daysOfWeekHeight: 28,
        selectedDayPredicate: (day) => isSameDay(_selectedDay, day),

        onDaySelected: (selectedDay, focusedDay) {
          HapticFeedback.selectionClick();
          setState(() {
            _selectedDay = selectedDay;
            _focusedDay = focusedDay;
            _selectedHijri = ReligiousSettings.hijriForDate(selectedDay);
          });
        },

        onPageChanged: (focusedDay) {
          setState(() => _focusedDay = focusedDay);
        },

        // TableCalendar's own default text style is black, which would be
        // invisible on a dark card.
        calendarStyle: CalendarStyle(
          defaultTextStyle: TextStyle(color: bodyTextColor),
          weekendTextStyle: TextStyle(color: bodyTextColor),
          outsideTextStyle: TextStyle(
            color: bodyTextColor.withValues(alpha: 0.3),
          ),
        ),

        daysOfWeekStyle: DaysOfWeekStyle(
          decoration: BoxDecoration(
            color: primaryGreen.withValues(alpha: isDark ? 0.12 : 0.07),
            borderRadius: BorderRadius.circular(10),
          ),
          weekdayStyle: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 12,
            color: bodyTextColor.withValues(alpha: 0.75),
          ),
          weekendStyle: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 12,
            color: Colors.deepPurple.shade300,
          ),
        ),

        headerStyle: HeaderStyle(
          formatButtonVisible: false,
          titleCentered: true,
          headerPadding: const EdgeInsets.symmetric(vertical: 10),
          leftChevronPadding: EdgeInsets.zero,
          rightChevronPadding: EdgeInsets.zero,
          leftChevronMargin: const EdgeInsets.only(left: 6),
          rightChevronMargin: const EdgeInsets.only(right: 6),
          leftChevronIcon: _chevron(Icons.chevron_left_rounded),
          rightChevronIcon: _chevron(Icons.chevron_right_rounded),
        ),

        calendarBuilders: CalendarBuilders(
          headerTitleBuilder: (context, day) {
            final first = ReligiousSettings.hijriForDate(
              DateTime(day.year, day.month, 1),
            );
            final last = ReligiousSettings.hijriForDate(
              DateTime(day.year, day.month + 1, 0),
            );
            final String hijriText;
            if (first.hMonth == last.hMonth) {
              hijriText = '${first.longMonthName} ${first.hYear}';
            } else if (first.hYear == last.hYear) {
              hijriText =
                  '${first.longMonthName} – ${last.longMonthName} ${last.hYear}';
            } else {
              hijriText =
                  '${first.longMonthName} ${first.hYear} – ${last.longMonthName} ${last.hYear}';
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${_months[day.month - 1]} ${day.year}',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: bodyTextColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  hijriText,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: primaryGreen,
                  ),
                ),
              ],
            );
          },
          defaultBuilder: (context, day, _) =>
              _dayTile(context, day, isDark, bodyTextColor),
          todayBuilder: _todayTile,
          selectedBuilder: _selectedTile,
        ),
      ),
    );
  }

  Widget _chevron(IconData icon) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: primaryGreen.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, color: primaryGreen, size: 22),
    );
  }

  // 🟦 Legend
  Widget _legend(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          _legendPill(Colors.lightBlue, 'Selected', theme),
          _legendPill(Colors.lightGreen.shade400, 'Holiday', theme),
          _legendPill(Colors.deepPurpleAccent, 'Today', theme),
        ],
      ),
    );
  }

  Widget _legendPill(Color color, String label, ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.2 : 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 4),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              // the holiday green is too dark/light on one of the themes
              color: color == Colors.lightGreen.shade400
                  ? (isDark
                        ? Colors.lightGreen.shade300
                        : Colors.green.shade700)
                  : color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _dayTile(
    BuildContext context,
    DateTime day,
    bool isDark,
    Color bodyTextColor,
  ) {
    final hijri = ReligiousSettings.hijriForDate(day);
    final holiday = _isHoliday(day);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      margin: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: holiday
            ? Colors.lightGreen.withValues(alpha: isDark ? 0.22 : 0.15)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        border: holiday
            ? Border.all(color: Colors.lightGreen.shade300, width: 1.2)
            : null,
      ),
      child: _dayContent(
        day,
        hijri,
        textColor: bodyTextColor,
        showHolidayDot: holiday,
      ),
    );
  }

  Widget _todayTile(context, day, _) {
    final hijri = ReligiousSettings.hijriForDate(day);

    return Container(
      margin: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.deepPurpleAccent, Color(0xFF9575FF)],
        ),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.deepPurpleAccent.withValues(alpha: 0.35),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: _dayContent(
        day,
        hijri,
        textColor: Colors.white,
        showHolidayDot: _isHoliday(day),
        dotColor: Colors.white,
      ),
    );
  }

  Widget _selectedTile(context, day, _) {
    final hijri = ReligiousSettings.hijriForDate(day);

    return Container(
      margin: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.lightBlue, Color(0xFF64C8FF)],
        ),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.lightBlue.withValues(alpha: 0.35),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: _dayContent(
        day,
        hijri,
        textColor: Colors.white,
        showHolidayDot: _isHoliday(day),
        dotColor: Colors.white,
      ),
    );
  }

  Widget _dayContent(
    DateTime day,
    HijriCalendar hijri, {
    Color textColor = Colors.black,
    bool showHolidayDot = false,
    Color dotColor = Colors.lightGreen,
  }) {
    // FittedBox: if the rows get short, the day shrinks instead of overflowing.
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${day.day}',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: textColor,
                fontSize: 14.5,
                height: 1.1,
              ),
            ),
            Text(
              '${hijri.hDay}',
              style: TextStyle(
                fontSize: 10,
                color: textColor.withValues(alpha: 0.7),
                height: 1.2,
              ),
            ),
            if (showHolidayDot)
              Container(
                margin: const EdgeInsets.only(top: 2),
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
