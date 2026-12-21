import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quran/quran.dart' as quran;
import 'package:saleti/utils/mushaf_color_settings.dart';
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

/// Loads and caches the full 604-page Uthmani-script Qur'an text dataset.

/// CHANGED: now also a ChangeNotifier — listeners are notified once the

/// one-time "widest line in the book" scan finishes in the background,

/// so a page built before that's ready can refine its font size shortly

/// after, instead of the calling code blocking on it.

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

  /// Bump when the font or mushaf_complete.json changes.
  static const String _maxWidthCacheKey = 'mushaf_max_line_width_v12';

  /// How far a line's word gaps may be squeezed, as a fraction of a space.
  /// The universal font size is chosen so the densest line still fits after
  /// squeezing by this much; the page may squeeze more (up to 0.7) as a
  /// safety margin only.
  static const double maxTighten = 0.4;

  // Widest balanced line at the reference size, for one text weight.
  double? _maxNaturalWidthAtReference;
  int _maxWeight = -1;
  bool _isWarmingUp = false;

  // Everything below depends on the text weight and is reset when it changes.
  int _cacheWeight = -1;
  double _spaceWidth = 0;
  final Map<String, double> _wordWidths = {};
  final Map<int, List<MushafLine>> _balanced = {};
  final Map<String, double> _fontSizeCache = {};

  Future<void>? _loadFuture;

  Future<void> load() {
    if (_loaded) return Future.value();
    return _loadFuture ??= _loadAndParse();
  }

  Future<void> _loadAndParse() async {
    try {
      final raw = await rootBundle.loadString(
        'assets/data/mushaf_complete.json',
        cache: false,
      );
      final parsedPages = await compute(_parseMushafPages, raw);

      // Pages must be available before the warm-up, which balances them.
      _pages.addAll(parsedPages);
      await _warmUpMaxNaturalWidth();
      _loaded = true;
    } catch (e) {
      _loadFuture = null;
      rethrow;
    }
  }

  MushafPageData? getPage(int pageNumber) => _pages[pageNumber];

  // ───────────── Measuring ─────────────

  void _syncWeight() {
    final w = MushafColorSettings().textWeight;
    if (w == _cacheWeight) return;
    _cacheWeight = w;
    _wordWidths.clear();
    _balanced.clear();
    _fontSizeCache.clear();
    _spaceWidth = _measure(' ', bold: false);
  }

  double _measure(String text, {required bool bold}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: kQuranFontFamily,
          fontSize: _referenceFontSize,
          fontWeight: bold ? FontWeight.bold : MushafColorSettings().fontWeight,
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

  double _elementWidth(MushafWordElement e) {
    if (e.type == 'ayah_end') {
      final t = '\u06DD${e.numberAr ?? ''}';
      return _wordWidths.putIfAbsent('E$t', () => _measure(t, bold: true));
    }
    final t = e.text ?? '';
    return _wordWidths.putIfAbsent('W$t', () => _measure(t, bold: false));
  }

  double _lineWidth(MushafLine line) {
    if (line.elements.isEmpty) return 0;
    var w = 0.0;
    for (final e in line.elements) {
      w += _elementWidth(e);
    }
    return w + _spaceWidth * (line.elements.length - 1);
  }

  /// Narrowest the line can get by squeezing its word gaps by [maxTighten].
  double _lineMinWidth(MushafLine line) {
    final gaps = line.elements.length - 1;
    if (gaps <= 0) return _lineWidth(line);
    return _lineWidth(line) - _spaceWidth * maxTighten * gaps;
  }

  // ───────────── Balancing ─────────────

  /// The page's lines with words redistributed for even widths. Same line
  /// numbers and the same words in the same order as [getPage].
  List<MushafLine> balancedLines(int pageNumber) {
    _syncWeight();
    final cached = _balanced[pageNumber];
    if (cached != null) return cached;

    final page = _pages[pageNumber];
    if (page == null) return const [];

    final result = _skipBalancePages.contains(pageNumber)
        ? page.lines
        : _balancePage(page);
    return _balanced[pageNumber] = result;
  }

  List<MushafLine> _balancePage(MushafPageData page) {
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
      out.addAll(_balanceRun(lines.sublist(i, j)));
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

  List<MushafLine> _balanceRun(List<MushafLine> run) {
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

    final groups = _partition(units, body.length);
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
    List<List<MushafWordElement>> units,
    int k,
  ) {
    final n = units.length;
    final p = List<double>.filled(n + 1, 0);
    for (var i = 0; i < n; i++) {
      var w = 0.0;
      for (final e in units[i]) {
        w += _elementWidth(e) + _spaceWidth;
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
          final c = prev + (d > 0 ? 2 * d * d : d * d);
          if (c < dp[m][j]) {
            dp[m][j] = c;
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

  /// Finds the widest balanced line in the book, once per text weight, and
  /// caches it. Runs in small chunks so it never freezes a frame.
  Future<void> _warmUpMaxNaturalWidth() async {
    if (_isWarmingUp || _pages.isEmpty) return;
    _syncWeight();
    final weight = _cacheWeight;
    if (_maxWeight == weight && _maxNaturalWidthAtReference != null) return;

    _isWarmingUp = true;
    final prefs = await SharedPreferences.getInstance();
    final key = '${_maxWidthCacheKey}_w$weight';

    final cached = prefs.getDouble(key);
    if (cached != null) {
      _setMax(cached, weight);
      _isWarmingUp = false;
      notifyListeners();
      return;
    }

    double maxWidth = 0;
    int maxPage = 0, maxLine = 0;
    final stats = <_LineStat>[];

    for (var n = 1; n <= 604; n++) {
      for (final line in balancedLines(n)) {
        // Measured after the allowed squeeze, so one dense line can't shrink
        // the font of the whole book more than it needs to.
        final w = _lineMinWidth(line);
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
              _lineWidth(line),
              line.elements.length - 1,
            ),
          );
        }
      }
      if (n % 8 == 0) await Future.delayed(Duration.zero);
    }

    // The weight changed while we were measuring: start over.
    if (MushafColorSettings().textWeight != weight) {
      _isWarmingUp = false;
      return _warmUpMaxNaturalWidth();
    }

    // Small safety margin for shaping across word boundaries.
    maxWidth *= 1.01;

    debugPrint(
      'Widest balanced mushaf line: page $maxPage line $maxLine '
      '(${maxWidth.toStringAsFixed(1)}px at ${_referenceFontSize}pt)',
    );

    if (kDebugMode) _debugReport(stats, maxWidth);

    await prefs.setDouble(key, maxWidth);
    _setMax(maxWidth, weight);
    _isWarmingUp = false;
    notifyListeners();
  }

  /// Debug only: how much extra space each line needs per word gap at the
  /// chosen size, in "spaces". Negative means the line is squeezed.
  void _debugReport(List<_LineStat> stats, double maxWidth) {
    if (stats.isEmpty || _spaceWidth <= 0) return;
    final extras = <double>[];
    _LineStat? worst;
    var worstExtra = -double.infinity;
    for (final s in stats) {
      if (s.gaps <= 0) continue;
      final e = (maxWidth - s.width) / (s.gaps * _spaceWidth);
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
      'Mushaf justification, extra space per gap (in spaces): '
      'median ${at(0.5).toStringAsFixed(2)}, '
      '95% ${at(0.95).toStringAsFixed(2)}, '
      'worst ${worstExtra.toStringAsFixed(2)} '
      '(page ${worst?.page} line ${worst?.line})',
    );
  }

  void _setMax(double width, int weight) {
    _maxNaturalWidthAtReference = width;
    _maxWeight = weight;
    _fontSizeCache.clear();
  }

  /// Fast and safe to call from build(). Returns the fallback while the
  /// widest-line scan for the current weight is still running.
  double computeFixedFontSize(
    double availableWidth, {
    int textScale = 20,
    double minFont = 12,
    double maxFont = 68,
  }) {
    _syncWeight();
    final normalizedScale = textScale.clamp(20, 40).toInt();
    final scaleFactor = normalizedScale / 20.0;

    if (_maxNaturalWidthAtReference == null || _maxWeight != _cacheWeight) {
      unawaited(_warmUpMaxNaturalWidth());
      return (_fallbackFontSize * scaleFactor)
          .clamp(minFont, maxFont)
          .toDouble();
    }

    final key = '${availableWidth.round()}_$normalizedScale';
    final cached = _fontSizeCache[key];
    if (cached != null) return cached;

    final fontSize =
        ((availableWidth / _maxNaturalWidthAtReference!) *
                _referenceFontSize *
                scaleFactor)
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
