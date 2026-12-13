import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:saleti/utils/location_service.dart';
import 'package:saleti/utils/prayer_cache.dart';
import 'package:saleti/widgets/icon_action.dart';
import 'package:shared_preferences/shared_preferences.dart';

class QiblaScreen extends StatefulWidget {
  final bool isActive;

  const QiblaScreen({super.key, this.isActive = true});

  @override
  State<QiblaScreen> createState() => _QiblaScreenState();
}

class _QiblaScreenState extends State<QiblaScreen> with WidgetsBindingObserver {
  double? _qiblaDirection;

  // FIXED (Battery/CPU #1, item 1): heading no longer lives in a State
  // field updated via setState — that rebuilt the *entire* screen
  // (AppBar, header, calibration banner, everything) on every single
  // compass reading. It's pushed through this ValueNotifier instead, so
  // only the small subtree in _compass() that actually depends on it
  // rebuilds.
  final ValueNotifier<double> _headingNotifier = ValueNotifier<double>(0);

  // FIXED (Battery/CPU #1, item 3): tracks the *unwrapped* needle
  // rotation in turns, so AnimatedRotation never has to jump a full turn
  // when the raw heading crosses the 0°/360° boundary — see the unwrap
  // math in _compass() below.
  double _needleTurns = 0;

  bool _loading = true;
  String? _errorMessage;

  // FIXED (Battery/CPU #1, item 4): previously there was no way to tell
  // "device has no compass sensor" from "compass just hasn't reported
  // yet" — the needle would sit frozen at heading 0 forever with no
  // explanation either way.
  bool _noCompassAvailable = false;

  bool _wasAligned = false;
  bool _showCalibrationHint = false;

  static const String _calibrationHintKey = 'qibla_calibration_hint_dismissed';

  StreamSubscription<CompassEvent>? _compassSub;

  final PrayerCache _cache = PrayerCache();

  static const Color primaryGreen = Color(0xFF1FA45B);
  static const Color secondaryGreen = Color(0xFF4FC3A1);

  static const LinearGradient _brandGradient = LinearGradient(
    colors: [primaryGreen, secondaryGreen],
  );

  PreferredSizeWidget _appBar() {
    return AppBar(
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      backgroundColor: Colors.transparent,
      foregroundColor: Colors.white,
      iconTheme: const IconThemeData(color: Colors.white),
      systemOverlayStyle: SystemUiOverlayStyle.light,
      // same horizontal gradient as the header, so they blend
      flexibleSpace: Container(
        decoration: const BoxDecoration(gradient: _brandGradient),
      ),
      title: const Text(
        'Qibla Direction',
        style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
      ),
    );
  }

