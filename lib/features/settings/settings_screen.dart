import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:adhan/adhan.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:saleti/utils/mushaf_color_settings.dart';
import 'package:saleti/utils/mushaf_data_service.dart';
import 'package:saleti/utils/mushaf_font_settings.dart';
import 'package:saleti/utils/notification_service.dart';
import 'package:saleti/utils/prayer_cache.dart';
import 'package:saleti/utils/religious_settings.dart';
import 'credits_screen.dart';
import 'package:saleti/utils/theme_controller.dart';

const Color _kGreen = Color(0xFF1FA45B);
const Color _kGreen2 = Color(0xFF4FC3A1);
const LinearGradient _brandGradient = LinearGradient(
  colors: [_kGreen, _kGreen2],
);

/// Sliding-pill selector, replaces SegmentedButton.
class _Segments<T> extends StatelessWidget {
  final List<({T value, String label, IconData? icon})> items;
  final T selected;
  final ValueChanged<T> onChanged;

  const _Segments({
    required this.items,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final fill = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFFF4F6F8);

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          for (final it in items)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onChanged(it.value);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    gradient: it.value == selected ? _brandGradient : null,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: it.value == selected
                        ? [
                            BoxShadow(
                              color: _kGreen.withValues(alpha: 0.3),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (it.icon != null) ...[
                        Icon(
                          it.icon,
                          size: 17,
                          color: it.value == selected
                              ? Colors.white
                              : theme.textTheme.bodyMedium?.color,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          it.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: it.value == selected
                                ? Colors.white
                                : theme.textTheme.bodyMedium?.color,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// FIXED (polish #2): calculation method, madhab, high-latitude rule, and
/// per-prayer minute adjustments were hard-coded before ReligiousSettings
/// existed. This is the UI for it — reached from a settings icon next to
/// the theme toggle on the Prayer tab's header.
///
/// Deliberately edits a LOCAL copy of the settings, not
/// ReligiousSettings' static fields directly, until Save is tapped —
/// mutating those live would affect prayer-time calculations used
/// elsewhere in the app (other tabs stay alive via IndexedStack) while
/// the user is still mid-edit and hasn't confirmed anything.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const int _maxAdjustmentMinutes = 30;
  static const int _maxHijriOffsetDays = 2;

  late CalculationMethod _method;
  late Madhab _madhab;
  late HighLatitudeRule _highLatitudeRule;
  late Map<String, int> _adjustments;
  late int _hijriOffset;
  bool _saving = false;

  late Color? _textLight, _textDark, _ayahLight, _ayahDark;

  late int _textWeight;

  late String _fontKey;

  late bool _pageFlip;

  late Color? _bannerLight, _bannerDark, _labelLight, _labelDark;

  late Color? _basmalaLight, _basmalaDark;

  /// True when any local edit differs from the saved settings.
  bool get _hasChanges {
    final mc = MushafColorSettings();

    bool adjustmentsChanged() {
      for (final p in ReligiousSettings.adjustablePrayers) {
        if ((_adjustments[p] ?? 0) !=
            (ReligiousSettings.adjustmentsMinutes[p] ?? 0)) {
          return true;
        }
      }
      return false;
    }

    return _method != ReligiousSettings.method ||
        _madhab != ReligiousSettings.madhab ||
        _highLatitudeRule != ReligiousSettings.highLatitudeRule ||
        _hijriOffset != ReligiousSettings.hijriDayOffset ||
        adjustmentsChanged() ||
        _textWeight != mc.textWeight ||
        _fontKey != MushafFontSettings().key ||
        _pageFlip != mc.pageFlip ||
        _textLight != mc.textLight ||
        _textDark != mc.textDark ||
        _ayahLight != mc.ayahLight ||
        _ayahDark != mc.ayahDark ||
        _bannerLight != mc.bannerLight ||
        _bannerDark != mc.bannerDark ||
        _labelLight != mc.labelLight ||
        _labelDark != mc.labelDark ||
        _basmalaLight != mc.basmalaLight ||
        _basmalaDark != mc.basmalaDark;
  }

  // Same line box (Amiri's) for every preview font, so letters sit at the same
  // height whichever font is chosen, as on the real page.
  StrutStyle _strut(double size) =>
      StrutStyle(fontFamily: 'amiri', fontSize: size, forceStrutHeight: true);

  String get _previewFamily => MushafFontSettings.byKey(_fontKey).family;

  FontWeight get _previewWeight => switch (_textWeight) {
    400 => FontWeight.normal,
    900 => FontWeight.w900,
    _ => FontWeight.bold,
  };

  final ThemeController _themeController = ThemeController();

  @override
  void initState() {
    super.initState();
    _method = ReligiousSettings.method;
    _madhab = ReligiousSettings.madhab;
    _highLatitudeRule = ReligiousSettings.highLatitudeRule;
    _adjustments = Map<String, int>.from(ReligiousSettings.adjustmentsMinutes);
    _hijriOffset = ReligiousSettings.hijriDayOffset;
    final mc = MushafColorSettings();
    _textLight = mc.textLight;
    _textDark = mc.textDark;
    _ayahLight = mc.ayahLight;
    _ayahDark = mc.ayahDark;
    _bannerLight = mc.bannerLight;
    _bannerDark = mc.bannerDark;
    _labelLight = mc.labelLight;
    _labelDark = mc.labelDark;
    _basmalaLight = mc.basmalaLight;
    _basmalaDark = mc.basmalaDark;
    _textWeight = mc.textWeight;
    _pageFlip = mc.pageFlip;
    _fontKey = MushafFontSettings().key;
    // The saved font may not be read yet if Mushaf was never opened.
    MushafFontSettings().load().then((_) {
      if (mounted) setState(() => _fontKey = MushafFontSettings().key);
    });
    // Measure every font in the background now, so switching is instant.
    MushafDataService().load().catchError((Object _) {});
  }

  Future<void> _save() async {
    setState(() => _saving = true);

    ReligiousSettings.method = _method;
    ReligiousSettings.madhab = _madhab;
    ReligiousSettings.highLatitudeRule = _highLatitudeRule;
    ReligiousSettings.adjustmentsMinutes
      ..clear()
      ..addAll(_adjustments);
    ReligiousSettings.hijriDayOffset = _hijriOffset;
    await ReligiousSettings.save();

    final mc = MushafColorSettings();
    mc.textLight = _textLight;
    mc.textDark = _textDark;
    mc.ayahLight = _ayahLight;
    mc.ayahDark = _ayahDark;
    mc.bannerLight = _bannerLight;
    mc.bannerDark = _bannerDark;
    mc.labelLight = _labelLight;
    mc.labelDark = _labelDark;
    mc.basmalaLight = _basmalaLight;
    mc.basmalaDark = _basmalaDark;
    mc.textWeight = _textWeight;
    mc.pageFlip = _pageFlip;
    await mc.save();
    await MushafFontSettings().save(_fontKey);

    // The calculation itself just changed, so every prayer and azan alarm
    // needs recomputing against it — not just today's reminder settings.
    if (PrayerCache().hasLocation) {
      await NotificationService.rescheduleAllForToday(
        PrayerCache().calculatePrayerTimes(),
      );
    }

    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: _kGreen,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          content: const Row(
            children: [
              Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
              SizedBox(width: 8),
              Text('Settings saved'),
            ],
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Widget _modeColors(
    ThemeData theme,
    bool isDark, {
    required String title,
    required Color bg,
    required Color defaultText,
    required Color? text,
    required Color? ayah,
    required Color? banner,
    required Color? basmala,
    required Color? pageLabel,
    required ValueChanged<Color?> onText,
    required ValueChanged<Color?> onAyah,
    required ValueChanged<Color?> onBanner,
    required ValueChanged<Color?> onBasmala,
    required ValueChanged<Color?> onPageLabel,
  }) {
    final labelStyle = TextStyle(
      fontFamily: _previewFamily,
      fontSize: 13,
      fontWeight: FontWeight.bold,
      color: pageLabel ?? text ?? defaultText,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: _kGreen.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                bg.computeLuminance() < 0.5
                    ? Icons.dark_mode_rounded
                    : Icons.light_mode_rounded,
                size: 17,
                color: _kGreen,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              title,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: theme.textTheme.bodyLarge?.color,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // Live preview on that mode's background
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: Colors.grey.withValues(alpha: 0.25),
              width: 1.5,
            ),
          ),
          child: Column(
            children: [
              // Top labels: juz (right) and surah (left), like the real page
              Directionality(
                textDirection: TextDirection.rtl,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('الجزء 1', style: labelStyle, strutStyle: _strut(13)),
                    Text('الفاتحة', style: labelStyle, strutStyle: _strut(13)),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              // Surah name on the banner image
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 350),
                  child: AspectRatio(
                    aspectRatio: 550 / 62,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final previewIsDark = bg.computeLuminance() < 0.5;
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.asset(
                              previewIsDark
                                  ? 'assets/images/surah_name_frame_dark.png'
                                  : 'assets/images/surah_name_frame_light.png',
                              fit: BoxFit.fill,
                            ),
                            Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: constraints.maxWidth * 0.16,
                              ),
                              child: Center(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'سورة الفاتحة',
                                    maxLines: 1,
                                    strutStyle: _strut(22),
                                    style: TextStyle(
                                      fontFamily: _previewFamily,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 22,
                                      color: banner ?? text ?? defaultText,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              // Basmala
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text(
                  'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ',
                  strutStyle: _strut(20),
                  style: TextStyle(
                    fontFamily: _previewFamily,
                    fontSize: 20,
                    color: basmala ?? text ?? defaultText,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              // Regular verse + ayah number
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text.rich(
                  strutStyle: _strut(22),
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'الْحَمْدُ لِلَّهِ رَبِّ الْعَالَمِينَ ',
                        style: TextStyle(
                          fontFamily: _previewFamily,
                          fontSize: 22,
                          fontWeight: _previewWeight,
                          color: text ?? defaultText,
                        ),
                      ),
                      TextSpan(
                        text: '\u06DD٢',
                        style: TextStyle(
                          fontFamily: MushafFontSettings.byKey(
                            _fontKey,
                          ).ayahFamily,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: ayah ?? Colors.lightBlue,
                        ),
                      ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 10),
              // Bottom label: page number
              Text('1', style: labelStyle, strutStyle: _strut(13)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _colorTile(
          theme,
          isDark,
          label: 'Page labels color (surah, juz, page no.)',
          current: pageLabel,
          fallback: text ?? defaultText,
          onChanged: onPageLabel,
        ),
        _colorTile(
          theme,
          isDark,
          label: 'Surah name color',
          current: banner,
          fallback: text ?? defaultText,
          onChanged: onBanner,
        ),
        _colorTile(
          theme,
          isDark,
          label: 'Basmala color',
          current: basmala,
          fallback: text ?? defaultText,
          onChanged: onBasmala,
        ),
        _colorTile(
          theme,
          isDark,
          label: 'Text color',
          current: text,
          fallback: defaultText,
          onChanged: onText,
        ),
        _colorTile(
          theme,
          isDark,
          label: 'Ayah number color',
          current: ayah,
          fallback: Colors.lightBlue,
          onChanged: onAyah,
        ),
      ],
    );
  }

  Widget _fontTile(ThemeData theme, bool isDark, MushafFont f) {
    final selected = f.key == _fontKey;
    final fill = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFFF4F6F8);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? _kGreen.withValues(alpha: isDark ? 0.16 : 0.08)
            : fill,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _fontKey = f.key);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? _kGreen : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        f.label,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: theme.textTheme.bodyLarge?.color,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        f.note,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: theme.textTheme.bodyMedium?.color?.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(
                          'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ',
                          strutStyle: _strut(22),
                          style: TextStyle(
                            fontFamily: f.family,
                            fontSize: 22,
                            fontWeight: _previewWeight,
                            color: theme.textTheme.bodyLarge?.color,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: selected
                      ? _kGreen
                      : theme.textTheme.bodyMedium?.color?.withValues(
                          alpha: 0.35,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _colorTile(
    ThemeData theme,
    bool isDark, {
    required String label,
    required Color? current,
    required Color fallback,
    required ValueChanged<Color?> onChanged,
  }) {
    final shown = current ?? fallback;
    final hex =
        '#${shown.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
    final fill = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFFF4F6F8);

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () async {
            HapticFeedback.selectionClick();
            final picked = await _pickColor(shown);
            if (picked != null) onChanged(picked);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: shown,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.grey.withValues(alpha: 0.5),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: shown.withValues(alpha: 0.35),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: theme.textTheme.bodyLarge?.color,
                        ),
                      ),
                      Text(
                        current == null ? 'Default' : hex,
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.textTheme.bodyMedium?.color?.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (current != null)
                  IconButton(
                    tooltip: 'Reset to default',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.restart_alt_rounded,
                      size: 20,
                      color: _kGreen,
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      onChanged(null);
                    },
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: Icon(
                      Icons.colorize_rounded,
                      size: 18,
                      color: _kGreen,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<Color?> _pickColor(Color initial) {
    Color temp = initial;
    return showDialog<Color>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx); // fresh, tied to the dialog
        return AlertDialog(
          backgroundColor: theme.cardColor,
          contentPadding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
          content: SingleChildScrollView(
            child: ColorPicker(
              pickerColor: initial,
              onColorChanged: (c) => temp = c,
              enableAlpha: false,
              hexInputBar: true,
              labelTypes: const [],
              pickerAreaHeightPercent: 0.7,
            ),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _kGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => Navigator.pop(ctx, temp),
              child: const Text(
                'Select',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );
  }

  String _methodLabel(CalculationMethod m) {
    switch (m) {
      case CalculationMethod.muslim_world_league:
        return 'Muslim World League';
      case CalculationMethod.egyptian:
        return 'Egyptian General Authority of Survey';
      case CalculationMethod.karachi:
        return 'University of Islamic Sciences, Karachi';
      case CalculationMethod.umm_al_qura:
        return 'Umm al-Qura University, Makkah';
      case CalculationMethod.dubai:
        return 'Dubai (UAE)';
      case CalculationMethod.singapore:
        return 'Singapore / Malaysia / Indonesia';
      case CalculationMethod.tehran:
        return 'Institute of Geophysics, Tehran';
      case CalculationMethod.north_america:
        return 'ISNA (North America)';
      case CalculationMethod.other:
        return 'Other / Custom';
      default:
        return m.name
            .split('_')
            .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
            .join(' ');
    }
  }

  String _highLatLabel(HighLatitudeRule r) {
    switch (r) {
      case HighLatitudeRule.middle_of_the_night:
        return 'Middle of the night';
      case HighLatitudeRule.seventh_of_the_night:
        return 'Seventh of the night';
      case HighLatitudeRule.twilight_angle:
        return 'Twilight angle (recommended)';
      default:
        return r.name;
    }
  }

  String _prayerLabel(String key) {
    if (key == 'isha') return 'Isha';
    return key[0].toUpperCase() + key.substring(1);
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
            color: _kGreen.withValues(alpha: 0.28),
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
                  // Same height as the old AppBar, with its title.
                  SizedBox(
                    height: kToolbarHeight,
                    child: Center(
                      child: Text(
                        'Settings',
                        style:
                            (Theme.of(context).appBarTheme.titleTextStyle ??
                                    Theme.of(context).textTheme.titleLarge)
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                      ),
                    ),
                  ),
                  // Original header content and padding.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 6, 18, 24),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Make it yours',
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
                                child: const Text(
                                  'Prayer times, Hijri, Mushaf & theme',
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
                            Icons.tune_rounded,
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

  Widget _saveButton() {
    return AnimatedScale(
      scale: _saving ? 0.97 : 1,
      duration: const Duration(milliseconds: 150),
      child: Container(
        decoration: BoxDecoration(
          gradient: _brandGradient,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
          boxShadow: [
            BoxShadow(
              color: _kGreen.withValues(alpha: 0.45),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(30),
            onTap: _saving ? null : _save,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _saving
                        ? const SizedBox(
                            key: ValueKey('busy'),
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.check_rounded,
                            key: ValueKey('idle'),
                            color: Colors.white,
                            size: 21,
                          ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    _saving ? 'Saving…' : 'Save settings',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      letterSpacing: 0.3,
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

  Widget _hint(ThemeData theme, bool isDark, String text) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kGreen.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.info_outline_rounded, size: 16, color: _kGreen),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: theme.textTheme.bodyMedium?.color?.withValues(
                  alpha: 0.75,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final fieldFill = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFFF4F6F8);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      floatingActionButton: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.6),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        ),
        // `|| _saving` keeps the button (and its spinner) on screen while the
        // save runs, since the saved values already match the edits by then.
        child: (_hasChanges || _saving)
            ? KeyedSubtree(key: const ValueKey('save'), child: _saveButton())
            : const SizedBox.shrink(key: ValueKey('none')),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Column(
          children: [
            _header(),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  (_hasChanges || _saving) ? 100 : 24,
                ),
                children: [
                  _sectionCard(
                    theme,
                    isDark,
                    icon: Icons.access_time_filled_rounded,
                    title: 'Prayer calculation',
                    children: [
                      _hint(
                        theme,
                        isDark,
                        'Changes here affect every prayer time and azan alarm in the app.',
                      ),
                      const SizedBox(height: 16),
                      _label(theme, 'Calculation method'),
                      DropdownButtonFormField<CalculationMethod>(
                        value: _method,
                        isExpanded: true,
                        dropdownColor: theme.cardColor,
                        borderRadius: BorderRadius.circular(16),
                        decoration: _fieldDecoration(isDark),
                        items: CalculationMethod.values
                            .map(
                              (m) => DropdownMenuItem(
                                value: m,
                                child: Text(
                                  _methodLabel(m),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (m) {
                          if (m != null) setState(() => _method = m);
                        },
                      ),
                      const SizedBox(height: 16),
                      _label(theme, 'Madhab (affects Asr time)'),
                      _Segments<Madhab>(
                        items: const [
                          (value: Madhab.shafi, label: 'Shafi', icon: null),
                          (value: Madhab.hanafi, label: 'Hanafi', icon: null),
                        ],
                        selected: _madhab,
                        onChanged: (m) => setState(() => _madhab = m),
                      ),
                      const SizedBox(height: 16),
                      _label(theme, 'High-latitude rule'),
                      DropdownButtonFormField<HighLatitudeRule>(
                        value: _highLatitudeRule,
                        isExpanded: true,
                        dropdownColor: theme.cardColor,
                        borderRadius: BorderRadius.circular(16),
                        decoration: _fieldDecoration(isDark),
                        items: HighLatitudeRule.values
                            .map(
                              (r) => DropdownMenuItem(
                                value: r,
                                child: Text(
                                  _highLatLabel(r),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (r) {
                          if (r != null) setState(() => _highLatitudeRule = r);
                        },
                      ),
                      const SizedBox(height: 20),
                      _label(
                        theme,
                        'Manual adjustments (minutes)',
                        subtitle:
                            'Nudge individual prayers to match your local mosque, if needed.',
                      ),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: fieldFill,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          children: [
                            for (final prayer
                                in ReligiousSettings.adjustablePrayers)
                              _adjustmentRow(theme, isDark, prayer),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _sectionCard(
                    theme,
                    isDark,
                    icon: Icons.calendar_month_rounded,
                    title: 'Hijri calendar',
                    children: [
                      _hint(
                        theme,
                        isDark,
                        "Hijri dates are calculated (Umm al-Qura), which can differ "
                        "from your local mosque's moon-sighting announcement by a "
                        "day. Adjust here if needed — this also affects Eid "
                        "detection.",
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: fieldFill,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Date offset',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: theme.textTheme.bodyLarge?.color,
                                ),
                              ),
                            ),
                            _stepperRow(
                              theme,
                              isDark,
                              highlight: _hijriOffset != 0,
                              width: 96,
                              label: _hijriOffset == 0
                                  ? 'None'
                                  : '${_hijriOffset > 0 ? '+' : ''}$_hijriOffset day${_hijriOffset.abs() == 1 ? '' : 's'}',
                              onDecrement: _hijriOffset > -_maxHijriOffsetDays
                                  ? () => setState(() => _hijriOffset--)
                                  : null,
                              onIncrement: _hijriOffset < _maxHijriOffsetDays
                                  ? () => setState(() => _hijriOffset++)
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _sectionCard(
                    theme,
                    isDark,
                    icon: Icons.menu_book_rounded,
                    title: 'Mushaf text',
                    children: [
                      _label(
                        theme,
                        'Font',
                        subtitle:
                            'Applies to the Qur\'an text. Line spacing adjusts to each font.',
                      ),
                      for (final f in MushafFontSettings.fonts)
                        _fontTile(theme, isDark, f),
                      const SizedBox(height: 16),
                      _label(theme, 'Text weight'),
                      _Segments<int>(
                        items: const [
                          (value: 400, label: 'Normal', icon: null),
                          (value: 700, label: 'Bold', icon: null),
                          (value: 900, label: 'W900', icon: null),
                        ],
                        selected: _textWeight,
                        onChanged: (w) => setState(() => _textWeight = w),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                        decoration: BoxDecoration(
                          color: fieldFill,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          activeThumbColor: Colors.white,
                          activeTrackColor: _kGreen,
                          title: Text(
                            'Page flip animation',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              color: theme.textTheme.bodyLarge?.color,
                            ),
                          ),
                          subtitle: Text(
                            'Turn pages like a book. Turn off for a plain slide.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: theme.textTheme.bodyMedium?.color
                                  ?.withValues(alpha: 0.55),
                            ),
                          ),
                          value: _pageFlip,
                          onChanged: (v) {
                            HapticFeedback.selectionClick();
                            setState(() => _pageFlip = v);
                          },
                        ),
                      ),
                      const SizedBox(height: 20),
                      _modeColors(
                        theme,
                        isDark,
                        title: 'Light mode',
                        bg: const Color(0xFFFFFFFF),
                        defaultText: Colors.black,
                        text: _textLight,
                        ayah: _ayahLight,
                        banner: _bannerLight,
                        pageLabel: _labelLight,
                        basmala: _basmalaLight,
                        onText: (c) => setState(() => _textLight = c),
                        onAyah: (c) => setState(() => _ayahLight = c),
                        onBanner: (c) => setState(() => _bannerLight = c),
                        onPageLabel: (c) => setState(() => _labelLight = c),
                        onBasmala: (c) => setState(() => _basmalaLight = c),
                      ),
                      const SizedBox(height: 22),
                      _modeColors(
                        theme,
                        isDark,
                        title: 'Dark mode',
                        bg: const Color(0xFF121212),
                        defaultText: Colors.white,
                        text: _textDark,
                        ayah: _ayahDark,
                        banner: _bannerDark,
                        pageLabel: _labelDark,
                        basmala: _basmalaDark,
                        onText: (c) => setState(() => _textDark = c),
                        onAyah: (c) => setState(() => _ayahDark = c),
                        onBanner: (c) => setState(() => _bannerDark = c),
                        onPageLabel: (c) => setState(() => _labelDark = c),
                        onBasmala: (c) => setState(() => _basmalaDark = c),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _sectionCard(
                    theme,
                    isDark,
                    icon: Icons.palette_rounded,
                    title: 'Appearance',
                    children: [
                      _label(theme, 'Theme'),
                      ListenableBuilder(
                        listenable: _themeController,
                        builder: (context, _) => _Segments<AppThemeMode>(
                          items: const [
                            (
                              value: AppThemeMode.light,
                              label: 'Light',
                              icon: Icons.light_mode_rounded,
                            ),
                            (
                              value: AppThemeMode.dark,
                              label: 'Dark',
                              icon: Icons.dark_mode_rounded,
                            ),
                            (
                              value: AppThemeMode.system,
                              label: 'Auto',
                              icon: Icons.brightness_auto_rounded,
                            ),
                          ],
                          selected: _themeController.mode,
                          onChanged: (m) => _themeController.setMode(m),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // Amiri font / Qur'an text / mushaf data / frame image
                  // attribution and the open-source licenses page.
                  _sectionCard(
                    theme,
                    isDark,
                    icon: Icons.info_rounded,
                    title: 'About',
                    children: [
                      Material(
                        color: fieldFill,
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const CreditsScreen(),
                              ),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: _kGreen.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(
                                    Icons.favorite_rounded,
                                    size: 18,
                                    color: _kGreen,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    'Credits & Licenses',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: theme.textTheme.bodyLarge?.color,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  color: theme.textTheme.bodyMedium?.color
                                      ?.withValues(alpha: 0.4),
                                ),
                              ],
                            ),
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
      ),
    );
  }

  Widget _sectionCard(
    ThemeData theme,
    bool isDark, {
    required IconData icon,
    required String title,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: _kGreen.withValues(alpha: isDark ? 0.18 : 0.10),
        ),
        boxShadow: [
          BoxShadow(
            color: _kGreen.withValues(alpha: isDark ? 0.10 : 0.07),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: _brandGradient,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: _kGreen.withValues(alpha: 0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Icon(icon, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                  color: theme.textTheme.bodyLarge?.color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }

  Widget _label(ThemeData theme, String text, {String? subtitle}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 3.5,
                height: 13,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [_kGreen, _kGreen2],
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  text,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: theme.textTheme.bodyLarge?.color,
                  ),
                ),
              ),
            ],
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 3, left: 11.5),
              child: Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11.5,
                  color: theme.textTheme.bodyMedium?.color?.withValues(
                    alpha: 0.55,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  InputDecoration _fieldDecoration(bool isDark) {
    OutlineInputBorder b(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: c, width: w),
    );
    return InputDecoration(
      filled: true,
      fillColor: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : const Color(0xFFF4F6F8),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: b(Colors.transparent),
      enabledBorder: b(Colors.transparent),
      focusedBorder: b(_kGreen.withValues(alpha: 0.5), 1.5),
    );
  }

  Widget _adjustmentRow(ThemeData theme, bool isDark, String prayer) {
    final minutes = _adjustments[prayer] ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _prayerLabel(prayer),
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: theme.textTheme.bodyLarge?.color,
              ),
            ),
          ),
          _stepperRow(
            theme,
            isDark,
            highlight: minutes != 0,
            label: '${minutes > 0 ? '+' : ''}$minutes min',
            onDecrement: minutes > -_maxAdjustmentMinutes
                ? () => setState(() => _adjustments[prayer] = minutes - 1)
                : null,
            onIncrement: minutes < _maxAdjustmentMinutes
                ? () => setState(() => _adjustments[prayer] = minutes + 1)
                : null,
          ),
        ],
      ),
    );
  }

  Widget _stepperRow(
    ThemeData theme,
    bool isDark, {
    required String label,
    required VoidCallback? onDecrement,
    required VoidCallback? onIncrement,
    bool highlight = false,
    double width = 68,
  }) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: highlight
              ? _kGreen.withValues(alpha: 0.5)
              : _kGreen.withValues(alpha: isDark ? 0.2 : 0.12),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _stepperButton(Icons.remove_rounded, onDecrement, isDark),
          SizedBox(
            width: width,
            child: Text(
              label,
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: highlight ? _kGreen : theme.textTheme.bodyLarge?.color,
              ),
            ),
          ),
          _stepperButton(Icons.add_rounded, onIncrement, isDark),
        ],
      ),
    );
  }

  Widget _stepperButton(IconData icon, VoidCallback? onTap, bool isDark) {
    final enabled = onTap != null;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: enabled
          ? () {
              HapticFeedback.selectionClick();
              onTap();
            }
          : null,
      child: Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: enabled
              ? _kGreen.withValues(alpha: isDark ? 0.18 : 0.10)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          icon,
          size: 18,
          color: enabled ? _kGreen : Colors.grey.withValues(alpha: 0.5),
        ),
      ),
    );
  }
}
