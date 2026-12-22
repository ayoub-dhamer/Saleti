import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One selectable Mushaf text font.
///
/// [family] must match the `family:` name in pubspec.yaml exactly.
class MushafFont {
  final String key; // saved in preferences, never change it once released
  final String label; // shown in Settings
  final String family; // pubspec.yaml family name

  /// Font used for the end-of-ayah marker and its number. Some fonts only
  /// draw the number inside the circle when the text is shaped a certain way,
  /// so they borrow the marker from a font that always does.
  final String ayahFamily;
  final String note; // one short line under the label

  const MushafFont({
    required this.key,
    required this.label,
    required this.family,
    required this.ayahFamily,
    required this.note,
  });
}

/// Which font the Mushaf body text is drawn in.
///
/// To add a font: put the .ttf in assets/fonts/, add a `family:` block in
/// pubspec.yaml, and add one [MushafFont] to [fonts] below. Nothing else.
class MushafFontSettings extends ChangeNotifier {
  static final MushafFontSettings _instance = MushafFontSettings._();
  factory MushafFontSettings() => _instance;
  MushafFontSettings._();

  static const String _prefsKey = 'mushaf_font_key';

  static const List<MushafFont> fonts = [
    MushafFont(
      key: 'amiri',
      label: 'Amiri',
      family: 'amiri', // same name the app has always used
      ayahFamily: 'amiri',
      note: 'Classic naskh. The default.',
    ),
    MushafFont(
      key: 'amiri_quran',
      label: 'Amiri Quran',
      family: 'AmiriQuran',
      ayahFamily: 'AmiriQuran',
      note: 'Amiri tuned for Qur\'anic text and its marks.',
    ),
    MushafFont(
      key: 'scheherazade',
      label: 'Scheherazade New',
      family: 'ScheherazadeNew',
      ayahFamily: 'amiri', // its own marker splits the number from the circle
      note: 'Open, clear letters with full Uthmani marks.',
    ),
    MushafFont(
      key: 'noto_naskh',
      label: 'Noto Naskh',
      family: 'NotoNaskhArabic',
      ayahFamily: 'NotoNaskhArabic',
      note: 'Clean, modern and compact.',
    ),
  ];

  static MushafFont byKey(String key) =>
      fonts.firstWhere((f) => f.key == key, orElse: () => fonts.first);

  String _key = fonts.first.key;
  Future<void>? _loading;

  String get key => _key;
  MushafFont get font => byKey(_key);
  String get family => font.family;
  String get ayahFamily => font.ayahFamily;

  /// Safe to call many times; reads preferences once.
  Future<void> load() => _loading ??= _read();

  Future<void> _read() async {
    final prefs = await SharedPreferences.getInstance();
    _key = byKey(prefs.getString(_prefsKey) ?? fonts.first.key).key;
  }

  Future<void> save(String key) async {
    final next = byKey(key).key;
    if (next == _key) return;
    _key = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, next);
    notifyListeners();
  }
}
