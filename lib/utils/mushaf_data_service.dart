import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quran/quran.dart' as quran;
import 'package:saleti/utils/mushaf_color_settings.dart';
import 'package:saleti/utils/mushaf_font_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kQuranFontFamily = 'amiri';

class MushafWordElement {
  final String type;

  final int surah;

  final int ayah;

  String? text;

  final String? symbol;

  final String? numberAr;

  MushafWordElement({
    required this.type,

    required this.surah,

    required this.ayah,

    this.text,

    this.symbol,

    this.numberAr,
  });

  factory MushafWordElement.fromJson(Map<String, dynamic> json) {
    return MushafWordElement(
      type: json['type'],

      surah: json['surah'],

      ayah: json['ayah'],

      text: json['text'],

      symbol: json['symbol'],

      numberAr: json['number_ar'],
    );
  }

  MushafWordElement clone() {
    return MushafWordElement(
      type: type,

      surah: surah,

      ayah: ayah,

      text: text,

      symbol: symbol,

      numberAr: numberAr,
    );
  }
}

class MushafLine {
  final int lineNumber;

  final List<MushafWordElement> elements;

  /// True for a surah's closing line. It is short by design, so the page
  /// draws it at natural width instead of stretching it to the full width.
  final bool keepNatural;

  MushafLine({
    required this.lineNumber,
    required this.elements,
    this.keepNatural = false,
  });

  MushafLine asNatural() =>
      MushafLine(lineNumber: lineNumber, elements: elements, keepNatural: true);

  factory MushafLine.fromJson(Map<String, dynamic> json) {
    return MushafLine(
      lineNumber: json['line_number'],

      elements: (json['elements'] as List)
          .map((e) => MushafWordElement.fromJson(e))
          .toList(),
    );
  }
}

class MushafPageData {
  final int pageNumber;

  final List<String> surahsOnPage;

  final List<MushafLine> lines;

  MushafPageData({
    required this.pageNumber,

    required this.surahsOnPage,

    required this.lines,
  });

  factory MushafPageData.fromJson(Map<String, dynamic> json) {
    return MushafPageData(
      pageNumber: json['page_number'],

      surahsOnPage: List<String>.from(json['surahs_on_page'] ?? []),

      lines: (json['lines'] as List)
          .map((l) => MushafLine.fromJson(l))
          .toList(),
    );
  }
}

/// Runs on a background isolate via [compute] so decoding the (potentially

/// several-MB) mushaf JSON and building tens of thousands of

/// MushafPageData/MushafLine/MushafWordElement objects never blocks the UI

/// thread. This has to stay a top-level function — that's a requirement of

/// compute() — which also conveniently keeps it free of any dependency on

/// Flutter bindings, since those aren't available on a background isolate.

Map<int, MushafPageData> _parseMushafPages(String raw) {
  final Map<String, dynamic> decoded = jsonDecode(raw);

  final pages = <int, MushafPageData>{};

  decoded.forEach((key, value) {
    final pageNum = int.parse(key);

    pages[pageNum] = MushafPageData.fromJson(value);
  });

  return pages;
}

FontWeight _weightFor(int w) => switch (w) {
  400 => FontWeight.normal,
  900 => FontWeight.w900,
  _ => FontWeight.bold,
};

/// Everything measured for ONE font + weight. Kept separate so any font can
/// be measured in the background without touching the one on screen.
class _Metrics {
  final String family;
  final String ayahFamily;
  final int weight;

  _Metrics(this.family, this.ayahFamily, this.weight);

  String get id => '${family}_w$weight';

  double space = -1;
  final Map<String, double> widths = {};
  final Map<int, List<MushafLine>> balanced = {};
}

/// Loads and caches the full 604-page Uthmani-script Qur'an text dataset.
///
/// A ChangeNotifier: listeners are told when the size for the current font
/// becomes available. The scan for every font and weight runs once in the
/// background right after the data loads and is saved, so switching fonts
/// later is instant.
class MushafDataService extends ChangeNotifier {
  static final MushafDataService _instance = MushafDataService._internal();
  factory MushafDataService() => _instance;
  MushafDataService._internal();

  final Map<int, MushafPageData> _pages = {};
  bool _loaded = false;
  bool get isLoaded => _loaded;

  static const double _referenceFontSize = 23.0;
  static const double _fallbackFontSize = 23.0;

  /// Pages the app draws at natural width, so they are never re-balanced.
  static const Set<int> _skipBalancePages = {1, 2, 602, 603, 604};

  /// Bump when the fonts or mushaf_complete.json change.
  static const String _maxWidthCacheKey = 'mushaf_max_line_width_v14';

  /// How far a line's word gaps may be squeezed, as a fraction of a space.
  /// The universal font size is chosen so the densest line still fits after
  /// squeezing by this much; the page may squeeze more (up to 0.7) as a
  /// safety margin only.
  static const double maxTighten = 0.4;

