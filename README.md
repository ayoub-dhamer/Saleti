# saleti

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## The python script used to get the json file for the mushaf data

#!/usr/bin/env python3
"""Fetch the 604-page, 15-line Madani mushaf from Quran.com and validate it."""

import json
import statistics
import sys
import time
import unicodedata
import urllib.error
import urllib.request
from collections import defaultdict
from pathlib import Path

API = "https://api.quran.com/api/v4"
OUTPUT = "mushaf_complete.json"
REPORT = "mushaf_report.txt"
DEBUG = "mushaf_debug.txt"
CACHE_DIR = Path("mushaf_cache")

TOTAL_PAGES = 604
TOTAL_AYAHS = 6236
TOTAL_WORDS = 77429  # words excluding ayah-end markers, per Quran.com data
LINES_PER_PAGE = 15
PER_PAGE = 50  # API maximum; the default of 10 truncates pages
MUSHAF_ID = None  # set only if you need to pin a specific layout
DEBUG_PAGES = (531, 533, 534)
MAX_ORDER_REPORTS = 60

WORD_FIELDS = "text_uthmani,line_number,char_type_name,page_number,position"

# Marks removed from word text (decoration/annotation only, no letters lost):
#   U+06D6-U+06DB  waqf (stopping) signs
#                  (U+06DC small high seen is NOT here: it marks a changed
#                   pronunciation, e.g. the sad/seen in bastatan, and is kept)
#   U+06DE         start of rub el hizb
#   U+06DF         small high rounded zero
#   U+06E0         small high upright rectangular zero
#   U+06E2         small high meem   (iqlab mark; review whether to keep)
#   U+06E9         place of sajdah
#   U+06EA-U+06ED  small low/high stop and meem marks (U+06ED is an iqlab meem)
STRIP_CHARS = [
    *range(0x06D6, 0x06DC),
    0x06DE,
    0x06DF,
    0x06E0,
    0x06E2,
    0x06E9,
    *range(0x06EA, 0x06EE),
]
STRIP_TABLE = dict.fromkeys(STRIP_CHARS)  # maps each to None = delete

# ── Line balancing ──
BALANCE_LINES = False
KEEP_SURAH_LAST_LINE = True  # leave a surah's short last line alone
SKIP_BALANCE_PAGES = {1, 2, 602, 603, 604}  # centered pages in the app

END_WIDTH = 3.0  # an ayah-end marker with its number
SPACE_WIDTH = 0.6  # per element, for the space after it
WIDE_LETTERS = set("سشصضعغفقكمهـ")
NARROW_LETTERS = set("اإأآلرزوذدىي")


def strip_marks(text):
    return text.translate(STRIP_TABLE)


class Stats:
    def __init__(self):
        self.issues = []  # problems found while building
        self.char_types = defaultdict(int)  # every char type returned by the API
        self.moved = defaultdict(
            int
        )  # items placed on a page other than the one requested
        self.duplicates = 0  # items skipped because already seen
        self.words_kept = 0
        self.positions = defaultdict(set)  # (surah, ayah) -> word positions kept
        self.ayah_ends = defaultdict(int)  # (surah, ayah) -> end markers placed
        self.recovered = []  # markers placed by the fallback
        self.placed = []  # (surah, ayah, is_end, pos, page, line)
        self.marks_removed = 0  # marks stripped from word text
        self.empty_words = 0  # items that were only a mark
        self.unique_words = 0  # distinct word items collected from the API
        self.balanced_lines = 0  # lines whose content changed when balancing


# ───────────── Networking ─────────────


def get_json(url, retries=6):
    delay = 1.0
    err = ""
    for attempt in range(1, retries + 1):
        wait = delay
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
            with urllib.request.urlopen(req, timeout=30) as resp:
                return json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as e:
            err = f"HTTP {e.code}"
            retry_after = e.headers.get("Retry-After", "")
            if e.code == 429 and retry_after.isdigit():
                wait = float(retry_after)
            elif 400 <= e.code < 500 and e.code not in (408, 429):
                raise RuntimeError(f"{err}: {url}")  # permanent, do not retry
        except Exception as e:  # network errors, bad JSON, timeouts
            err = str(e)
        if attempt == retries:
            raise RuntimeError(f"Failed after {retries} attempts: {url} ({err})")
        time.sleep(wait)
        delay = min(delay * 2, 30)