  /// Ringed icon illustration used by the loading and error views.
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadCalibrationHintState();
    _loadFromCacheOrRequest();
    if (widget.isActive) _startCompass();
  }

  Future<void> _loadFromCacheOrRequest() async {
    await _cache.load();

    if (_cache.hasLocation) {
      final qibla = calculateQiblaDirection(_cache.lat!, _cache.lng!);
      if (mounted) {
        setState(() {
          _qiblaDirection = qibla;
          _loading = false;
        });
      }
    } else {
      await _checkPermissionAndLoad();
    }
  }

  Future<void> _refreshLocation() async {
    if (!mounted) return;
    HapticFeedback.lightImpact();

    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    try {
      // FIXED (bug #4): this used to save the new coordinates but reuse
      // whatever city name was already cached (or "Unknown Location")
      // instead of re-geocoding, and never told NotificationService to
      // reschedule — so refreshing from this tab left prayer alarms
      // pointed at the old location with no indication anything was
      // out of sync. LocationService.refresh() geocodes, saves, and
      // reschedules in one place, shared with PrayerTimesScreen.
      final result = await LocationService.refresh();
      final qibla = calculateQiblaDirection(result.latitude, result.longitude);

      if (!mounted) return;
      setState(() {
        _qiblaDirection = qibla;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Unable to get your location. Please try again.';
      });
    }
  }

  Future<void> _loadCalibrationHintState() async {
    final prefs = await SharedPreferences.getInstance();
    final dismissed = prefs.getBool(_calibrationHintKey) ?? false;
    if (mounted) {
      setState(() => _showCalibrationHint = !dismissed);
    }
  }

  Future<void> _dismissCalibrationHint() async {
    setState(() => _showCalibrationHint = false);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_calibrationHintKey, true);
  }

  @override
  void didUpdateWidget(covariant QiblaScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _startCompass();
    } else if (!widget.isActive && oldWidget.isActive) {
      _stopCompass();
    }
  }

  void _startCompass() {
    if (_compassSub != null) return;

    final events = FlutterCompass.events;
    if (events == null) {
      // FIXED (Battery/CPU #1, item 4): FlutterCompass.events itself being
      // null (as opposed to individual events reporting a null heading,
      // handled below) means this platform has no compass backend at all.
      if (mounted) setState(() => _noCompassAvailable = true);
      return;
    }

    _compassSub = events.listen((event) {
      if (!mounted) return;
      final heading = event.heading;
      if (heading == null) {
        // FIXED (Battery/CPU #1, item 4): flutter_compass reports a null
        // heading specifically when the device has no compass sensor —
        // previously masked by `?? 0`, which made a sensorless device
        // look identical to one that just happened to face north.
        if (mounted && !_noCompassAvailable) {
          setState(() => _noCompassAvailable = true);
        }
        return;
      }

      if (_qiblaDirection != null) {
        // FIXED (Battery/CPU #1, item 3): unwrap against the *previous*
        // turns value so AnimatedRotation always takes the shortest path,
        // instead of spinning almost a full turn whenever the raw heading
        // crosses the 0°/360° boundary.
        final targetTurns = (_qiblaDirection! - heading) / 360.0;
        _needleTurns = _unwrapTurns(_needleTurns, targetTurns);
      }

      // FIXED (Battery/CPU #1, item 1): was setState(() => _heading = ...),
      // which rebuilt this entire screen — AppBar, header, calibration
      // banner, everything — on every single compass reading (devices
      // commonly emit these several times a second). Pushing through a
      // ValueNotifier instead means only the small subtree that actually
      // reads it (built in the ValueListenableBuilder in build() below)
      // rebuilds.
      _headingNotifier.value = heading;
    });
  }

  /// See item 3's comment above _startCompass: keeps needle rotation
  /// continuous (never wrapping) by nudging `previous` toward `target`
  /// (both in turns) along whichever direction is shorter.
  double _unwrapTurns(double previous, double target) {
    var delta = (target - previous) % 1.0; // Dart's % is always in [0, 1)
    if (delta > 0.5) delta -= 1.0; // now in [-0.5, 0.5]
    return previous + delta;
  }

  void _stopCompass() {
    _compassSub?.cancel();
    _compassSub = null;
  }

  // FIXED (Battery/CPU #1, item 2): the compass subscription used to only
  // ever start/stop based on this tab's own visibility (didUpdateWidget
  // above), so it kept streaming sensor data — and this whole subtree
  // rebuilding for it — the entire time the app sat backgrounded, as long
  // as the Qibla tab happened to be selected when the user left. Now it
  // also stops on pause/detach and resumes on resume (only if this tab is
  // still the active one).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        _stopCompass();
      case AppLifecycleState.resumed:
        if (widget.isActive) _startCompass();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopCompass();
    _headingNotifier.dispose();
    super.dispose();
  }

  Future<void> _checkPermissionAndLoad() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      setState(() {
        _loading = false;
        _errorMessage = 'Location service is disabled. Please enable GPS.';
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
        _errorMessage =
            'Location permission is permanently denied. Please enable it from settings.';
      });
      return;
    }

    await _loadLocation();
  }

  Future<void> _showLocationDialog() async {
    final allow = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext); // fresh, tied to the dialog
        return AlertDialog(
          backgroundColor: theme.cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: Text(
            'Enable Location',
            style: TextStyle(color: theme.textTheme.bodyLarge?.color),
          ),
          content: Text(
            'We need your location to calculate the Qibla direction accurately.',
            style: TextStyle(
              color: theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.7),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Not Now'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: primaryGreen),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text(
                'Enable',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        );
      },
    );

    if (allow == true) {
      await _loadLocation();
    } else {
      setState(() {
        _loading = false;
        _errorMessage =
            'Location permission is required to show Qibla direction.';
      });
    }
  }

  Future<void> _loadLocation() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    LocationPermission permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied) {
      setState(() {
        _loading = false;
        _errorMessage =
            'Location permission is required to calculate Qibla direction.';
      });
      return;
    }

    if (permission == LocationPermission.deniedForever) {
      setState(() {
        _loading = false;
        _errorMessage =
            'Location permission is permanently denied. Please enable it from settings.';
      });
      return;
    }

    try {
      // FIXED (bug #4): same issue as _refreshLocation above — reused the
      // old/placeholder city name and never rescheduled notifications.
      final result = await LocationService.refresh();
      final qibla = calculateQiblaDirection(result.latitude, result.longitude);

      if (mounted) {
        setState(() {
          _qiblaDirection = qibla;
          _loading = false;
        });
      }
    } catch (e) {
      setState(() {
        _loading = false;
        _errorMessage = 'Unable to get your location. Please try again.';
      });
    }
  }

  // ---------------- LOADING / ERROR STATES ----------------

  Widget _loadingView(ThemeData theme) {
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: _appBar(),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ringIcon(Icons.explore_rounded),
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
              'Finding the Qibla…',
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

  Widget _errorView({
    required IconData icon,
    required String title,
    required String message,
    // nullable so a permanent condition (no compass hardware) can reuse
    // this view without a "Try Again" button that has nothing to retry.
    VoidCallback? onRetry,
    String retryText = 'Try Again',
    VoidCallback? onSecondary,
    String? secondaryText,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: _appBar(),
      body: Center(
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
                  color: Colors.orange.withValues(alpha: isDark ? 0.25 : 0.18),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.orange.withValues(
                      alpha: isDark ? 0.10 : 0.08,
                    ),
                    blurRadius: 24,
                    spreadRadius: 1,
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.05),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ringIcon(icon, color: Colors.orange),
                  const SizedBox(height: 18),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: theme.textTheme.bodyLarge?.color,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: theme.textTheme.bodyMedium?.color?.withValues(
                        alpha: 0.65,
                      ),
                      height: 1.45,
                    ),
                  ),
                  if (onRetry != null) ...[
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
                            onTap: onRetry,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.refresh_rounded,
                                    color: Colors.white,
                                    size: 19,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    retryText,
                                    style: const TextStyle(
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
                  ],
                  if (onSecondary != null && secondaryText != null) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: onSecondary,
                        icon: const Icon(Icons.settings_rounded, size: 18),
                        label: Text(
                          secondaryText,
                          style: const TextStyle(fontWeight: FontWeight.bold),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (_loading) {
      return _loadingView(theme);
    }

    if (_errorMessage != null) {
      final msg = _errorMessage!.toLowerCase();
      final gpsDisabled = msg.contains('gps');
      final permanent = msg.contains('permanently');

      return _errorView(
        icon: gpsDisabled
            ? Icons.gps_off_rounded
            : Icons.location_disabled_rounded,
        title: gpsDisabled
            ? "GPS is turned off"
            : "Location permission required",
        message: _errorMessage!,
        onRetry: _loadLocation,
        retryText: "Try Again",
        onSecondary: gpsDisabled
            ? Geolocator.openLocationSettings
            : (permanent ? Geolocator.openAppSettings : null),
        secondaryText: gpsDisabled
            ? 'Open location settings'
            : (permanent ? 'Open app settings' : null),
      );
    }

    if (_noCompassAvailable) {
      return _errorView(
        icon: Icons.explore_off_rounded,
        title: "No compass sensor found",
        message:
            "This device doesn't have a compass, so the Qibla direction "
            "can't be shown as a live needle.",
        onRetry: null,
      );
    }

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Column(
          children: [
            _header(),
            if (_showCalibrationHint) _calibrationHint(isDark),
            Expanded(
              child: SafeArea(
                top: false,
                child: LayoutBuilder(
                  builder: (context, c) => SizedBox(
                    width: c.maxWidth,
                    height: c.maxHeight,
                    child: Center(
                      // Scales the whole compass block down on short screens,
                      // never up, so it can't exceed the available height.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ValueListenableBuilder<double>(
                          valueListenable: _headingNotifier,
                          builder: (context, heading, _) {
                            final difference =
                                ((_qiblaDirection! - heading + 360) % 360)
                                    .round();
                            final isAligned =
                                difference < 5 || difference > 355;

                            if (isAligned && !_wasAligned) {
                              HapticFeedback.mediumImpact();
                            }
                            _wasAligned = isAligned;

                            return Semantics(
                              liveRegion: true,
                              label: isAligned
                                  ? 'Facing the Qibla'
                                  : '$difference degrees off — turn ${difference > 180 ? "left" : "right"} to align',
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: _compass(
                                  _needleTurns,
                                  heading,
                                  difference,
                                  isAligned,
                                  theme,
                                  isDark,
                                ),
                              ),
                            );
                          },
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
    );
  }

  /// 🌿 Header — unchanged, brand gradient regardless of theme
  /// 🌿 Header — brand gradient regardless of theme
  Widget _header() {
    final top = MediaQuery.of(context).padding.top;
    final theme = Theme.of(context);
    final bearing = _qiblaDirection?.round();
    final subtitle = bearing == null
        ? 'Align your phone to face the Kaaba'
        : 'Qibla is $bearing° from North';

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
                        'Qibla Direction',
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
                                'Find the Qibla',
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
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.explore_rounded,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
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
                            ],
                          ),
                        ),
                        IconAction(
                          label: 'Refresh location',
                          onTap: _refreshLocation,
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white30),
                            ),
                            child: const Icon(
                              Icons.my_location_rounded,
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

  /// 🧭 Calibration hint banner
  Widget _calibrationHint(bool isDark) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 8),
          child: child,
        ),
      ),
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        decoration: BoxDecoration(
          color: Colors.amber.withValues(alpha: isDark ? 0.16 : 0.12),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.amber.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.all_inclusive_rounded, // reads as a figure-8
                color: Colors.amber.shade700,
                size: 18,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'If the reading seems off, move your phone in a figure-8 to calibrate the compass.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.85)
                      : Colors.black87,
                ),
              ),
            ),
            IconAction(
              label: 'Dismiss calibration tip',
              onTap: _dismissCalibrationHint,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: isDark ? Colors.white54 : Colors.black45,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 🧭 Compass Widget
  /// 🧭 Compass Widget
  Widget _compass(
    double needleTurns,
    double heading,
    int difference,
    bool aligned,
    ThemeData theme,
    bool isDark,
  ) {
    final textColor = theme.textTheme.bodyLarge?.color;
    final muted = theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.55);
    final accent = aligned ? primaryGreen : (textColor ?? Colors.black87);

    Widget letter(String t, {Color? color}) => Text(
      t,
      style: TextStyle(
        fontWeight: FontWeight.w800,
        fontSize: 15,
        color: color ?? textColor,
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 330,
          height: 340,
          child: Stack(
            alignment: Alignment.center,
            children: [
              /// 1. Outer glow, stronger when aligned
              Positioned(
                top: 30,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 400),
                  width: 300,
                  height: 300,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: aligned
                            ? primaryGreen.withValues(alpha: 0.35)
                            : Colors.black.withValues(
                                alpha: isDark ? 0.15 : 0.06,
                              ),
                        blurRadius: aligned ? 42 : 28,
                        spreadRadius: aligned ? 8 : 4,
                      ),
                    ],
                  ),
                ),
              ),

              /// 2. Dial plate
              Positioned(
                top: 40,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: 280,
                  height: 280,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        Color.alphaBlend(
                          primaryGreen.withValues(alpha: isDark ? 0.10 : 0.06),
                          theme.cardColor,
                        ),
                        theme.cardColor,
                      ],
                    ),
                    border: Border.all(
                      color: aligned
                          ? primaryGreen
                          : primaryGreen.withValues(alpha: isDark ? 0.3 : 0.22),
                      width: aligned ? 3 : 2,
                    ),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      /// 3. Static tick ring (painted once)
                      RepaintBoundary(
                        child: CustomPaint(
                          size: const Size(280, 280),
                          painter: _DialPainter(
                            major: aligned
                                ? primaryGreen
                                : (textColor ?? Colors.black54),
                            minor: isDark
                                ? Colors.white24
                                : Colors.grey.shade400,
                            accent: primaryGreen,
                          ),
                        ),
                      ),

                      /// inner ring
                      Container(
                        width: 196,
                        height: 196,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: primaryGreen.withValues(alpha: 0.12),
                          ),
                        ),
                      ),

                      /// 4. Cardinal letters
                      Positioned(
                        top: 30,
                        child: letter('N', color: Colors.red),
                      ),
                      Positioned(bottom: 30, child: letter('S')),
                      Positioned(right: 30, child: letter('E')),
                      Positioned(left: 30, child: letter('W')),
                    ],
                  ),
                ),
              ),

              /// Fixed pointer: where the top of the phone points
              Positioned(
                top: 6,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  child: Icon(
                    Icons.arrow_drop_down_rounded,
                    size: 40,
                    color: aligned ? primaryGreen : muted,
                  ),
                ),
              ),

              /// 5. Rotating needle layer, in its own repaint layer
              Positioned(
                top: 55,
                child: RepaintBoundary(
                  child: AnimatedRotation(
                    turns: needleTurns,
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutCubic,
                    child: SizedBox(
                      width: 250,
                      height: 250,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned(
                            top: 0,
                            child: Column(
                              children: [
                                AnimatedScale(
                                  duration: const Duration(milliseconds: 300),
                                  scale: aligned ? 1.12 : 1.0,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 300),
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: aligned ? _brandGradient : null,
                                      color: aligned ? null : theme.cardColor,
                                      border: Border.all(
                                        color: aligned
                                            ? Colors.white.withValues(
                                                alpha: 0.6,
                                              )
                                            : primaryGreen.withValues(
                                                alpha: 0.5,
                                              ),
                                        width: 1.5,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: primaryGreen.withValues(
                                            alpha: aligned ? 0.45 : 0.15,
                                          ),
                                          blurRadius: aligned ? 14 : 8,
                                          offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: Icon(
                                      Icons.mosque_rounded,
                                      size: 26,
                                      color: aligned
                                          ? Colors.white
                                          : primaryGreen,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 300),
                                  width: 5,
                                  height: 92,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(3),
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [accent, Colors.transparent],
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
              ),

              /// 6. Center hub
              Positioned(
                top: 40 + 140 - 15,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: aligned ? _brandGradient : null,
                    color: aligned ? null : theme.cardColor,
                    border: Border.all(
                      color: aligned
                          ? Colors.white
                          : primaryGreen.withValues(alpha: 0.4),
                      width: 2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.4 : 0.12,
                        ),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      width: aligned ? 10 : 8,
                      height: aligned ? 10 : 8,
                      decoration: BoxDecoration(
                        color: aligned ? Colors.white : primaryGreen,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 8),

        /// 🎯 Digital readout card
        _buildStatusCard(difference, aligned, theme, isDark),

        const SizedBox(height: 14),

        /// Bearing + heading tiles
        SizedBox(
          width: 300,
          child: Row(
            children: [
              Expanded(
                child: _infoTile(
                  Icons.mosque_rounded,
                  'Qibla',
                  '${_qiblaDirection!.round()}°',
                  theme,
                  isDark,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _infoTile(
                  Icons.navigation_rounded,
                  'Heading',
                  '${((heading % 360) + 360) % 360 ~/ 1}°',
                  theme,
                  isDark,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.phone_android_rounded, size: 14, color: muted),
            const SizedBox(width: 6),
            Text(
              'Keep your phone flat for best accuracy',
              style: TextStyle(color: muted, fontSize: 12, letterSpacing: 0.3),
            ),
          ],
        ),
      ],
    );
  }

  Widget _infoTile(
    IconData icon,
    String label,
    String value,
    ThemeData theme,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: primaryGreen.withValues(alpha: isDark ? 0.2 : 0.12),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: primaryGreen.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 16, color: primaryGreen),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: theme.textTheme.bodyMedium?.color?.withValues(
                      alpha: 0.55,
                    ),
                  ),
                ),
                Text(
                  value,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: theme.textTheme.bodyLarge?.color,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(
    int difference,
    bool aligned,
    ThemeData theme,
    bool isDark,
  ) {
    // shortest way round: right if the Qibla is clockwise of the phone
    final turnLeft = difference > 180;
    final off = turnLeft ? 360 - difference : difference;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      decoration: BoxDecoration(
        gradient: aligned ? _brandGradient : null,
        color: aligned ? null : theme.cardColor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: aligned
              ? Colors.transparent
              : Colors.orange.withValues(alpha: 0.35),
        ),
        boxShadow: [
          BoxShadow(
            color: aligned
                ? primaryGreen.withValues(alpha: 0.4)
                : Colors.black.withValues(alpha: isDark ? 0.3 : 0.05),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(scale: anim, child: child),
        ),
        child: Row(
          key: ValueKey(aligned),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              aligned
                  ? Icons.check_circle_rounded
                  : (turnLeft
                        ? Icons.turn_left_rounded
                        : Icons.turn_right_rounded),
              color: aligned ? Colors.white : Colors.orange,
              size: 26,
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  aligned
                      ? 'Facing Qibla'
                      : '$off° to the ${turnLeft ? "left" : "right"}',
                  style: TextStyle(
                    color: aligned
                        ? Colors.white
                        : theme.textTheme.bodyLarge?.color,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
                Text(
                  aligned ? 'You are aligned' : 'Turn to align with the Kaaba',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: aligned
                        ? Colors.white70
                        : theme.textTheme.bodyMedium?.color?.withValues(
                            alpha: 0.55,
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
}

double calculateQiblaDirection(double lat, double lon) {
  const kaabaLat = 21.4225;
  const kaabaLon = 39.8262;

  final phiK = kaabaLat * pi / 180.0;
  final lambdaK = kaabaLon * pi / 180.0;
  final phi = lat * pi / 180.0;
  final lambda = lon * pi / 180.0;

  final y = sin(lambdaK - lambda);
  final x = cos(phi) * tan(phiK) - sin(phi) * cos(lambdaK - lambda);

  final bearing = atan2(y, x) * 180 / pi;
  return (bearing + 360) % 360;
}

class _DialPainter extends CustomPainter {
  final Color major;
  final Color minor;
  final Color accent;

  const _DialPainter({
    required this.major,
    required this.minor,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 10;

    // a tick every 5°; heavier at 30°, heaviest at the 90° cardinals
    for (int i = 0; i < 72; i++) {
      final deg = i * 5;
      final isCardinal = deg % 90 == 0;
      final isMedium = deg % 30 == 0;

      final len = isCardinal ? 16.0 : (isMedium ? 12.0 : 6.0);
      final paint = Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = isCardinal ? 3 : (isMedium ? 2 : 1)
        ..color = isCardinal
            ? major
            : (isMedium ? major.withValues(alpha: 0.55) : minor);

      final a = (deg - 90) * pi / 180;
      final p1 = Offset(c.dx + (r - len) * cos(a), c.dy + (r - len) * sin(a));
      final p2 = Offset(c.dx + r * cos(a), c.dy + r * sin(a));
      canvas.drawLine(p1, p2, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DialPainter old) =>
      old.major != major || old.minor != minor || old.accent != accent;
}
