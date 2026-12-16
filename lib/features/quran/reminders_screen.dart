import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:saleti/utils/hold_to_delete_button.dart';
import 'package:saleti/utils/reminder_service.dart';
import 'package:saleti/widgets/icon_action.dart';

const Color _primaryGreen = Color(0xFF1FA45B);
const Color _secondaryGreen = Color(0xFF4FC3A1);

String _freqLabel(ReminderFrequency f) => switch (f) {
  ReminderFrequency.once => 'Once',
  ReminderFrequency.daily => 'Daily',
  ReminderFrequency.weekly => 'Weekly',
  ReminderFrequency.monthly => 'Monthly',
};

/// Shared hold-to-confirm dialog. Returns true if the user confirmed.
Future<bool> _confirmHold(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return AlertDialog(
        backgroundColor: theme.cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          title,
          style: TextStyle(color: theme.textTheme.bodyLarge?.color),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              style: TextStyle(
                color: theme.textTheme.bodyMedium?.color?.withValues(
                  alpha: 0.7,
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Hold to delete',
              style: TextStyle(fontSize: 12, color: Colors.redAccent),
            ),
          ],
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          const SizedBox(width: 8),
          HoldToDeleteButton(onConfirmed: () => Navigator.pop(context, true)),
        ],
      );
    },
  );
  return ok == true;
}

/// Asks for a category name; returns it, or null if cancelled.
Future<String?> _askCategoryName(BuildContext context, List<String> existing) {
  return showDialog<String>(
    context: context,
    builder: (_) => _CategoryNameDialog(existing: existing),
  );
}

// ───────────────────────── List screen ─────────────────────────

class RemindersScreen extends StatefulWidget {
  const RemindersScreen({super.key});

  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  List<Reminder> _reminders = [];
  List<String> _categories = [];
  bool _loaded = false;