def fetch_surahs():
    data = get_json(f"{API}/chapters")
    return {s["id"]: s for s in data["chapters"]}


def fetch_page_verses(page):
    """All verses returned for a page, following pagination. Cached on disk."""
    CACHE_DIR.mkdir(exist_ok=True)
    cache = CACHE_DIR / f"page_{page:03d}.json"
    if cache.exists():
        return json.loads(cache.read_text(encoding="utf-8"))

    verses, current = [], 1
    while True:
        url = (
            f"{API}/verses/by_page/{page}?words=true&word_fields={WORD_FIELDS}"
            f"&per_page={PER_PAGE}&page={current}"
        )
        if MUSHAF_ID is not None:
            url += f"&mushaf={MUSHAF_ID}"
        data = get_json(url)
        verses.extend(data.get("verses", []))
        nxt = (data.get("pagination") or {}).get("next_page")
        if not nxt:
            break
        current = nxt
        time.sleep(0.05)

    tmp = cache.with_suffix(".tmp")
    tmp.write_text(json.dumps(verses, ensure_ascii=False), encoding="utf-8")
    tmp.replace(cache)  # a crash never leaves a half-written cache file
    return verses


# ───────────── Collection: put every word on ITS OWN page and line ─────────────


def collect_words(st):
    """raw[page][line] -> list of (surah, ayah, position, ctype, word)."""
    raw = defaultdict(lambda: defaultdict(list))
    seen = set()

    for requested in range(1, TOTAL_PAGES + 1):
        print(f"Processing page {requested}/{TOTAL_PAGES}...", end="\r")
        for verse in fetch_page_verses(requested):
            surah, ayah = (int(x) for x in verse["verse_key"].split(":"))
            for w in verse.get("words", []):
                ctype = w.get("char_type_name")
                st.char_types[ctype] += 1

                # A verse that crosses a page boundary is returned with words
                # that belong to the other page. Trust the word's own page.
                dest = w.get("page_number") or requested
                if dest != requested:
                    st.moved[ctype] += 1
                if not 1 <= dest <= TOTAL_PAGES:
                    st.issues.append(f"{surah}:{ayah}: word on invalid page {dest}")
                    continue

                key = (surah, ayah, w.get("position"), ctype)
                if key in seen:
                    st.duplicates += 1
                    continue
                seen.add(key)

                line_no = w.get("line_number")
                if not line_no:
                    st.issues.append(
                        f"page {dest}: {surah}:{ayah} {ctype} has no line_number"
                    )
                    continue

                if ctype == "word":
                    st.unique_words += 1
                st.placed.append(
                    (
                        surah,
                        ayah,
                        1 if ctype == "end" else 0,
                        w.get("position") or 0,
                        dest,
                        line_no,
                    )
                )
                raw[dest][line_no].append(
                    (surah, ayah, w.get("position") or 0, ctype, w)
                )
    print()
    return raw


