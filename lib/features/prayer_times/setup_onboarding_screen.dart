import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive/hive.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:geolocator/geolocator.dart';
import '../../utils/exact_alarm_permission.dart';
import '../home/home_screen.dart';

const Color primaryGreen = Color(0xFF1FA45B);
const Color secondaryGreen = Color(0xFF4FC3A1);

const LinearGradient _brandGradient = LinearGradient(
  colors: [primaryGreen, secondaryGreen],
);

Widget _ringIcon(IconData icon, {double size = 190}) {
  final k = size / 190;
  return SizedBox(
    width: size,
    height: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: primaryGreen.withValues(alpha: 0.05),
          ),
        ),
        Container(
          width: 142 * k,
          height: 142 * k,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: primaryGreen.withValues(alpha: 0.09),
          ),
        ),
        Container(
          width: 98 * k,
          height: 98 * k,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: _brandGradient,
            boxShadow: [
              BoxShadow(
                color: primaryGreen.withValues(alpha: 0.38),
                blurRadius: 22,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Icon(icon, color: Colors.white, size: 46 * k),
        ),
      ],
    ),
  );
}

class PermissionOnboardingScreen extends StatefulWidget {
  const PermissionOnboardingScreen({super.key});

  @override
  State<PermissionOnboardingScreen> createState() =>
      _PermissionOnboardingScreenState();
}

