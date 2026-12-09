import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:adhan/adhan.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:hijri/hijri_calendar.dart';
import 'package:saleti/utils/battery_optimization_permission.dart';
import 'package:saleti/utils/exact_alarm_permission.dart';
import 'package:saleti/utils/location_service.dart';
import 'package:saleti/features/settings/settings_screen.dart';
import 'package:saleti/utils/date_helpers.dart';
import 'package:saleti/utils/prayer_cache.dart';
import 'package:saleti/utils/religious_settings.dart';
import 'package:saleti/utils/special_day_helper.dart';

import 'package:saleti/widgets/icon_action.dart';
import '../../utils/notification_service.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

class PrayerTimesScreen extends StatefulWidget {
  final bool isActive;

  const PrayerTimesScreen({super.key, this.isActive = true});

  @override
  State<PrayerTimesScreen> createState() => _PrayerTimesScreenState();
}

class _PrayerTimesScreenState extends State<PrayerTimesScreen>
    with WidgetsBindingObserver {
  PrayerTimes? prayerTimes;
  Timer? _timer;
  // Prayers currently in volume-edit mode, with their unsaved draft value.
  final Map<String, double> _volumeDraft = {};

  // Calendar date that `prayerTimes` was computed for, and the prayer that
  // was "next" the last time we rebuilt. Used by the ticker to notice when
  // the day rolls over or a prayer's time passes, without forcing a full
  // rebuild every second.
  DateTime? _prayerTimesDate;
  Prayer? _lastKnownNextPrayer;

  bool _loading = true;
  String _locationName = 'Loading...';
  String? _permissionError;

  // FIXED (bug #6): replaces the old _batterySnackShown/_alarmSnackShown
  // flags, which fed a snackbar that was apparently planned but never
  // actually built — _checkSystemReadiness computed status and then
  // showed nothing. These now drive a persistent banner (see
  // _readinessBanner) instead. Null means "not checked yet" (avoids a
  // flash of a warning before the first check resolves).
  bool? _notificationOk;
  bool? _batteryOk;
  bool? _alarmOk;

  static const Color primaryGreen = Color(0xFF1FA45B);
  static const Color secondaryGreen = Color(0xFF4FC3A1);

  static const LinearGradient _brandGradient = LinearGradient(
    colors: [primaryGreen, secondaryGreen],
  );

  static const Color _gold = Color(0xFFE9A319);

  IconData _prayerIcon(String key) => switch (key) {
    'fajr' => Icons.nights_stay_rounded,
    'dhuhr' => Icons.wb_sunny_rounded,
    'asr' => Icons.wb_cloudy_rounded,
    'maghrib' => Icons.wb_twilight_rounded,
    _ => Icons.nightlight_round,
  };

  Widget _ringIcon(IconData icon, {Color color = primaryGreen}) {
    return SizedBox(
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
              color: color.withValues(alpha: 0.06),
            ),
          ),
          Container(
            width: 94,
            height: 94,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.10),
            ),
          ),
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: color == primaryGreen
                  ? _brandGradient
                  : LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [color, color.withValues(alpha: 0.7)],
                    ),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.35),
                  blurRadius: 16,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Icon(icon, color: Colors.white, size: 30),
          ),
        ],
      ),
    );
  }

  final PrayerCache _cache = PrayerCache();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // FIXED (bug #6): this used to call _initializeSystemPermissions(),
    // which re-requested the battery-optimization exemption and
    // relaunched the exact-alarm settings screen on *every* cold start
    // until granted. Unlike a normal runtime permission, Android doesn't
    // rate-limit either of those after a first refusal, so a user who'd
    // already said no once got interrupted by the same two system
    // prompts every single time they opened the app. Notifications are a
    // normal permission the OS itself only ever prompts for once, so
    // that request stays automatic; battery optimization and exact alarm
    // are now only ever actively requested from onboarding, or from a
    // deliberate tap on the readiness banner below (see _readinessBanner)
    // — this just checks current status.
    NotificationPermission.request();
    _checkSystemReadiness();
    _loadFromCacheOrRequest();

    if (widget.isActive) _startTicker();
  }

  @override
  void didUpdateWidget(covariant PrayerTimesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _startTicker();
    } else if (!widget.isActive && oldWidget.isActive) {
      _stopTicker();
    }
  }

  final ValueNotifier<DateTime> _nowNotifier = ValueNotifier(DateTime.now());

  void _startTicker() {
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  // FIXED: previously this just pushed the time into `_nowNotifier` every
  // second with no setState, so the "Next prayer" card, the highlighted row
  // in the prayer list, and the countdown never advanced past whichever
  // prayer was next the last time something else happened to rebuild the
  // screen (a settings toggle, resuming the app, etc). Once every prayer
  // for that calendar day had passed, `prayerTimes!.nextPrayer()` kept
  // returning Prayer.none, the code fell back to that same stale day's
  // Fajr, and the countdown went negative instead of pointing at tomorrow.
  //
  // Now: every tick still just updates `_nowNotifier` (cheap — only the
  // clock/progress ring/countdown repaint). Only when the calendar day
  // actually changes, or the "next" prayer changes because its time just
  // passed, do we recompute and call setState — at most a handful of times
  // a day — so the rest of the screen is never more than ~1 second stale.
  void _onTick() {
    final now = DateTime.now();
    _nowNotifier.value = now;

    if (prayerTimes == null || !_cache.hasLocation) return;

    if (_prayerTimesDate != null && !_isSameDate(_prayerTimesDate!, now)) {
      // A new day started. Every static time on the current `prayerTimes`
      // object belongs to yesterday, so it must be recomputed before
      // anything (the UI or notification scheduling) reads it again.
      setState(() => _setPrayerTimes(_cache.calculatePrayerTimes()));
      _scheduleAllNotifications();
      return;
    }

    final currentNext = prayerTimes!.nextPrayer();
    if (currentNext != _lastKnownNextPrayer) {
      _lastKnownNextPrayer = currentNext;
      setState(() {}); // a prayer's time just passed — refresh the UI
    }
  }

  bool _isSameDate(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// Single place that sets `prayerTimes` together with the bookkeeping
  /// `_onTick` needs (the date it covers, and today's current "next"
  /// prayer). Every call site that used to assign `prayerTimes = ...`
  /// directly now goes through this instead, so none of them can update
  /// the times shown on screen without also keeping that bookkeeping in
  /// sync — which was the root cause of this bug.
  void _setPrayerTimes(PrayerTimes times) {
    prayerTimes = times;
    final now = DateTime.now();
    _prayerTimesDate = DateTime(now.year, now.month, now.day);
    _lastKnownNextPrayer = times.nextPrayer();
  }

  void _stopTicker() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTicker();
    _nowNotifier.dispose();
    super.dispose();
  }

  Future<void> _loadFromCacheOrRequest() async {
    await _cache.load();

    if (_cache.hasLocation) {
      final cachedPrayerTimes = _cache.calculatePrayerTimes();

      setState(() {
        _setPrayerTimes(cachedPrayerTimes);
        _locationName = _cache.locationName!;
        _loading = false;
      });

      _scheduleAllNotifications();
    } else {
      await _checkPermissionAndLoad();
    }
  }

  /// FIXED (bug #6): used to compute batteryOk/alarmOk and then do nothing
  /// visible with them — setState(() {}) forced a rebuild, but nothing in
  /// build() ever read the result, so a denied permission failed
  /// completely silently. Now updates the live state that
  /// _readinessBanner renders, so a real problem is always visible and
  /// actionable instead of only showing up as "azan didn't play" at the
  /// next prayer.
  Future<void> _checkSystemReadiness() async {
    final notificationOk = await Permission.notification.isGranted;
    final batteryOk = await BatteryOptimizationHelper.isWhitelisted();
    final alarmOk = await ExactAlarmPermission.isGranted();

    if (!mounted) return;

    final alarmJustGranted = _alarmOk == false && alarmOk;

    setState(() {
      _notificationOk = notificationOk;
      _batteryOk = batteryOk;
      _alarmOk = alarmOk;
    });

    // Exact-alarm permission just went from missing to granted (e.g. the
    // user fixed it from the banner or from system settings, then came
    // back) — alarms that couldn't be armed before can be now.
    if (alarmJustGranted) {
      _scheduleAllNotifications();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        // The 1s timer can be throttled or paused by the OS while
        // backgrounded, so don't rely on it alone to catch a day rollover
        // that happened while the app was away — check immediately on resume.
        _onTick();
        _checkSystemReadiness();
        if (widget.isActive) _startTicker();
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        // FIXED (Battery/CPU #2): the 1s ticker used to keep running for
        // the entire time the app sat backgrounded, for no visible
        // benefit — nothing driven by it is on screen. Same pattern as
        // Qibla's compass subscription: safe to stop unconditionally,
        // since the resumed case above already treats the timer as
        // unreliable while backgrounded and re-syncs from scratch anyway.
        _stopTicker();
    }
  }

  Future<void> _checkPermissionAndLoad() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      setState(() {
        _loading = false;
        _permissionError = 'Location service is disabled. Please enable GPS.';
      });
      return;
    }

    var permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      await _showLocationDialog();
      return;
    }

    if (permission == LocationPermission.deniedForever) {
      setState(() {
        _loading = false;
        _permissionError =
            'Location permission is permanently denied. Please enable it from settings.';
      });
      return;
    }

    await _loadLocation();
  }

  Future<void> _loadLocation() async {
    setState(() {
      _loading = true;
      _permissionError = null;
    });

    LocationPermission permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied) {
      setState(() {
        _loading = false;
        _permissionError =
            'Location permission is required to calculate prayer times.';
      });
      return;
    }

    if (permission == LocationPermission.deniedForever) {
      setState(() {
        _loading = false;
        _permissionError =
            'Location permission is permanently denied. Please enable it from settings.';
      });
      return;
    }

    try {
      // FIXED (bug #4): this used to reimplement fetch + geocode + save +
      // compute inline (a third copy of that logic, alongside QiblaScreen's
      // two). Now goes through the same LocationService every location
      // refresh in the app uses, so there's one save and one schedule.
      final result = await LocationService.refresh();

      if (!mounted) return;

      setState(() {
        _setPrayerTimes(result.prayerTimes);
        _locationName = result.locationName;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _loading = false;
        _permissionError = 'Unable to get your location. Please try again.';
      });
    }
  }

  Future<void> _refreshLocation() async {
    if (!mounted) return;
    HapticFeedback.lightImpact();

    setState(() {
      _loading = true;
      _permissionError = null;
    });

    try {
      // FIXED (bug #4): this used to update local UI state and reschedule
      // notifications but never call PrayerCache.save() — the new location
      // only ever lived in this screen's own state and reverted on the
      // next automatic reschedule or app restart. LocationService.refresh()
      // saves, recomputes, and reschedules in one place.
      final result = await LocationService.refresh();

      if (!mounted) return;

      setState(() {
        _setPrayerTimes(result.prayerTimes);
        _locationName = result.locationName;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _permissionError = 'Unable to get your location. Please try again.';
      });
    }
  }

  Future<void> _showLocationDialog() async {
    final allow = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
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
            child: const Icon(
              Icons.my_location_rounded,
              color: primaryGreen,
              size: 28,
            ),
          ),
          title: Text(
            'Enable Location',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: t.textTheme.bodyLarge?.color,
            ),
          ),
          content: Text(
            'Your location is required to calculate accurate prayer times.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: t.textTheme.bodyMedium?.color?.withValues(alpha: 0.7),
            ),
          ),
          actionsAlignment: MainAxisAlignment.center,
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Not now'),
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
                'Enable',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    if (allow == true) {
      await _loadLocation();
      return;
    }

    await _cache.load();

    if (_cache.hasLocation) {
      final cachedPrayerTimes = _cache.calculatePrayerTimes();

      setState(() {
        _setPrayerTimes(cachedPrayerTimes);
        _locationName = _cache.locationName!;
        _loading = false;
        _permissionError = null;
      });

      _scheduleAllNotifications();
    } else {
      setState(() {
        _loading = false;
        _permissionError =
            'Location permission is required to calculate prayer times.';
      });
    }
  }

  Future<void> _scheduleAllNotifications() async {
    if (prayerTimes == null) return;
    await NotificationService.rescheduleAllForToday(prayerTimes!);
  }

  /// Shown when the user turns azan back on for a prayer whose time already
  /// passed today, so the toggle flipping with no audible/scheduled effect
  /// doesn't look broken.
  void _notifyAppliesFromTomorrow(String prayerKey) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          "${_prettyName(prayerKey)}'s azan already passed for today — "
          'this will start from its next occurrence.',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _useCachedLocation() async {
    await _cache.load();

    if (!_cache.hasLocation) return;

    final cachedPrayerTimes = _cache.calculatePrayerTimes();

    setState(() {
      _setPrayerTimes(cachedPrayerTimes);
      _locationName = _cache.locationName!;
      _permissionError = null;
      _loading = false;
    });

    _scheduleAllNotifications();
  }

  // ----------------------------------------------------------
  // UI
  // ----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (_loading) {
      return Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ringIcon(Icons.mosque_rounded),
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
                'Finding prayer times…',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: theme.textTheme.bodyMedium?.color?.withValues(
                    alpha: 0.6,
                  ),
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_permissionError != null) {
      return Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                builder: (context, t, child) => Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(0, (1 - t) * 16),
                    child: child,
                  ),
                ),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                  decoration: BoxDecoration(
                    color: theme.cardColor,
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(
                      color: Colors.red.withValues(alpha: isDark ? 0.25 : 0.15),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.red.withValues(
                          alpha: isDark ? 0.10 : 0.07,
                        ),
                        blurRadius: 24,
                        spreadRadius: 1,
                      ),
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.3 : 0.05,
                        ),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _ringIcon(Icons.location_off_rounded, color: Colors.red),
                      const SizedBox(height: 18),
                      Text(
                        'Location Required',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: theme.textTheme.bodyLarge?.color,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _permissionError!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: theme.textTheme.bodyMedium?.color?.withValues(
                            alpha: 0.65,
                          ),
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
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
                          child: Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: _loadLocation,
                              child: const Padding(
                                padding: EdgeInsets.symmetric(vertical: 14),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.refresh_rounded,
                                      color: Colors.white,
                                      size: 19,
                                    ),
                                    SizedBox(width: 8),
                                    Text(
                                      'Retry',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_cache.hasLocation) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _useCachedLocation,
                            icon: const Icon(Icons.history_rounded, size: 18),
                            label: const Text(
                              'Use previous location',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: primaryGreen,
                              side: BorderSide(
                                color: primaryGreen.withValues(alpha: 0.5),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final hijri = ReligiousSettings.hijriForDate(DateTime.now());
    final eidName = SpecialDayHelper.eidNameFor(DateTime.now());
    final (nextPrayer, nextTime) = _resolveNextPrayer();
    final previousTime = _getPreviousPrayerTime(nextPrayer, nextTime);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _header(hijri, theme),
            Expanded(
              child: ListView(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).padding.bottom + 24,
                ),
                children: [
                  if (eidName != null) _eidBanner(eidName),
                  _readinessBanner(theme),
                  const SizedBox(height: 8),
                  _clockCard(), // UNCHANGED
                  const SizedBox(height: 8),
                  _upcomingPrayer(nextPrayer, nextTime, previousTime),
                  _sectionHeader(theme),
                  ..._prayerCards(theme, isDark),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(ThemeData theme) {
    final nowTs = DateTime.now();
    final times = [
      prayerTimes!.fajr,
      prayerTimes!.dhuhr,
      prayerTimes!.asr,
      prayerTimes!.maghrib,
      prayerTimes!.isha,
    ];
    final done = times.where((t) => t.isBefore(nowTs)).length;
    final isDark = theme.brightness == Brightness.dark;

    Widget pill(IconData icon, String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: primaryGreen.withValues(alpha: isDark ? 0.16 : 0.09),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: primaryGreen),
          const SizedBox(width: 4),
          Text(
            text,
            textDirection: TextDirection.ltr,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: primaryGreen,
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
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
          Expanded(
            child: Text(
              "Today's prayers",
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: theme.textTheme.bodyLarge?.color,
              ),
            ),
          ),
          pill(
            Icons.wb_twilight_rounded,
            DateFormat('hh:mm a').format(prayerTimes!.sunrise),
          ),
          const SizedBox(width: 6),
          pill(Icons.check_circle_rounded, '$done / 5'),
        ],
      ),
    );
  }

  String _formatDuration(Duration d) =>
      '${d.inHours.toString().padLeft(2, '0')}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  String _prettyName(String name) {
    return SpecialDayHelper.prettyPrayerName(name, DateTime.now());
  }

  double _getVolume(Map<String, dynamic> setting) {
    final v = setting['volume'];
    if (v is double) return v;
    if (v is int) return v.toDouble();
    return 1.0;
  }

  /// Resolves "next prayer" + its time from `prayerTimes`, mapping adhan's
  /// non-prayer markers to whichever of the 5 prayers this app actually
  /// lists comes next, and rolling over to tomorrow's Fajr (recomputed
  /// fresh from the cached location, not approximated by adding a day)
  /// when every one of today's prayers has passed.
  ///
  /// FIXED (polish #1): previously duplicated independently in build()
  /// and _prayerList(), and *neither* copy handled Prayer.sunrise — only
  /// Prayer.none (after Isha). adhan's nextPrayer() returns Prayer.sunrise
  /// during the Fajr-to-sunrise window; since 'sunrise' isn't one of this
  /// app's 5 listed prayers, _getPreviousPrayerTime's order.indexOf
  /// returned -1 and silently fell back to measuring progress from the
  /// *previous day's Isha* instead of today's Fajr — the progress ring
  /// looked stuck near empty — and no prayer-list row matched to
  /// highlight at all, since nothing in the list is named 'sunrise'.
  (Prayer, DateTime) _resolveNextPrayer() {
    final now = DateTime.now();
    final raw = prayerTimes!.nextPrayer();

    Prayer next = switch (raw) {
      Prayer.none => Prayer.fajr,
      Prayer.sunrise => Prayer.dhuhr,
      _ => raw,
    };

    DateTime time = prayerTimes!.timeForPrayer(next)!;
    if (time.isBefore(now)) {
      // Only reachable when `next` ended up Prayer.fajr — today's Fajr
      // can't simultaneously be "next" and already in the past otherwise.
      next = Prayer.fajr;
      // FIXED (polish #7): calculatePrayerTimesFor only reads the calendar
      // date, but a DST-shifted result crossing midnight would still
      // silently roll over to the wrong day's Fajr.
      time = _cache.calculatePrayerTimesFor(addDays(now, 1)).fajr;
    }

    return (next, time);
  }

  DateTime _getPreviousPrayerTime(Prayer next, DateTime nextTime) {
    const order = ['fajr', 'dhuhr', 'asr', 'maghrib', 'isha'];
    final nextName = next.name.toLowerCase();
    final idx = order.indexOf(nextName);
    final safeIdx = idx == -1 ? 0 : idx;
    final prevName = order[(safeIdx - 1 + order.length) % order.length];

    final isWrap = nextName == 'fajr';
    // FIXED (polish #7): same DST-crossing-midnight risk as above, for
    // "yesterday" instead of "tomorrow".
    final targetDate = isWrap
        ? addDays(DateTime(nextTime.year, nextTime.month, nextTime.day), -1)
        : DateTime(nextTime.year, nextTime.month, nextTime.day);

    // FIXED (polish #1, cleanup): was its own inline
    // CalculationMethod/Coordinates/PrayerTimes construction — now shares
    // PrayerCache's single implementation (see bug #4) instead of being
    // yet another copy of the same MWL+Shafi configuration to keep in sync.
    final pt = _cache.calculatePrayerTimesFor(targetDate);

    switch (prevName) {
      case 'fajr':
        return pt.fajr;
      case 'dhuhr':
        return pt.dhuhr;
      case 'asr':
        return pt.asr;
      case 'maghrib':
        return pt.maghrib;
      case 'isha':
        return pt.isha;
      default:
        return pt.fajr;
    }
  }

  // ---------------- HEADER ----------------

  Widget _header(HijriCalendar hijri, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: _refreshLocation,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: primaryGreen.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.location_on_rounded,
                          color: primaryGreen,
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _locationName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: theme.textTheme.bodyLarge?.color,
                              ),
                            ),
                            Text(
                              'Tap to refresh',
                              style: TextStyle(
                                fontSize: 10,
                                color: theme.textTheme.bodyMedium?.color
                                    ?.withValues(alpha: 0.4),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${hijri.hDay} ${hijri.longMonthName} ${hijri.hYear} AH',
                    style: const TextStyle(
                      color: primaryGreen,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    DateFormat('EEEE d MMM y').format(DateTime.now()),
                    style: TextStyle(
                      color: theme.textTheme.bodyMedium?.color?.withValues(
                        alpha: 0.7,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------- CLOCK CARD ----------------
  // NOTE: left fully untouched per request — no theme changes here.
  Widget _clockCard() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          children: [
            Image.asset(
              'assets/images/mosque.png',
              height: 220,
              width: double.infinity,
              fit: BoxFit.cover,
            ),
            Positioned(
              bottom: 4,
              left: 0,
              right: 0,
              child: Center(
                child: ValueListenableBuilder<DateTime>(
                  valueListenable: _nowNotifier,
                  builder: (context, now, _) => Text(
                    DateFormat('HH:mm').format(now),
                    style: const TextStyle(
                      fontSize: 52,
                      fontWeight: FontWeight.bold,
                      color: Colors.green,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- UPCOMING PRAYER ----------------

  Widget _upcomingPrayer(
    Prayer nextPrayer,
    DateTime time,
    DateTime previousTime,
  ) {
    final totalWindow = time.difference(previousTime).inSeconds;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 12),
          child: child,
        ),
      ),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF1B8F4F), secondaryGreen],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: primaryGreen.withValues(alpha: 0.35),
              blurRadius: 16,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ValueListenableBuilder<DateTime>(
          valueListenable: _nowNotifier,
          builder: (context, now, _) {
            final elapsed = now.difference(previousTime).inSeconds;
            final progress = totalWindow > 0
                ? (elapsed / totalWindow).clamp(0.0, 1.0)
                : 0.0;
            // Clamp so a boundary tick can never show a negative countdown.
            final rawRemaining = time.difference(now);
            final remaining = rawRemaining.isNegative
                ? Duration.zero
                : rawRemaining;

            return Row(
              children: [
                SizedBox(
                  width: 52,
                  height: 52,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Bound directly to progress; no per-tick tween.
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: progress,
                          strokeWidth: 4,
                          strokeCap: StrokeCap.round,
                          backgroundColor: Colors.white.withValues(alpha: 0.25),
                          valueColor: const AlwaysStoppedAnimation(
                            Colors.white,
                          ),
                        ),
                      ),
                      Icon(
                        _prayerIcon(nextPrayer.name),
                        color: Colors.white,
                        size: 20,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'UP NEXT',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.75),
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1,
                        ),
                      ),
                      Text(
                        _prettyName(nextPrayer.name),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          height: 1.2,
                        ),
                      ),
                      Text(
                        'At ${DateFormat('hh:mm a').format(time)}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.9),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    _formatDuration(remaining),
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                      letterSpacing: 0.5,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ---------------- PRAYER LIST ----------------

  List<Widget> _prayerCards(ThemeData theme, bool isDark) {
    final prayers = {
      'fajr': prayerTimes!.fajr,
      'dhuhr': prayerTimes!.dhuhr,
      'asr': prayerTimes!.asr,
      'maghrib': prayerTimes!.maghrib,
      'isha': prayerTimes!.isha,
    };

    final (next, _) = _resolveNextPrayer();
    final nowTs = DateTime.now();
    final muted = theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.55);
    const volumeBlue = Color(0xFF6EC6FF);

    return [
      for (final entry in prayers.entries)
        Builder(
          builder: (context) {
            final prayerKey = entry.key;
            final prayerTime = entry.value;
            final setting = NotificationService.prayerSettings[prayerKey]!;

            final isNext = next.name.toLowerCase() == prayerKey;
            final passed = !isNext && prayerTime.isBefore(nowTs);
            final volume = _getVolume(setting);
            final editing = _volumeDraft.containsKey(prayerKey);
            final draft = _volumeDraft[prayerKey] ?? volume;

            final normalRow = Row(
              key: const ValueKey('normal'),
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    gradient: isNext ? _brandGradient : null,
                    color: isNext
                        ? null
                        : primaryGreen.withValues(alpha: passed ? 0.06 : 0.12),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: isNext
                        ? [
                            BoxShadow(
                              color: primaryGreen.withValues(alpha: 0.3),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: Icon(
                    passed
                        ? Icons.check_circle_rounded
                        : _prayerIcon(prayerKey),
                    color: isNext
                        ? Colors.white
                        : primaryGreen.withValues(alpha: passed ? 0.5 : 1),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Opacity(
                    opacity: passed ? 0.6 : 1,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                _prettyName(prayerKey),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: isNext
                                      ? FontWeight.w800
                                      : FontWeight.w700,
                                  fontSize: 17,
                                  color: isNext
                                      ? primaryGreen
                                      : theme.textTheme.bodyLarge?.color,
                                ),
                              ),
                            ),
                            if (isNext) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  gradient: _brandGradient,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'NEXT',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        Text(
                          DateFormat('hh:mm a').format(prayerTime),
                          style: TextStyle(
                            color: muted,
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _actionIcon(
                  icon: setting['reminder'] == true
                      ? Icons.alarm_on_rounded
                      : Icons.alarm_off_rounded,
                  activeColor: primaryGreen,
                  isActive: setting['reminder'] == true,
                  isDark: isDark,
                  semanticLabel: setting['reminder'] == true
                      ? 'Reminder on for ${_prettyName(prayerKey)}. Double tap to turn off. Long press to set the time before.'
                      : 'Reminder off for ${_prettyName(prayerKey)}. Double tap to turn on. Long press to set the time before.',
                  onTap: () async {
                    HapticFeedback.selectionClick();
                    setState(() => setting['reminder'] = !setting['reminder']);
                    await NotificationService.saveSettings();
                    _scheduleAllNotifications();
                  },
                  onLongPress: () async {
                    HapticFeedback.heavyImpact();
                    final minutes = await _showDurationPickerDialog(
                      (setting['minutesBefore'] as num?)?.toInt() ?? 10,
                    );
                    if (minutes != null) {
                      setState(() {
                        setting['minutesBefore'] = minutes;
                        setting['reminder'] = true;
                      });
                      await NotificationService.saveSettings();
                      _scheduleAllNotifications();
                    }
                  },
                ),
                const SizedBox(width: 6),
                _actionIcon(
                  icon: setting['azan'] == true
                      ? Icons.mosque_rounded
                      : Icons.mosque_outlined,
                  activeColor: Colors.blue,
                  isActive: setting['azan'] == true,
                  isDark: isDark,
                  semanticLabel: setting['azan'] == true
                      ? 'Azan sound on for ${_prettyName(prayerKey)}. Double tap to turn off.'
                      : 'Azan sound off for ${_prettyName(prayerKey)}. Double tap to turn on.',
                  onTap: () async {
                    HapticFeedback.selectionClick();
                    setState(() => setting['azan'] = !setting['azan']);
                    await NotificationService.saveSettings();
                    await NotificationService.applyAzanSettingForPrayer(
                      prayerKey,
                      prayerTime,
                    );
                    if (setting['azan'] == true &&
                        !prayerTime.isAfter(DateTime.now())) {
                      _notifyAppliesFromTomorrow(prayerKey);
                    }
                  },
                ),
                const SizedBox(width: 6),
                _actionIcon(
                  icon: volume == 0
                      ? Icons.volume_off_rounded
                      : (volume < 0.5
                            ? Icons.volume_down_rounded
                            : Icons.volume_up_rounded),
                  activeColor: volumeBlue,
                  isActive: volume > 0,
                  isDark: isDark,
                  semanticLabel:
                      'Azan volume for ${_prettyName(prayerKey)} is ${(volume * 100).round()} percent. Double tap to change.',
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _volumeDraft[prayerKey] = volume);
                  },
                ),
              ],
            );

            final editRow = Row(
              key: const ValueKey('edit'),
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: volumeBlue.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    draft == 0
                        ? Icons.volume_off_rounded
                        : (draft < 0.5
                              ? Icons.volume_down_rounded
                              : Icons.volume_up_rounded),
                    color: volumeBlue,
                    size: 22,
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      activeTrackColor: volumeBlue,
                      inactiveTrackColor: volumeBlue.withValues(alpha: 0.3),
                      thumbColor: volumeBlue,
                      overlayColor: volumeBlue.withValues(alpha: 0.2),
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 8,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 16,
                      ),
                    ),
                    child: Slider(
                      value: draft,
                      min: 0.0,
                      max: 1.0,
                      divisions: 10,
                      label: '${(draft * 100).round()}%',
                      onChanged: (v) =>
                          setState(() => _volumeDraft[prayerKey] = v),
                    ),
                  ),
                ),
                SizedBox(
                  width: 40,
                  child: Text(
                    '${(draft * 100).round()}%',
                    textAlign: TextAlign.center,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: volumeBlue,
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'Confirm volume for ${_prettyName(prayerKey)}',
                  child: GestureDetector(
                    onTap: () async {
                      HapticFeedback.selectionClick();
                      final v = _volumeDraft[prayerKey] ?? volume;
                      setState(() {
                        setting['volume'] = v;
                        _volumeDraft.remove(prayerKey);
                      });
                      await NotificationService.saveSettings();
                      await NotificationService.applyAzanSettingForPrayer(
                        prayerKey,
                        prayerTime,
                      );
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        gradient: _brandGradient,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: primaryGreen.withValues(alpha: 0.35),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                  ),
                ),
              ],
            );

            return AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              decoration: BoxDecoration(
                color: editing
                    ? volumeBlue.withValues(alpha: isDark ? 0.10 : 0.06)
                    : (isNext
                          ? primaryGreen.withValues(alpha: isDark ? 0.14 : 0.07)
                          : theme.cardColor),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: editing
                      ? volumeBlue.withValues(alpha: 0.6)
                      : (isNext
                            ? primaryGreen.withValues(alpha: 0.55)
                            : primaryGreen.withValues(
                                alpha: isDark ? 0.14 : 0.08,
                              )),
                  width: (isNext || editing) ? 1.5 : 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: isNext
                        ? primaryGreen.withValues(alpha: 0.2)
                        : Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
                    blurRadius: isNext ? 16 : 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (child, anim) =>
                    FadeTransition(opacity: anim, child: child),
                child: editing ? editRow : normalRow,
              ),
            );
          },
        ),
    ];
  }

  Widget _actionIcon({
    required IconData icon,
    required Color activeColor,
    required bool isActive,
    required bool isDark,
    required VoidCallback onTap,
    required String semanticLabel,
    VoidCallback? onLongPress,
  }) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: isActive
                ? activeColor.withValues(alpha: 0.12)
                : (isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.grey.shade100),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isActive
                  ? activeColor.withValues(alpha: 0.35)
                  : Colors.transparent,
            ),
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (child, anim) =>
                ScaleTransition(scale: anim, child: child),
            child: Icon(
              icon,
              key: ValueKey(icon),
              size: 20,
              color: isActive ? activeColor : Colors.grey.shade400,
            ),
          ),
        ),
      ),
    );
  }

  Widget _eidBanner(String eidName) {
    final estimate = SpecialDayHelper.estimatedEidTime(
      prayerTimes!,
      offsetMinutes: NotificationService.eidOffsetMinutes,
    );

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [_gold, Color(0xFFF4C542)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: _gold.withValues(alpha: 0.35),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.celebration_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '$eidName Mubarak!',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              IconAction(
                label: 'Adjust Eid prayer time offset',
                onTap: () => _showEidOffsetPicker(context),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.25),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.tune_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Estimated prayer time: ${DateFormat('hh:mm a').format(estimate)} (sunrise + ${NotificationService.eidOffsetMinutes} min)',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'This is an estimate, not official — confirm with your local mosque.',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.9),
              fontSize: 11,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }

  Widget _readinessBanner(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    final issues = <_ReadinessIssue>[
      if (_notificationOk == false)
        _ReadinessIssue(
          "Notifications are off — prayer reminders won't show.",
          () async => Permission.notification.request(),
        ),
      if (_batteryOk == false)
        _ReadinessIssue(
          'Battery optimization may delay or block the Azan.',
          BatteryOptimizationHelper.requestDisable,
        ),
      if (_alarmOk == false)
        _ReadinessIssue(
          'Exact alarms are off — the Azan may not play on time.',
          ExactAlarmPermission.ensureEnabled,
        ),
    ];

    if (issues.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: isDark ? 0.16 : 0.07),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.warning_amber_rounded,
                  color: Colors.red,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Azan may not sound',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14.5,
                    color: theme.textTheme.bodyLarge?.color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final issue in issues)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      issue.message,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.3,
                        color: theme.textTheme.bodyMedium?.color?.withValues(
                          alpha: 0.78,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () async {
                      HapticFeedback.selectionClick();
                      await issue.fix();
                      await _checkSystemReadiness();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.red,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'Fix',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showEidOffsetPicker(BuildContext context) async {
    int tempValue = NotificationService.eidOffsetMinutes;
    final result = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text(
            'Eid Time Offset',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Minutes after sunrise your local mosque typically holds Eid prayer.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.color?.withValues(alpha: 0.65),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  gradient: _brandGradient,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$tempValue min',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              Slider(
                value: tempValue.toDouble(),
                min: 0,
                max: 60,
                divisions: 12,
                label: '$tempValue min',
                activeColor: primaryGreen,
                onChanged: (v) => setDialogState(() => tempValue = v.round()),
              ),
            ],
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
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
              onPressed: () => Navigator.pop(context, tempValue),
              child: const Text(
                'Save',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );

    if (result != null) {
      await NotificationService.saveEidOffset(result);
      setState(() {});
    }
  }

  Future<int?> _showDurationPickerDialog(int currentMinutes) {
    return showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor:
          Colors.transparent, // the sheet paints its own background
      builder: (_) => _DurationPickerSheet(initialMinutes: currentMinutes),
    );
  }
}