def repair_page_boundaries(raw, st):
    """Fix page tags that are off by one at page boundaries.

    Reading order is fixed, so (page, line) must never decrease. Each item may
    keep its page tag or shift by +/-1. A Viterbi pass finds the assignment with
    the fewest shifts that keeps (page, line) non-decreasing. This works whichever
    side of a broken pair is the stale one.
    """
    SHIFTS = (0, 1, -1)  # index 0 = keep (preferred on ties)

    items = [
        (page, ln, it)
        for page, lines in raw.items()
        for ln, group in lines.items()
        for it in group
    ]
    # it = (surah, ayah, position, ctype, word); ends sort after their ayah's words
    items.sort(
        key=lambda x: (x[2][0], x[2][1], 1 if x[2][3] == "end" else 0, x[2][2] or 0)
    )
    n = len(items)
    INF = float("inf")

    def pos(i, k):
        page = items[i][0] + SHIFTS[k]
        return (page, items[i][1]) if 1 <= page <= TOTAL_PAGES else None

    cost = [[INF] * 3 for _ in range(n)]
    back = [[-1] * 3 for _ in range(n)]

    for k in range(3):
        if pos(0, k):
            cost[0][k] = 0 if k == 0 else 1

    for i in range(1, n):
        for k in range(3):
            p = pos(i, k)
            if p is None:
                continue
            step = 0 if k == 0 else 1
            for j in range(3):
                q = pos(i - 1, j)
                if q is not None and cost[i - 1][j] < INF and q <= p:
                    c = cost[i - 1][j] + step
                    if c < cost[i][k]:
                        cost[i][k], back[i][k] = c, j

    k = min(range(3), key=lambda x: cost[n - 1][x])
    if cost[n - 1][k] == INF:
        st.issues.append("page repair: no consistent assignment within +/-1 page")
        return raw

    choice = [0] * n
    for i in range(n - 1, -1, -1):
        choice[i] = k
        k = back[i][k]

    fixed = defaultdict(lambda: defaultdict(list))
    st.placed = []
    repaired = defaultdict(int)  # (surah, ayah, old page, new page) -> items moved

    for (page, ln, it), k in zip(items, choice):
        new_page = page + SHIFTS[k]
        if k:
            repaired[(it[0], it[1], page, new_page)] += 1
        fixed[new_page][ln].append(it)
        st.placed.append(
            (
                it[0],
                it[1],
                1 if it[3] == "end" else 0,
                it[2] or 0,
                new_page,
                ln,
            )
        )

    print(f"Repaired {sum(repaired.values())} items across {len(repaired)} ayahs")
    for (s, a, old, new), c in sorted(repaired.items()):
        print(f"  {s}:{a}  page {old} -> {new}  ({c} items)")
    return fixed


def write_debug(raw):
    """Raw line contents for the pages under investigation."""
    with open(DEBUG, "w", encoding="utf-8") as f:
        for p in DEBUG_PAGES:
            f.write(f"== page {p}\n")
            for ln in sorted(raw.get(p, {})):
                items = sorted(
                    raw[p][ln],
                    key=lambda i: (i[0], i[1], 1 if i[3] == "end" else 0, i[2] or 0),
                )
                cells = [
                    f"{s}:{a}#{pos}{'E' if t == 'end' else ''}"
                    for s, a, pos, t, _ in items
                ]
                f.write(f"line {ln} ({len(cells)} items): {' '.join(cells)}\n")
            f.write("\n")


# ───────────── Page construction ─────────────


def end_element(surah, ayah, w):
    return {
        "type": "ayah_end",
        "surah": surah,
        "ayah": ayah,
        "symbol": "\u06dd",
        "number_ar": w.get("text_uthmani"),
    }


def build_page(page, page_raw, surahs, st):
    text_lines, banners, surah_order = [], [], []

    for line_no in sorted(page_raw):
        # End markers sort after the words of their own ayah.
        items = sorted(
            page_raw[line_no],
            key=lambda i: (i[0], i[1], 1 if i[3] == "end" else 0, i[2] or 0),
        )
        types = {i[3] for i in items}

        # The API currently returns no banner words (surah-name and basmala
        # slots are simply gaps), but handle them if it ever does.
        if "surah_name" in types or "bismillah" in types:
            if types - {"surah_name", "bismillah"}:
                st.issues.append(f"page {page} line {line_no}: banner mixed with text")
            kind = "surah_header" if "surah_name" in types else "basmalah"
            banners.append({"line_number": line_no, "type": kind, "surah": items[0][0]})
            continue

        elements = []
        for surah, ayah, pos, ctype, w in items:
            if surah not in surah_order:
                surah_order.append(surah)

            if ctype == "end":
                st.ayah_ends[(surah, ayah)] += 1
                elements.append(end_element(surah, ayah, w))
                continue

            # Stopping signs are not kept, whether they arrive as their own
            # item or inside a word's text.
            if ctype in ("pause", "sajdah", "rub-el-hizb"):
                if pos:
                    st.positions[(surah, ayah)].add(pos)  # keeps positions contiguous
                continue

            raw_text = w.get("text_uthmani") or ""
            text = strip_marks(raw_text)
            st.marks_removed += len(raw_text) - len(text)

            if ctype != "word":
                st.issues.append(
                    f"page {page} line {line_no}: unknown char type {ctype!r}"
                )
                continue

            st.positions[(surah, ayah)].add(pos)  # keeps positions contiguous
            if not text:
                st.empty_words += 1  # the item was only a mark
                continue
            st.words_kept += 1
            elements.append(
                {"type": "word", "surah": surah, "ayah": ayah, "text": text}
            )

        text_lines.append({"line_number": line_no, "elements": elements})

    return {
        "page_number": page,
        "surahs_on_page": [surahs[s]["name_simple"] for s in surah_order],
        "lines": text_lines,
        "banners": banners,
    }