  static const List<int> _allWeights = [400, 700, 900];

  // The font + weight currently on screen.
  _Metrics? _cur;

  // Widest balanced line at the reference size, per font + weight id.
  final Map<String, double> _maxWidths = {};
  final Map<String, Future<void>> _inFlight = {};
  final Map<String, double> _fontSizeCache = {};
  bool _precomputing = false;

  Future<void>? _loadFuture;

  Future<void> load() {
    if (_loaded) {
      // Loaded already: just make sure the current font is measured.
      return _ensureMax(_syncCurrent());
    }
    return _loadFuture ??= _loadAndParse();
  }

  Future<void> _loadAndParse() async {
    try {
      await MushafFontSettings().load(); // the font must be known first
      final raw = await rootBundle.loadString(
        'assets/data/mushaf_complete.json',
        cache: false,
      );
      final parsedPages = await compute(_parseMushafPages, raw);

      // Pages must be available before measuring, which balances them.
      _pages.addAll(parsedPages);
      await _ensureMax(_syncCurrent());
      _loaded = true;

      // Every other font and weight, quietly, once. Saved for next launches.
      unawaited(_precomputeAll());
    } catch (e) {
      _loadFuture = null;
      rethrow;
    }
  }

  MushafPageData? getPage(int pageNumber) => _pages[pageNumber];

  /// True once the text size for the current font and weight is known. Starts
  /// measuring it if not, and notifies listeners when done.
  bool get isSizeReady {
    if (_pages.isEmpty) return false;
    final c = _syncCurrent();
    if (_maxWidths.containsKey(c.id)) return true;
    _kick(c);
    return false;
  }

  // ───────────── Current font ─────────────

  _Metrics _syncCurrent() {
    final w = MushafColorSettings().textWeight;
    final f = MushafFontSettings().font;
    final cur = _cur;
    if (cur != null && cur.weight == w && cur.family == f.family) return cur;
    _fontSizeCache.clear();
    return _cur = _Metrics(f.family, f.ayahFamily, w);
  }

  void _kick(_Metrics c) {
    _ensureMax(c).catchError((Object e) {
      debugPrint('Mushaf size scan failed: $e');
    });
  }

  // ───────────── Measuring ─────────────