class _DurationPickerSheet extends StatefulWidget {
  final int initialMinutes;

  const _DurationPickerSheet({required this.initialMinutes});

  @override
  State<_DurationPickerSheet> createState() => _DurationPickerSheetState();
}

class _DurationPickerSheetState extends State<_DurationPickerSheet> {
  static const int _loopCount = 10000;

  late FixedExtentScrollController _hoursCtrl;
  late FixedExtentScrollController _minutesCtrl;

  int hours = 0;
  int minutes = 0;

  int _centerIndex(int value, int max) {
    final base = (_loopCount ~/ 2);
    return base - (base % max) + value;
  }

  @override
  void initState() {
    super.initState();

    hours = widget.initialMinutes ~/ 60;
    minutes = widget.initialMinutes % 60;
    hours = hours.clamp(0, 23);
    minutes = minutes.clamp(0, 59);

    _hoursCtrl = FixedExtentScrollController(
      initialItem: _centerIndex(hours, 24),
    );
    _minutesCtrl = FixedExtentScrollController(
      initialItem: _centerIndex(minutes, 60),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    const green = Color(0xFF1FA45B);

    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.12),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.textTheme.bodyMedium?.color?.withValues(
                    alpha: 0.2,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: green.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.alarm_on_rounded,
                      color: green,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Reminder Before Prayer',
                    style: TextStyle(
                      color: theme.textTheme.bodyLarge?.color,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                height: 220,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _wheel(
                        theme: theme,
                        label: 'Hours',
                        controller: _hoursCtrl,
                        max: 24,
                        onChanged: (v) => setState(() => hours = v),
                      ),
                      _wheel(
                        theme: theme,
                        label: 'Minutes',
                        controller: _minutesCtrl,
                        max: 60,
                        onChanged: (v) => setState(() => minutes = v),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF1FA45B), Color(0xFF4FC3A1)],
                    ),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: green.withValues(alpha: 0.35),
                        blurRadius: 14,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.pop(context, hours * 60 + minutes),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.check_rounded, color: Colors.white),
                            SizedBox(width: 8),
                            Text(
                              'Set reminder',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _wheel({
    required ThemeData theme,
    required String label,
    required FixedExtentScrollController controller,
    required int max,
    required ValueChanged<int> onChanged,
  }) {
    return SizedBox(
      width: 120,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              label,
              style: TextStyle(
                color: theme.textTheme.bodyMedium?.color?.withValues(
                  alpha: 0.6,
                ),
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: CupertinoPicker.builder(
              scrollController: controller,
              itemExtent: 52,
              backgroundColor: Colors.transparent,
              onSelectedItemChanged: (index) => onChanged(index % max),
              itemBuilder: (_, index) {
                final value = index % max;
                return Center(
                  child: Text(
                    value.toString().padLeft(2, '0'),
                    style: TextStyle(
                      color: theme.textTheme.bodyLarge?.color,
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class NotificationPermission {
  static Future<void> request() async {
    if (await Permission.notification.isDenied) {
      await Permission.notification.request();
    }
  }
}

/// One missing permission shown in the readiness banner (bug #6): a short
/// user-facing message and the action a tap on "Fix" runs.
class _ReadinessIssue {
  final String message;
  final Future<void> Function() fix;
  const _ReadinessIssue(this.message, this.fix);
}