def recover_missing_ends(pages, surahs, st):
    """Fallback: an ayah with no end marker gets one right after its last word."""
    missing = [
        (s, a)
        for s, meta in surahs.items()
        for a in range(1, meta["verses_count"] + 1)
        if st.ayah_ends.get((s, a), 0) == 0
    ]
    if not missing:
        return

    last_line = {}  # (surah, ayah) -> (page, line dict)
    for n in range(1, TOTAL_PAGES + 1):
        for line in pages[str(n)]["lines"]:
            for e in line["elements"]:
                last_line[(e["surah"], e["ayah"])] = (n, line)

    for s, a in missing:
        loc = last_line.get((s, a))
        if loc is None:
            st.issues.append(f"ayah {s}:{a}: no words found, cannot place end marker")
            continue
        page, line = loc
        idx = max(
            i
            for i, e in enumerate(line["elements"])
            if (e["surah"], e["ayah"]) == (s, a)
        )
        line["elements"].insert(
            idx + 1,
            {
                "type": "ayah_end",
                "surah": s,
                "ayah": a,
                "symbol": "\u06dd",
                "number_ar": None,
            },
        )
        st.ayah_ends[(s, a)] += 1
        st.recovered.append(f"{s}:{a} -> page {page} line {line['line_number']}")


# ───────────── Line balancing ─────────────


def text_width(s):
    """Rough width of Arabic text in letter units. Marks add no width."""
    w = 0.0
    for ch in s:
        if unicodedata.category(ch).startswith("M"):
            continue
        w += 1.4 if ch in WIDE_LETTERS else 0.6 if ch in NARROW_LETTERS else 1.0
    return w


def to_units(elements):
    """Group elements so an end marker always stays with the word before it."""
    units = []
    for e in elements:
        if e["type"] == "ayah_end" and units:
            units[-1].append(e)
        else:
            units.append([e])
    return units


def unit_width(u):
    return sum(
        (END_WIDTH if e["type"] == "ayah_end" else text_width(e.get("text") or ""))
        + SPACE_WIDTH
        for e in u
    )