  double _measure(_Metrics c, String text, {required bool ayahMark}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: ayahMark ? c.ayahFamily : c.family,
          fontSize: _referenceFontSize,
          fontWeight: ayahMark ? FontWeight.bold : _weightFor(c.weight),
        ),
      ),
      textDirection: TextDirection.rtl,
      textScaler: TextScaler.noScaling,
      maxLines: 1,
    )..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  double _spaceOf(_Metrics c) {
    if (c.space < 0) c.space = _measure(c, ' ', ayahMark: false);
    return c.space;
  }

  double _elementWidth(_Metrics c, MushafWordElement e) {
    if (e.type == 'ayah_end') {
      final t = '\u06DD${e.numberAr ?? ''}';
      return c.widths.putIfAbsent('E$t', () => _measure(c, t, ayahMark: true));
    }
    final t = e.text ?? '';
    return c.widths.putIfAbsent('W$t', () => _measure(c, t, ayahMark: false));
  }

  double _lineWidth(_Metrics c, MushafLine line) {
    if (line.elements.isEmpty) return 0;
    var w = 0.0;
    for (final e in line.elements) {
      w += _elementWidth(c, e);
    }
    return w + _spaceOf(c) * (line.elements.length - 1);
  }

  /// Narrowest the line can get by squeezing its word gaps by [maxTighten].
  double _lineMinWidth(_Metrics c, MushafLine line) {
    final gaps = line.elements.length - 1;
    if (gaps <= 0) return _lineWidth(c, line);
    return _lineWidth(c, line) - _spaceOf(c) * maxTighten * gaps;
  }

  // ───────────── Balancing ─────────────

  /// The page's lines with words redistributed for even widths. Same line
  /// numbers and the same words in the same order as [getPage].
  List<MushafLine> balancedLines(int pageNumber) =>
      _balancedFor(_syncCurrent(), pageNumber);

  List<MushafLine> _balancedFor(_Metrics c, int pageNumber) {
    final cached = c.balanced[pageNumber];
    if (cached != null) return cached;

    final page = _pages[pageNumber];
    if (page == null) return const [];

    final result = _skipBalancePages.contains(pageNumber)
        ? page.lines
        : _balancePage(c, page);
    return c.balanced[pageNumber] = result;
  }

  List<MushafLine> _balancePage(_Metrics c, MushafPageData page) {
    final lines = [...page.lines]
      ..sort((a, b) => a.lineNumber.compareTo(b.lineNumber));

    // Split into runs of consecutive lines; the gaps are surah banners.
    final out = <MushafLine>[];
    var i = 0;
    while (i < lines.length) {
      var j = i + 1;
      while (j < lines.length &&
          lines[j].lineNumber == lines[j - 1].lineNumber + 1) {
        j++;
      }
      out.addAll(_balanceRun(c, lines.sublist(i, j)));
      i = j;
    }
    return out;
  }

  bool _endsSurah(MushafLine line) {
    if (line.elements.isEmpty) return false;
    final last = line.elements.last;
    return last.type == 'ayah_end' &&
        last.ayah == quran.getVerseCount(last.surah);
  }

  List<MushafLine> _balanceRun(_Metrics c, List<MushafLine> run) {
    // A surah's last line is short by design: leave its words alone and mark
    // it so the page draws it at natural width.
    final endsSurah = _endsSurah(run.last);
    final body = endsSurah ? run.sublist(0, run.length - 1) : run;
    final tail = endsSurah
        ? <MushafLine>[run.last.asNatural()]
        : const <MushafLine>[];

    if (body.length < 2) return [...body, ...tail];

    // An ayah-end marker always stays attached to the word before it.
    final units = <List<MushafWordElement>>[];
    for (final l in body) {
      for (final e in l.elements) {
        if (e.type == 'ayah_end' && units.isNotEmpty) {
          units.last.add(e);
        } else {
          units.add([e]);
        }
      }
    }
    if (units.length < body.length) return [...body, ...tail];

    final groups = _partition(c, units, body.length);
    if (groups == null) return [...body, ...tail];

    return [
      for (var k = 0; k < body.length; k++)
        MushafLine(
          lineNumber: body[k].lineNumber,
          elements: [for (final u in groups[k]) ...u],
        ),
      ...tail,
    ];
  }

  /// Splits [units] into [k] consecutive groups with the most even widths.
  /// Too-wide lines cost twice as much as too-narrow ones. Returns null if
  /// no valid split exists, and the caller keeps the original lines.
  List<List<List<MushafWordElement>>>? _partition(
    _Metrics c,
    List<List<MushafWordElement>> units,
    int k,
  ) {
    final n = units.length;
    final space = _spaceOf(c);
    final p = List<double>.filled(n + 1, 0);
    for (var i = 0; i < n; i++) {
      var w = 0.0;
      for (final e in units[i]) {
        w += _elementWidth(c, e) + space;
      }
      p[i + 1] = p[i] + w;
    }

    final target = p[n] / k;
    final window = math.max(4, 3 * n ~/ k + 2);
    const inf = double.infinity;

    final dp = List.generate(k + 1, (_) => List<double>.filled(n + 1, inf));
    final cut = List.generate(k + 1, (_) => List<int>.filled(n + 1, 0));
    dp[0][0] = 0;

    for (var m = 1; m <= k; m++) {
      for (var j = m; j <= n - (k - m); j++) {
        for (var i = math.max(m - 1, j - window); i < j; i++) {
          final prev = dp[m - 1][i];
          if (prev == inf) continue;
          final d = p[j] - p[i] - target;
          final cost = prev + (d > 0 ? 2 * d * d : d * d);
          if (cost < dp[m][j]) {
            dp[m][j] = cost;
            cut[m][j] = i;
          }
        }
      }
    }
    if (dp[k][n] == inf) return null;

    final groups = <List<List<MushafWordElement>>>[];
    var j = n;
    for (var m = k; m >= 1; m--) {
      final i = cut[m][j];
      groups.add(units.sublist(i, j));
      j = i;
    }
    return groups.reversed.toList();
  }

  // ───────────── Font size ─────────────

  /// Makes sure the widest-line width for [c] is known: from the saved value,
  /// or by scanning the book once. Safe to call many times at once.
  Future<void> _ensureMax(_Metrics c, {bool background = false}) {
    if (_maxWidths.containsKey(c.id)) return Future.value();
    return _inFlight[c.id] ??= _doEnsure(c, background).whenComplete(() {
      // A block body on purpose: an arrow function would return the removed
      // future, and whenComplete would then wait on itself forever.
      _inFlight.remove(c.id);
    });
  }

  Future<void> _doEnsure(_Metrics c, bool background) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '${_maxWidthCacheKey}_f${c.family}_w${c.weight}';

    var width = prefs.getDouble(key);
    if (width == null) {
      width = await _scanMax(c, background: background);
      await prefs.setDouble(key, width);
    }
    _maxWidths[c.id] = width;

    if (_cur?.id == c.id) {
      _fontSizeCache.clear();
      notifyListeners();
    }
  }

  /// Widest balanced line in the book at the reference size. Runs in small
  /// chunks so it never freezes a frame; background scans go even slower.
  Future<double> _scanMax(_Metrics c, {required bool background}) async {
    double maxWidth = 0;
    int maxPage = 0, maxLine = 0;
    final stats = <_LineStat>[];

    for (var n = 1; n <= 604; n++) {
      for (final line in _balancedFor(c, n)) {
        // Measured after the allowed squeeze, so one dense line can't shrink
        // the font of the whole book more than it needs to.
        final w = _lineMinWidth(c, line);
        if (w > maxWidth) {
          maxWidth = w;
          maxPage = n;
          maxLine = line.lineNumber;
        }
        if (kDebugMode && !line.keepNatural && !_skipBalancePages.contains(n)) {
          stats.add(
            _LineStat(
              n,
              line.lineNumber,
              _lineWidth(c, line),
              line.elements.length - 1,
            ),
          );
        }
      }
      if (background) {
        if (n % 2 == 0) {
          await Future.delayed(const Duration(milliseconds: 2));
        }
      } else if (n % 8 == 0) {
        await Future.delayed(Duration.zero);
      }
    }

    // Small safety margin for shaping across word boundaries.
    maxWidth *= 1.01;

    debugPrint(
      'Widest balanced mushaf line (${c.id}): page $maxPage line $maxLine '
      '(${maxWidth.toStringAsFixed(1)}px at ${_referenceFontSize}pt)',
    );
    if (kDebugMode) _debugReport(c, stats, maxWidth);

    return maxWidth;
  }

  /// Measures every font and weight that isn't saved yet, one at a time,
  /// starting with the current font. Runs once; results are saved.
  Future<void> _precomputeAll() async {
    if (_precomputing) return;
    _precomputing = true;
    try {
      final current = MushafFontSettings().font;
      final fonts = [
        current,
        ...MushafFontSettings.fonts.where((f) => f.key != current.key),
      ];
      final currentWeight = MushafColorSettings().textWeight;
      final weights = [
        currentWeight,
        ..._allWeights.where((w) => w != currentWeight),
      ];

      for (final f in fonts) {
        for (final w in weights) {
          final c = _Metrics(f.family, f.ayahFamily, w);
          if (_maxWidths.containsKey(c.id)) continue;
          await _ensureMax(c, background: true);
          await Future.delayed(const Duration(milliseconds: 30));
        }
      }
    } catch (e) {
      debugPrint('Mushaf background scan stopped: $e');
    } finally {
      _precomputing = false;
    }
  }

  /// Debug only: how much extra space each line needs per word gap at the
  /// chosen size, in "spaces". Negative means the line is squeezed.
  void _debugReport(_Metrics c, List<_LineStat> stats, double maxWidth) {
    final space = _spaceOf(c);
    if (stats.isEmpty || space <= 0) return;
    final extras = <double>[];
    _LineStat? worst;
    var worstExtra = -double.infinity;
    for (final s in stats) {
      if (s.gaps <= 0) continue;
      final e = (maxWidth - s.width) / (s.gaps * space);
      extras.add(e);
      if (e > worstExtra) {
        worstExtra = e;
        worst = s;
      }
    }
    if (extras.isEmpty) return;
    extras.sort();
    double at(double q) => extras[((extras.length - 1) * q).round()];
    debugPrint(
      'Mushaf justification (${c.id}), extra space per gap (in spaces): '
      'median ${at(0.5).toStringAsFixed(2)}, '
      '95% ${at(0.95).toStringAsFixed(2)}, '
      'worst ${worstExtra.toStringAsFixed(2)} '
      '(page ${worst?.page} line ${worst?.line})',
    );
  }

  /// Fast and safe to call from build(). Returns the fallback only while the
  /// size for the current font is still being measured (see [isSizeReady]).
  double computeFixedFontSize(
    double availableWidth, {
    int textScale = 20,
    double minFont = 12,
    double maxFont = 68,
  }) {
    final c = _syncCurrent();
    final normalizedScale = textScale.clamp(20, 40).toInt();
    final scaleFactor = normalizedScale / 20.0;

    final widest = _maxWidths[c.id];
    if (widest == null) {
      _kick(c);
      return (_fallbackFontSize * scaleFactor)
          .clamp(minFont, maxFont)
          .toDouble();
    }

    final key = '${availableWidth.round()}_$normalizedScale';
    final cached = _fontSizeCache[key];
    if (cached != null) return cached;

    final fontSize =
        ((availableWidth / widest) * _referenceFontSize * scaleFactor)
            .clamp(minFont, maxFont)
            .toDouble();

    _fontSizeCache[key] = fontSize;
    return fontSize;
  }
}

class _LineStat {
  final int page;
  final int line;
  final double width;
  final int gaps;

  const _LineStat(this.page, this.line, this.width, this.gaps);
}