  final Set<String> _categoryFilter = {};
  final Set<ReminderFrequency> _frequencyFilter = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await ReminderService.load();
    final cats = await ReminderService.loadCategories();
    if (!mounted) return;
    setState(() {
      _reminders = list;
      _categories = cats;
      _loaded = true;
    });
  }

  List<Reminder> get _visible {
    final list = _reminders.where((r) {
      final catOk =
          _categoryFilter.isEmpty || _categoryFilter.contains(r.category);
      final freqOk =
          _frequencyFilter.isEmpty || _frequencyFilter.contains(r.frequency);
      return catOk && freqOk;
    }).toList();

    list.sort((a, b) {
      final an = (a.enabled && !a.isPassed) ? a.nextOccurrence() : null;
      final bn = (b.enabled && !b.isPassed) ? b.nextOccurrence() : null;
      if (an != null && bn != null) return an.compareTo(bn);
      if (an != null) return -1;
      if (bn != null) return 1;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return list;
  }

  // ── Categories ──

  /// Creates a category; returns its name, or null if cancelled.
  Future<String?> _addCategory() async {
    final name = await _askCategoryName(context, _categories);
    if (name == null || !mounted) return null;
    setState(() => _categories.add(name));
    await ReminderService.saveCategories(_categories);
    return name;
  }

  Future<void> _deleteCategory(String name) async {
    final ok = await _confirmHold(
      context,
      title: 'Delete "$name"?',
      message:
          'Your reminders in this category are kept, '
          'but will have no category.',
    );
    if (!ok || !mounted) return;
    setState(() {
      _categories.remove(name);
      _categoryFilter.remove(name);
      for (final r in _reminders) {
        if (r.category == name) r.category = null;
      }
    });
    await ReminderService.saveCategories(_categories);
    await ReminderService.save(_reminders);
  }

  // ── Reminders ──

  Future<void> _openEditor([Reminder? existing]) async {
    final result = await showGeneralDialog<Object>(
      context: context,
      barrierDismissible: false, // avoids losing typed text on a stray tap
      barrierLabel: existing == null ? 'New reminder' : 'Edit reminder',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (_, _, _) => ReminderEditorDialog(
        existing: existing,
        categories: _categories,
        onCreateCategory: _addCategory,
      ),
      transitionBuilder: (_, anim, _, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.9, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
    if (!mounted) return;

    if (result == ReminderEditorDialog.deleted && existing != null) {
      await _removeReminder(existing);
      return;
    }
    if (result is! Reminder) return;

    final i = _reminders.indexWhere((r) => r.id == result.id);
    setState(() {
      if (i >= 0) {
        _reminders[i] = result;
      } else {
        _reminders.add(result);
      }
    });
    await ReminderService.save(_reminders);
    await ReminderService.schedule(result);
  }

  Future<void> _toggle(Reminder r, bool on) async {
    HapticFeedback.selectionClick();
    setState(() => r.enabled = on);
    await ReminderService.save(_reminders);
    await ReminderService.schedule(r);
  }

  Future<void> _removeReminder(Reminder r) async {
    // Remove and save first, so a failing alarm cancel can't block this.
    setState(() => _reminders.removeWhere((x) => x.id == r.id));
    await ReminderService.save(_reminders);
    await ReminderService.cancel(r);
  }

  /// Confirm, then delete. Returns true if deleted.
  Future<bool> _confirmAndDelete(Reminder r) async {
    final ok = await _confirmHold(
      context,
      title: 'Delete reminder?',
      message: '"${r.title}" will stop notifying you.',
    );
    if (!ok) return false;
    await _removeReminder(r);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visible = _visible;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Column(
          children: [
            _header(),
            if (_loaded) _filters(theme, isDark),
            Expanded(
              child: !_loaded
                  ? const Center(
                      child: CircularProgressIndicator(color: _primaryGreen),
                    )
                  : _reminders.isEmpty
                  ? _emptyState(theme)
                  : visible.isEmpty
                  ? Center(
                      child: Text(
                        'No reminders match these filters',
                        style: TextStyle(
                          color: theme.textTheme.bodyMedium?.color?.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                      itemCount: visible.length,
                      itemBuilder: (_, i) => _card(visible[i], theme, isDark),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final top = MediaQuery.of(context).padding.top;
    final theme = Theme.of(context);

    final active = _reminders.where((r) => r.enabled && !r.isPassed).length;
    final subtitle = _reminders.isEmpty
        ? 'Never miss an extra prayer or dhikr'
        : '$active active  ·  ${_reminders.length} total';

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
            color: _primaryGreen.withValues(alpha: 0.28),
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
                  // ── Title row (same as Khatm) ──
                  SizedBox(
                    height: kToolbarHeight,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Text(
                          'Reminders',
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
                                'Your Reminders',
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
                          label: 'Add a reminder',
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _openEditor();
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

  Widget _filters(ThemeData theme, bool isDark) {
    const gap = SizedBox(width: 8);
    int catCount(String c) => _reminders.where((r) => r.category == c).length;
    int freqCount(ReminderFrequency f) =>
        _reminders.where((r) => r.frequency == f).length;

    return Column(
      children: [
        const SizedBox(height: 8),
        // Categories: tap to filter, long-press a pill to delete it.
        SizedBox(
          height: 50,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
            children: [
              _PillChip(
                label: 'All',
                badge: _reminders.length,
                selected: _categoryFilter.isEmpty,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(_categoryFilter.clear);
                },
              ),
              for (final c in _categories) ...[
                gap,
                _PillChip(
                  label: c,
                  icon: reminderCategoryIcon(c),
                  badge: catCount(c),
                  selected: _categoryFilter.contains(c),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      if (!_categoryFilter.remove(c)) _categoryFilter.add(c);
                    });
                  },
                  onLongPress: () {
                    HapticFeedback.mediumImpact();
                    _deleteCategory(c);
                  },
                ),
              ],
              gap,
              _PillChip(
                label: 'New',
                icon: Icons.add_rounded,
                accent: true,
                selected: false,
                onTap: () async {
                  HapticFeedback.selectionClick();
                  final created = await _addCategory();
                  if (created != null && mounted) {
                    setState(() => _categoryFilter.add(created));
                  }
                },
              ),
            ],
          ),
        ),
        if (_reminders.isNotEmpty)
          SizedBox(
            height: 50,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
              children: [
                _PillChip(
                  label: 'Any repeat',
                  icon: Icons.repeat_rounded,
                  selected: _frequencyFilter.isEmpty,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(_frequencyFilter.clear);
                  },
                ),
                for (final f in ReminderFrequency.values) ...[
                  gap,
                  _PillChip(
                    label: _freqLabel(f),
                    badge: freqCount(f),
                    selected: _frequencyFilter.contains(f),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        if (!_frequencyFilter.remove(f)) {
                          _frequencyFilter.add(f);
                        }
                      });
                    },
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _card(Reminder r, ThemeData theme, bool isDark) {
    final active = r.enabled && !r.isPassed;
    final next = active ? r.nextOccurrence() : null;
    final muted = theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.6);

    IconData statusIcon = Icons.schedule_rounded;
    String statusText = '';
    Color? statusColor = muted;
    if (r.isPassed) {
      statusIcon = Icons.history_rounded;
      statusText = 'Already passed';
      statusColor = Colors.orange;
    } else if (!r.enabled) {
      statusIcon = Icons.notifications_off_outlined;
      statusText = 'Off';
    } else if (next != null) {
      statusText =
          'Next: ${Reminder.scheduleSummary(ReminderFrequency.once, next)}';
      statusColor = _primaryGreen;
    }

    return Dismissible(
      key: ValueKey(r.id),
      direction: DismissDirection.endToStart,
      // The dialog does the deletion itself, so the card must not also be
      // dismissed by the framework.
      confirmDismiss: (_) async {
        await _confirmAndDelete(r);
        return false;
      },
      background: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.only(right: 26),
        alignment: Alignment.centerRight,
        decoration: BoxDecoration(
          color: Colors.redAccent.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(22),
        ),
        child: const Icon(
          Icons.delete_outline_rounded,
          color: Colors.redAccent,
        ),
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: _primaryGreen.withValues(alpha: isDark ? 0.14 : 0.10),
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
        child: Material(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _openEditor(r),
            child: Stack(
              children: [
                // accent strip
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 5,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: active
                          ? const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [_primaryGreen, _secondaryGreen],
                            )
                          : null,
                      color: active ? null : muted?.withValues(alpha: 0.3),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 8, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Opacity(
                          opacity: active ? 1 : 0.6,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  gradient: active
                                      ? const LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: [
                                            _primaryGreen,
                                            _secondaryGreen,
                                          ],
                                        )
                                      : null,
                                  color: active
                                      ? null
                                      : _primaryGreen.withValues(
                                          alpha: isDark ? 0.18 : 0.12,
                                        ),
                                  borderRadius: BorderRadius.circular(15),
                                  boxShadow: active
                                      ? [
                                          BoxShadow(
                                            color: _primaryGreen.withValues(
                                              alpha: 0.3,
                                            ),
                                            blurRadius: 10,
                                            offset: const Offset(0, 4),
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Icon(
                                  reminderCategoryIcon(r.category),
                                  color: active ? Colors.white : _primaryGreen,
                                  size: 24,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      r.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: theme.textTheme.bodyLarge?.color,
                                      ),
                                    ),
                                    if (r.body.trim().isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        r.body,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          height: 1.35,
                                          color: muted,
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 10),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        if (r.category != null)
                                          _badge(r.category!, isDark),
                                        _badge(r.summary, isDark),
                                      ],
                                    ),
                                    if (statusText.isNotEmpty) ...[
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Icon(
                                            statusIcon,
                                            size: 14,
                                            color: statusColor,
                                          ),
                                          const SizedBox(width: 5),
                                          Flexible(
                                            child: Text(
                                              statusText,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: statusColor,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Column(
                        children: [
                          Switch(
                            value: active,
                            activeThumbColor: _primaryGreen,
                            onChanged: r.isPassed ? null : (v) => _toggle(r, v),
                          ),
                          IconButton(
                            tooltip: 'Delete reminder',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 22,
                              color: Colors.redAccent,
                            ),
                            onPressed: () => _confirmAndDelete(r),
                          ),
                        ],
                      ),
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

  Widget _badge(String text, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: _primaryGreen.withValues(alpha: isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: _primaryGreen,
        ),
      ),
    );
  }

  Widget _emptyState(ThemeData theme) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 170,
              height: 170,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 170,
                    height: 170,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _primaryGreen.withValues(alpha: 0.05),
                    ),
                  ),
                  Container(
                    width: 125,
                    height: 125,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _primaryGreen.withValues(alpha: 0.09),
                    ),
                  ),
                  Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [_primaryGreen, _secondaryGreen],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _primaryGreen.withValues(alpha: 0.35),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.notifications_active_rounded,
                      color: Colors.white,
                      size: 40,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'No reminders yet',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
                color: theme.textTheme.bodyLarge?.color,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Schedule a reminder for an extra prayer, a fast, or anything else.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: theme.textTheme.bodyMedium?.color?.withValues(
                  alpha: 0.55,
                ),
              ),
            ),
            const SizedBox(height: 28),
            ElevatedButton.icon(
              onPressed: () {
                HapticFeedback.selectionClick();
                _openEditor();
              },
              icon: const Icon(Icons.add_rounded),
              label: const Text(
                'Add your first reminder',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _primaryGreen,
                foregroundColor: Colors.white,
                elevation: 3,
                shadowColor: _primaryGreen.withValues(alpha: 0.4),
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 14,
                ),
                shape: const StadiumBorder(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── Category name dialog ─────────────────────────

class _CategoryNameDialog extends StatefulWidget {
  final List<String> existing;
  const _CategoryNameDialog({required this.existing});

  @override
  State<_CategoryNameDialog> createState() => _CategoryNameDialogState();
}

class _CategoryNameDialogState extends State<_CategoryNameDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a name');
      return;
    }
    if (widget.existing.any((c) => c.toLowerCase() == name.toLowerCase())) {
      setState(() => _error = 'That category already exists');
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      backgroundColor: theme.cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        'New category',
        style: TextStyle(color: theme.textTheme.bodyLarge?.color),
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 24,
        textCapitalization: TextCapitalization.sentences,
        cursorColor: _primaryGreen,
        decoration: InputDecoration(
          hintText: 'e.g. Tahajjud',
          errorText: _error,
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _submit,
          child: const Text(
            'Add',
            style: TextStyle(color: _primaryGreen, fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── Editor screen ─────────────────────────

class ReminderEditorDialog extends StatefulWidget {
  /// Popped by the editor when the user deletes the reminder.
  static const Object deleted = 'deleted';

  final Reminder? existing;
  final List<String> categories;
  final Future<String?> Function() onCreateCategory;

  const ReminderEditorDialog({
    super.key,
    this.existing,
    required this.categories,
    required this.onCreateCategory,
  });

  @override
  State<ReminderEditorDialog> createState() => _ReminderEditorDialogState();
}

class _ReminderEditorDialogState extends State<ReminderEditorDialog> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  late List<String> _cats;
  String? _category;
  late ReminderFrequency _frequency;
  late DateTime _when;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _title = TextEditingController(text: e?.title ?? '');
    _body = TextEditingController(text: e?.body ?? '');
    _cats = List<String>.of(widget.categories);
    _category = e?.category;
    _frequency = e?.frequency ?? ReminderFrequency.once;
    if (e != null) {
      _when = e.start;
    } else {
      final n = DateTime.now().add(const Duration(hours: 1));
      _when = DateTime(n.year, n.month, n.day, n.hour, 0);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final first = _when.isBefore(today) ? DateUtils.dateOnly(_when) : today;
    final picked = await showDatePicker(
      context: context,
      initialDate: _when,
      firstDate: first,
      lastDate: today.add(const Duration(days: 365 * 5)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _error = null;
      _when = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _when.hour,
        _when.minute,
      );
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_when),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _error = null;
      _when = DateTime(
        _when.year,
        _when.month,
        _when.day,
        picked.hour,
        picked.minute,
      );
    });
  }

  Future<void> _newCategory() async {
    final created = await widget.onCreateCategory();
    if (created == null || !mounted) return;
    setState(() {
      _cats.add(created);
      _category = created;
    });
  }

  Future<void> _delete() async {
    final e = widget.existing;
    if (e == null) return;
    final ok = await _confirmHold(
      context,
      title: 'Delete reminder?',
      message: '"${e.title}" will stop notifying you.',
    );
    if (ok && mounted) Navigator.pop(context, ReminderEditorDialog.deleted);
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Enter a title');
      return;
    }
    if (!_when.isAfter(DateTime.now())) {
      setState(() => _error = 'Pick a date and time in the future');
      return;
    }

    setState(() {
      _error = null;
      _saving = true;
    });
    await ReminderService.requestPermission();
    final e = widget.existing;
    final reminder = Reminder(
      id: e?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      notifId: e?.notifId ?? await ReminderService.newNotifId(),
      title: title,
      body: _body.text.trim(),
      category: _category,
      frequency: _frequency,
      start: _when,
      enabled: true,
    );
    if (!mounted) return;
    Navigator.pop(context, reminder);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final fieldFill = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFFF4F7F5);
    final textColor = theme.textTheme.bodyLarge?.color;

    OutlineInputBorder outline(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: c, width: w),
    );

    InputDecoration deco(String hint) => InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(
        color: theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.4),
      ),
      filled: true,
      fillColor: fieldFill,
      contentPadding: const EdgeInsets.all(16),
      border: outline(Colors.transparent),
      enabledBorder: outline(Colors.transparent),
      focusedBorder: outline(_primaryGreen.withValues(alpha: 0.5), 1.5),
    );

    Widget label(String t, {double top = 18}) => Padding(
      padding: EdgeInsets.only(top: top, bottom: 10),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 14,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [_primaryGreen, _secondaryGreen],
              ),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            t,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
              color: textColor,
            ),
          ),
        ],
      ),
    );

    Widget headerButton(IconData icon, String tip, VoidCallback onTap) =>
        IconAction(
          label: tip,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
        );

    Widget tile(
      IconData icon,
      String caption,
      String text,
      VoidCallback onTap,
    ) {
      return Expanded(
        child: Material(
          color: fieldFill,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _primaryGreen.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 18, color: _primaryGreen),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          caption,
                          style: TextStyle(
                            fontSize: 11,
                            color: theme.textTheme.bodyMedium?.color
                                ?.withValues(alpha: 0.55),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: textColor,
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
      );
    }

    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final dateText = '${_when.day} ${months[_when.month - 1]} ${_when.year}';

    final summary =
        Reminder.scheduleSummary(_frequency, _when) +
        (_frequency == ReminderFrequency.monthly && _when.day > 28
            ? '\nMonths without a ${_when.day}th are skipped.'
            : '');

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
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
                      Icons.notifications_active_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      widget.existing == null
                          ? 'New reminder'
                          : 'Edit reminder',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (widget.existing != null) ...[
                    headerButton(
                      Icons.delete_outline_rounded,
                      'Delete reminder',
                      _delete,
                    ),
                    const SizedBox(width: 8),
                  ],
                  headerButton(
                    Icons.close,
                    'Close',
                    () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // ── Scrollable form ──
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label('Title', top: 20),
                    TextField(
                      controller: _title,
                      maxLength: 60,
                      textCapitalization: TextCapitalization.sentences,
                      cursorColor: _primaryGreen,
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: textColor,
                      ),
                      decoration: deco(
                        'e.g. Duha prayer',
                      ).copyWith(counterText: ''),
                    ),
                    label('Description (optional)'),
                    TextField(
                      controller: _body,
                      minLines: 3,
                      maxLines: 6,
                      textCapitalization: TextCapitalization.sentences,
                      cursorColor: _primaryGreen,
                      style: TextStyle(color: textColor, height: 1.4),
                      decoration: deco('What should the notification say?'),
                    ),
                    label('Category (optional)'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final c in _cats)
                          _PillChip(
                            label: c,
                            icon: reminderCategoryIcon(c),
                            selected: _category == c,
                            // Tap the selected pill again to clear it.
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(
                                () => _category = _category == c ? null : c,
                              );
                            },
                          ),
                        _PillChip(
                          label: 'New',
                          icon: Icons.add_rounded,
                          accent: true,
                          selected: false,
                          onTap: _newCategory,
                        ),
                      ],
                    ),
                    label('Repeat'),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: fieldFill,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          for (final f in ReminderFrequency.values)
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _frequency = f);
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOutCubic,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 11,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    gradient: _frequency == f
                                        ? _brandGradient
                                        : null,
                                    borderRadius: BorderRadius.circular(12),
                                    boxShadow: _frequency == f
                                        ? [
                                            BoxShadow(
                                              color: _primaryGreen.withValues(
                                                alpha: 0.3,
                                              ),
                                              blurRadius: 8,
                                              offset: const Offset(0, 3),
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: Text(
                                    _freqLabel(f),
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: _frequency == f
                                          ? Colors.white
                                          : theme.textTheme.bodyMedium?.color,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    label(
                      _frequency == ReminderFrequency.once
                          ? 'Date and time'
                          : 'Starts on',
                    ),
                    Row(
                      children: [
                        tile(
                          Icons.calendar_today_rounded,
                          'Date',
                          dateText,
                          _pickDate,
                        ),
                        const SizedBox(width: 10),
                        tile(
                          Icons.access_time_rounded,
                          'Time',
                          TimeOfDay.fromDateTime(_when).format(context),
                          _pickTime,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            _primaryGreen.withValues(
                              alpha: isDark ? 0.22 : 0.12,
                            ),
                            _secondaryGreen.withValues(
                              alpha: isDark ? 0.10 : 0.05,
                            ),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _primaryGreen.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: _brandGradient,
                            ),
                            child: const Icon(
                              Icons.notifications_active_rounded,
                              size: 18,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              summary,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.4,
                                fontWeight: FontWeight.w600,
                                color: textColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            size: 16,
                            color: Colors.redAccent,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.redAccent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),

            // ── Buttons (pinned) ──
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => Navigator.pop(context),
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
                          color: theme.textTheme.bodyMedium?.color?.withValues(
                            alpha: 0.7,
                          ),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: Opacity(
                      opacity: _saving ? 0.6 : 1,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: _brandGradient,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: _primaryGreen.withValues(alpha: 0.3),
                              blurRadius: 12,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: _saving ? null : _save,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (_saving)
                                    const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: Colors.white,
                                      ),
                                    )
                                  else
                                    const Icon(
                                      Icons.check_rounded,
                                      color: Colors.white,
                                      size: 19,
                                    ),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'Save',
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
    );
  }
}

const LinearGradient _brandGradient = LinearGradient(
  colors: [_primaryGreen, _secondaryGreen],
);

class _PillChip extends StatelessWidget {
  final String label;
  final bool selected;
  final IconData? icon;
  final int? badge;
  final bool accent; // outlined "New" style
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const _PillChip({
    required this.label,
    required this.selected,
    this.icon,
    this.badge,
    this.accent = false,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final textColor = selected
        ? Colors.white
        : accent
        ? _primaryGreen
        : theme.textTheme.bodyMedium?.color;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: selected ? _brandGradient : null,
        color: selected ? null : theme.cardColor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: selected ? Colors.transparent : primaryBorder(isDark, accent),
        ),
        boxShadow: selected
            ? [
                BoxShadow(
                  color: _primaryGreen.withValues(alpha: 0.3),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 17,
                    color: selected ? Colors.white : _primaryGreen,
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? Colors.white.withValues(alpha: 0.25)
                          : _primaryGreen.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$badge',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: selected ? Colors.white : _primaryGreen,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Color primaryBorder(bool isDark, bool accent) => accent
      ? _primaryGreen.withValues(alpha: 0.4)
      : _primaryGreen.withValues(alpha: isDark ? 0.25 : 0.18);
}