def partition(units, k):
    """Split units into k consecutive groups with the most even widths.

    Returns None if no valid split is found (the caller then keeps the page).
    """
    n = len(units)
    P = [0.0]
    for u in units:
        P.append(P[-1] + unit_width(u))
    target = P[n] / k
    window = max(4, 3 * n // k + 2)  # a line never needs more than this
    INF = float("inf")

    dp = [[INF] * (n + 1) for _ in range(k + 1)]
    cut = [[0] * (n + 1) for _ in range(k + 1)]
    dp[0][0] = 0.0
    for m in range(1, k + 1):
        for j in range(m, n - (k - m) + 1):
            for i in range(max(m - 1, j - window), j):
                if dp[m - 1][i] == INF:
                    continue
                c = dp[m - 1][i] + (P[j] - P[i] - target) ** 2
                if c < dp[m][j]:
                    dp[m][j], cut[m][j] = c, i

    if dp[k][n] == INF:
        return None

    groups, j = [], n
    for m in range(k, 0, -1):
        i = cut[m][j]
        groups.append(units[i:j])
        j = i
    return groups[::-1]


def balance_pages(pages, surahs, st):
    """Redistribute words over each page's lines so line widths are even.

    Page and ayah order never change. Runs of consecutive lines (split at the
    surah-name/basmala gaps) are balanced separately over the same number of
    lines, so line numbers stay put.
    """
    changed = 0
    for n in range(1, TOTAL_PAGES + 1):
        if n in SKIP_BALANCE_PAGES:
            continue
        lines = sorted(pages[str(n)]["lines"], key=lambda l: l["line_number"])

        runs = []
        for l in lines:
            if runs and l["line_number"] == runs[-1][-1]["line_number"] + 1:
                runs[-1].append(l)
            else:
                runs.append([l])

        for run in runs:
            body = run
            last = run[-1]["elements"][-1] if run[-1]["elements"] else None
            if (
                KEEP_SURAH_LAST_LINE
                and last
                and last["type"] == "ayah_end"
                and last["ayah"] == surahs[last["surah"]]["verses_count"]
            ):
                body = run[:-1]
            if len(body) < 2:
                continue

            units = to_units([e for l in body for e in l["elements"]])
            if len(units) < len(body):
                continue

            groups = partition(units, len(body))
            if groups is None:
                continue

            for line, group in zip(body, groups):
                new = [e for u in group for e in u]
                if new != line["elements"]:
                    changed += 1
                line["elements"] = new
    st.balanced_lines = changed


# ───────────── Validation ─────────────


def check_reading_order(st, problems):
    """Words in reading order must never move backward in (page, line).

    Compares each item with the one before it, so a single misplaced word is
    reported next to its neighbours instead of flagging everything after it.
    """
    ordered = sorted(st.placed)
    found = 0
    for prev, cur in zip(ordered, ordered[1:]):
        if (cur[4], cur[5]) < (prev[4], prev[5]):
            found += 1
            if found <= MAX_ORDER_REPORTS:

                def name(i):
                    return f"{i[0]}:{i[1]} {'end' if i[2] else 'word'} #{i[3]}"

                problems.append(
                    f"order broken: {name(cur)} is at page {cur[4]} line {cur[5]}, "
                    f"but the word before it, {name(prev)}, is at "
                    f"page {prev[4]} line {prev[5]}"
                )
    if found > MAX_ORDER_REPORTS:
        problems.append(f"... {found - MAX_ORDER_REPORTS} more order violations")


def check_output_order(pages, problems):
    """Reads the FINAL output (after balancing) in order: ayahs must never go
    backward, and no word may follow its own ayah's end marker."""
    last, ended, found = None, set(), 0
    for n in range(1, TOTAL_PAGES + 1):
        pg = pages.get(str(n))
        if not pg:
            continue
        for line in sorted(pg["lines"], key=lambda l: l["line_number"]):
            for e in line["elements"]:
                key = (e["surah"], e["ayah"])
                bad = (last is not None and key < last) or (
                    e["type"] == "word" and key in ended
                )
                if bad:
                    found += 1
                    if found <= MAX_ORDER_REPORTS:
                        problems.append(
                            f"output order broken at page {n} line "
                            f"{line['line_number']}: {key[0]}:{key[1]} after {last}"
                        )
                if e["type"] == "ayah_end":
                    ended.add(key)
                last = key
    if found > MAX_ORDER_REPORTS:
        problems.append(f"... {found - MAX_ORDER_REPORTS} more output order violations")


def validate(pages, surahs, st):
    """Hard problems are real data loss. Everything else is INFO."""
    problems, info = [], []

    if len(pages) != TOTAL_PAGES:
        problems.append(f"expected {TOTAL_PAGES} pages, got {len(pages)}")

    words_per_line = []
    gap_pages, short_pages = [], []

    for n in range(1, TOTAL_PAGES + 1):
        pg = pages.get(str(n))
        if not pg:
            problems.append(f"page {n}: missing")
            continue

        text_nums = [l["line_number"] for l in pg["lines"]]
        banner_nums = [b["line_number"] for b in pg["banners"]]
        occupied = set(text_nums) | set(banner_nums)

        if len(text_nums) != len(set(text_nums)) or set(text_nums) & set(banner_nums):
            problems.append(f"page {n}: duplicate line numbers")
        bad = sorted(x for x in occupied if not 1 <= x <= LINES_PER_PAGE)
        if bad:
            problems.append(f"page {n}: line numbers out of range {bad}")

        # Gaps are normal: surah-name and basmala slots are not returned by
        # the API, and the app draws them from the gaps. Report only.
        missing = [x for x in range(1, LINES_PER_PAGE + 1) if x not in occupied]
        last = max(occupied) if occupied else 0
        if n > 2:
            gaps = [m for m in missing if m < last]
            if gaps:
                gap_pages.append(f"page {n}: gap/banner lines {gaps}")
            if last < LINES_PER_PAGE:
                short_pages.append(f"page {n}: short page, uses lines 1-{last}")

        for line in pg["lines"]:
            count = sum(1 for e in line["elements"] if e["type"] == "word")
            if count == 0:
                problems.append(
                    f"page {n} line {line['line_number']}: no words (end marker only?)"
                )
            else:
                words_per_line.append((count, n, line["line_number"]))

    # Every ayah must end exactly once.
    placed = 0
    for s, meta in surahs.items():
        for a in range(1, meta["verses_count"] + 1):
            c = st.ayah_ends.get((s, a), 0)
            placed += c > 0
            if c != 1:
                problems.append(f"ayah {s}:{a}: end marker found {c} times")
    if placed != TOTAL_AYAHS:
        problems.append(f"total ayahs {placed}, expected {TOTAL_AYAHS}")

    # Every ayah needs words, and positions must run 1..N without gaps.
    for s, meta in surahs.items():
        for a in range(1, meta["verses_count"] + 1):
            pos = st.positions.get((s, a))
            if not pos:
                problems.append(f"ayah {s}:{a}: no words stored")
            elif pos != set(range(1, max(pos) + 1)):
                gaps = sorted(set(range(1, max(pos) + 1)) - pos)
                problems.append(f"ayah {s}:{a}: missing word positions {gaps}")

    # Nothing collected may be lost while building (hard check). An item that
    # was only a mark is dropped but still counts as a word.
    if st.words_kept + st.empty_words != st.unique_words:
        problems.append(
            f"words stored {st.words_kept} + mark-only {st.empty_words} "
            f"!= {st.unique_words} word items collected"
        )
    # The published reference total can differ slightly between data versions,
    # so a mismatch is a warning, not a failure.
    if st.unique_words != TOTAL_WORDS:
        info.append(
            f"WARNING: {st.unique_words} words collected, reference total is "
            f"{TOTAL_WORDS}"
        )

    # Balancing moves words between lines; the total must be unchanged.
    stored = sum(
        1
        for pg in pages.values()
        for l in pg["lines"]
        for e in l["elements"]
        if e["type"] == "word"
    )
    if stored != st.words_kept:
        problems.append(f"words in output {stored}, expected {st.words_kept}")

    check_reading_order(st, problems)
    check_output_order(pages, problems)

    info.append(f"char types seen: {dict(st.char_types)}")
    info.append(f"items placed on a different page than requested: {dict(st.moved)}")
    info.append(f"duplicates skipped: {st.duplicates}")
    info.append(f"words stored: {st.words_kept}")
    info.append(f"marks removed from word text: {st.marks_removed}")
    info.append(f"items that were only a mark (dropped): {st.empty_words}")
    info.append(f"lines changed by balancing: {st.balanced_lines}")
    if st.recovered:
        info.append(f"end markers placed by fallback ({len(st.recovered)}):")
        info.extend("  " + r for r in st.recovered)
    if words_per_line:
        counts = [c for c, _, _ in words_per_line]
        info.append(
            f"words per line: min {min(counts)}, median {statistics.median(counts)}, "
            f"max {max(counts)}"
        )
        longest = sorted(words_per_line, reverse=True)[:10]
        info.append(
            "longest lines: " + ", ".join(f"p{p}:l{l}={c}" for c, p, l in longest)
        )
        tiny = [f"p{p}:l{l}={c}" for c, p, l in words_per_line if c <= 3]
        if tiny:
            info.append(
                f"lines with 3 or fewer words ({len(tiny)}): " + ", ".join(tiny)
            )
    info.extend(short_pages)
    info.extend(gap_pages)
    return problems, info


# ───────────── Main ─────────────


def main():
    print("Fetching surah metadata...")
    surahs = fetch_surahs()

    st = Stats()
    raw = collect_words(st)
    raw = repair_page_boundaries(raw, st)
    write_debug(raw)

    pages = {
        str(n): build_page(n, raw.get(n, {}), surahs, st)
        for n in range(1, TOTAL_PAGES + 1)
    }

    recover_missing_ends(pages, surahs, st)

    if BALANCE_LINES:
        balance_pages(pages, surahs, st)

    problems, info = validate(pages, surahs, st)
    problems = st.issues + problems

    Path(OUTPUT).write_text(
        json.dumps(pages, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )

    report = [f"PROBLEMS ({len(problems)})", *problems, "", "INFO", *info]
    Path(REPORT).write_text("\n".join(report), encoding="utf-8")

    print(f"Wrote {OUTPUT}, {REPORT} and {DEBUG}")
    print(f"{len(problems)} problem(s) found" if problems else "No problems found")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