class _PermissionOnboardingScreenState
    extends State<PermissionOnboardingScreen> {
  late final PageController _controller;
  int _currentStep = 0;
  bool _isProcessing = false;

  final List<_OnboardingStep> _steps = [];

  @override
  void initState() {
    super.initState();
    _controller = PageController();

    _steps.addAll([
      _OnboardingStep(
        title: 'Enable Location',
        description:
            'Your location is required to calculate accurate prayer times.',
        requestPermission: _requestLocation,
      ),
      _OnboardingStep(
        title: 'Enable Notifications',
        description:
            'We need permission to send prayer reminders and Azan alerts.',
        requestPermission: _requestNotification,
      ),
      // FIXED (Store/legal #1): this step used to show Android's battery-
      // optimization exemption dialog to every user by default during
      // onboarding. Google's own policy is that this request is only
      // acceptable when Doze actually breaks the app's core function —
      // and with azan alarms already scheduled Doze-safely (see bug #3),
      // most users never need it at all. It's still available, but only
      // offered reactively from here on: PrayerTimesScreen's readiness
      // banner (bug #6) shows a "Fix" button for it if it's ever actually
      // found to not be granted, rather than every user being asked for
      // it upfront regardless of whether they need it.
      _OnboardingStep(
        title: 'Allow Exact Alarm',
        description:
            'This is required for precise prayer notifications on Android.',
        requestPermission: _requestExactAlarm,
      ),
      _OnboardingStep(
        title: 'Confirm Setup',
        description: 'Everything is ready. You can start using Saleti.',
        isConfirmation: true,
      ),
    ]);

    _skipGrantedSteps();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _skipGrantedSteps() async {
    int stepIndex = 0;
    for (final step in _steps) {
      final granted = await step.isAlreadyGranted();
      if (granted) {
        stepIndex++;
      } else {
        break;
      }
    }

    _currentStep = stepIndex.clamp(0, _steps.length - 1);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_controller.hasClients && _currentStep > 0) {
        _controller.jumpToPage(_currentStep);
      }
      if (mounted) setState(() {});
    });
  }

  Future<void> _nextStep() async {
    if (_isProcessing) return;
    final current = _steps[_currentStep];

    setState(() => _isProcessing = true);
    HapticFeedback.selectionClick();

    bool granted = true;

    if (!current.isConfirmation) {
      if (current.requestPermission == null) {
        setState(() => _isProcessing = false);
        return;
      }
      granted = await current.requestPermission!();
    }

    if (!mounted) return;
    setState(() => _isProcessing = false);

    if (!granted) return;

    int nextStep = _currentStep + 1;

    while (nextStep < _steps.length) {
      if (await _steps[nextStep].isAlreadyGranted()) {
        nextStep++;
      } else {
        break;
      }
    }

    if (nextStep < _steps.length) {
      HapticFeedback.lightImpact();
      setState(() => _currentStep = nextStep);
      if (_controller.hasClients) {
        _controller.nextPage(
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeInOut,
        );
      }
    } else {
      HapticFeedback.mediumImpact();
      await setOnboardingCompleted();
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const HomeScreen()),
      );
    }
  }

  // ------------------ PERMISSION HANDLERS ------------------
  Future<bool> _requestNotification() async {
    final status = await Permission.notification.request();
    return status.isGranted;
  }

  // FIXED (Store/legal #1): _requestBatteryOptimization used to live here
  // (bug #5 made it non-blocking) — removed along with the onboarding
  // step that called it. BatteryOptimizationHelper.requestDisable is now
  // only ever invoked reactively, from PrayerTimesScreen's readiness
  // banner.

  Future<bool> _requestExactAlarm() async {
    await ExactAlarmPermission.ensureEnabled();
    return await ExactAlarmPermission.isGranted();
  }

  Future<bool> _requestLocation() async {
    await Geolocator.isLocationServiceEnabled();

    var permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.deniedForever) {
      if (!mounted) return false;

      final retry = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _PermissionDialog(
          title: 'Location Permission Required',
          message:
              'Location access has been permanently denied. Please enable it from system settings to continue.',
        ),
      );

      if (retry == true) {
        await Geolocator.openAppSettings();
        return _requestLocation();
      }

      return false;
    }

    final granted =
        permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always;

    if (!granted && mounted) {
      final retry = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _PermissionDialog(
          title: 'Location Required',
          message: 'You must allow location access to continue using Saleti.',
        ),
      );

      if (retry == true) {
        return _requestLocation();
      }
    }

    return granted;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final step = _steps[_currentStep];
    final isLast = _currentStep == _steps.length - 1;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Column(
          children: [
            _header(),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 500),
                transitionBuilder: (child, animation) {
                  final slide =
                      Tween<Offset>(
                        begin: const Offset(0.15, 0),
                        end: Offset.zero,
                      ).animate(
                        CurvedAnimation(
                          parent: animation,
                          curve: Curves.easeOutCubic,
                        ),
                      );
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(position: slide, child: child),
                  );
                },
                child: _OnboardingPage(
                  key: ValueKey(_currentStep),
                  step: step,
                  stepNumber: _currentStep + 1,
                  isLastStep: isLast,
                ),
              ),
            ),
            _bottomBar(theme, isDark, isLast),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final top = MediaQuery.of(context).padding.top;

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
              padding: EdgeInsets.fromLTRB(22, top + 14, 22, 22),
              child: Column(
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white30),
                        ),
                        child: const Icon(
                          Icons.mosque_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Saleti Setup',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '${_currentStep + 1} / ${_steps.length}',
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      for (int i = 0; i < _steps.length; i++) ...[
                        if (i > 0) const SizedBox(width: 6),
                        Expanded(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 400),
                            curve: Curves.easeOutCubic,
                            height: 6,
                            decoration: BoxDecoration(
                              color: i <= _currentStep
                                  ? Colors.white
                                  : Colors.white.withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                      ],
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

  Widget _bottomBar(ThemeData theme, bool isDark, bool isLast) {
    final enabled = !_isProcessing;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
      child: SafeArea(
        top: false,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: enabled ? 1 : 0.7,
          child: Container(
            height: 58,
            decoration: BoxDecoration(
              gradient: _brandGradient,
              borderRadius: BorderRadius.circular(29),
              boxShadow: [
                BoxShadow(
                  color: primaryGreen.withValues(alpha: 0.38),
                  blurRadius: 16,
                  offset: const Offset(0, 7),
                ),
              ],
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(29),
                onTap: enabled ? _nextStep : null,
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    child: _isProcessing
                        ? const SizedBox(
                            key: ValueKey('busy'),
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2.4,
                            ),
                          )
                        : Row(
                            key: ValueKey('label-$_currentStep'),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                isLast ? 'Confirm & Start' : 'Continue',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  letterSpacing: .3,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                isLast
                                    ? Icons.check_rounded
                                    : Icons.arrow_forward_rounded,
                                color: Colors.white,
                                size: 20,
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
    );
  }
}

/// Restyled permission dialog matching the app's language.
class _PermissionDialog extends StatelessWidget {
  final String title;
  final String message;

  const _PermissionDialog({required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 400),
        padding: const EdgeInsets.fromLTRB(22, 26, 22, 20),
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
            _ringIcon(Icons.location_on_rounded, size: 120),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: theme.textTheme.bodyLarge?.color,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: theme.textTheme.bodyMedium?.color?.withValues(
                  alpha: 0.65,
                ),
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context, false),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: BorderSide(
                        color: isDark ? Colors.white24 : Colors.grey.shade300,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      'Cancel',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: theme.textTheme.bodyMedium?.color?.withValues(
                          alpha: 0.7,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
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
                        onTap: () => Navigator.pop(context, true),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 14),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.refresh_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'Retry',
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
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _OnboardingStep {
  final String title;
  final String description;
  final Future<bool> Function()? requestPermission;
  final bool isConfirmation;

  _OnboardingStep({
    required this.title,
    required this.description,
    this.requestPermission,
    this.isConfirmation = false,
  });

  Future<bool> isAlreadyGranted() async {
    if (title.contains('Location')) {
      // FIXED (bug #5): this used to also take a full high-accuracy GPS
      // fix and reverse-geocode it over the network, just to answer
      // "is location permission granted?" — slow, drains battery on
      // every check (this runs on every onboarding mount, and again for
      // every later step while skipping ahead), and reported "not
      // granted" whenever the device was offline or a fix timed out,
      // even though the permission itself was fine. A permission check
      // needs nothing more than the two calls below, matching how every
      // other step here checks itself.
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return false;

      final permission = await Geolocator.checkPermission();
      return permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always;
    } else if (title.contains('Notification')) {
      return await Permission.notification.isGranted;
    } else if (title.contains('Exact Alarm')) {
      return await ExactAlarmPermission.isGranted();
    }
    return false;
  }
}

class _OnboardingPage extends StatelessWidget {
  final _OnboardingStep step;
  final int stepNumber;
  final bool isLastStep;

  const _OnboardingPage({
    super.key,
    required this.step,
    required this.stepNumber,
    required this.isLastStep,
  });

  IconData _iconForStep(String title) {
    if (title.contains('Location')) return Icons.location_on_rounded;
    if (title.contains('Notification')) {
      return Icons.notifications_active_rounded;
    }
    if (title.contains('Exact')) return Icons.alarm_rounded;
    if (title.contains('Confirm')) return Icons.check_circle_rounded;
    return Icons.check_circle;
  }

  String _whyItMatters(String title) {
    if (title.contains('Location')) {
      return 'Used only to calculate Fajr, Dhuhr, Asr, Maghrib and Isha for your area.';
    }
    if (title.contains('Notification')) {
      return 'Lets Saleti alert you a few minutes before each prayer.';
    }
    if (title.contains('Exact')) {
      return 'Keeps prayer alerts accurate to the minute.';
    }
    return '';
  }

  Widget _scrollCentered(Widget child) {
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
              child: child,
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
    final muted = theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.65);

    if (step.isConfirmation) {
      Widget chip(IconData icon, String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: primaryGreen.withValues(alpha: isDark ? 0.16 : 0.09),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: primaryGreen),
            const SizedBox(width: 6),
            Text(
              text,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: primaryGreen,
              ),
            ),
          ],
        ),
      );

      return _scrollCentered(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 650),
              curve: Curves.elasticOut,
              builder: (context, t, child) =>
                  Transform.scale(scale: t.clamp(0.0, 1.2), child: child),
              child: _ringIcon(Icons.check_rounded),
            ),
            const SizedBox(height: 26),
            Text(
              'All Set!',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                color: theme.textTheme.bodyLarge?.color,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              step.description,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, height: 1.5, color: muted),
            ),
            const SizedBox(height: 22),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                chip(Icons.access_time_filled_rounded, 'Prayer times'),
                chip(Icons.notifications_active_rounded, 'Reminders'),
                chip(Icons.mosque_rounded, 'Azan'),
              ],
            ),
          ],
        ),
      );
    }

    final why = _whyItMatters(step.title);

    return _scrollCentered(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.85, end: 1),
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeOutBack,
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: _ringIcon(_iconForStep(step.title)),
          ),
          const SizedBox(height: 26),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: primaryGreen.withValues(alpha: isDark ? 0.16 : 0.09),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              'STEP $stepNumber',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
                color: primaryGreen,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            step.title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.bold,
              color: theme.textTheme.bodyLarge?.color,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            step.description,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, height: 1.5, color: muted),
          ),
          if (why.isNotEmpty) ...[
            const SizedBox(height: 20),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: primaryGreen.withValues(alpha: isDark ? 0.25 : 0.15),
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
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: primaryGreen.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.lock_outline_rounded,
                      size: 18,
                      color: primaryGreen,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      why,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                        color: theme.textTheme.bodyLarge?.color?.withValues(
                          alpha: 0.85,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Returns true if the user has completed onboarding
Future<bool> hasCompletedOnboarding() async {
  final box = Hive.box('app');
  return box.get('onboardingCompleted', defaultValue: false);
}

/// Marks onboarding as completed
Future<void> setOnboardingCompleted() async {
  final box = Hive.box('app');
  await box.put('onboardingCompleted', true);
}
