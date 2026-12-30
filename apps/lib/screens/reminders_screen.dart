// Wiedervorlage: was fällig ist, was bald kommt, und Termine, die die KI in den Dokumenten gefunden hat.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../widgets/reminders.dart';
import 'calendar_screen.dart';

class RemindersScreen extends StatefulWidget {
  const RemindersScreen({super.key});
  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  bool _mine = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted && prefs.getString('reminders.scope') == 'all') setState(() => _mine = false);
    });
  }

  Future<void> _changeScope(bool mine) async {
    setState(() => _mine = mine);
    (await SharedPreferences.getInstance()).setString('reminders.scope', mine ? 'mine' : 'all');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(t('reminders.title')),
      actions: [
        IconButton(
          tooltip: t('calendar.title'),
          icon: const Icon(Icons.calendar_month_outlined),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CalendarScreen())),
        ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: true, label: Text(t('reminders.scope.mine'))),
                ButtonSegment(value: false, label: Text(t('reminders.scope.all'))),
              ],
              selected: {_mine},
              onSelectionChanged: (v) => _changeScope(v.first),
            ),
          ),
        ),
        Expanded(
          child: Loaded<RemindersOverview>(
            key: ValueKey(_mine),
            load: () async {
              final data = await api.reminders(mine: _mine);
              session.refreshReminderCount();
              return data;
            },
            topics: const {Topic.reminders},
            builder: (context, data, reload) {
              if (data.due.length + data.upcoming.length + data.suggestions.length == 0) {
                return RefreshIndicator(
                  onRefresh: reload,
                  child: ListView(
                    children: [
                      const SizedBox(height: 60),
                      EmptyState(
                        icon: Icons.event_available_outlined,
                        title: t('reminders.emptyTitle'),
                        text: t('reminders.emptyText'),
                      ),
                    ],
                  ),
                );
              }
              return RefreshIndicator(
                onRefresh: reload,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  children: [
                    _Section(
                      title: t('reminders.dueTitle'),
                      count: data.due.length,
                      empty: t('reminders.nothingDue'),
                      children: [for (final r in data.due) ReminderTile(reminder: r, showDocument: true)],
                    ),
                    if (data.upcoming.isNotEmpty)
                      _Section(
                        title: t('reminders.upcomingTitle'),
                        count: data.upcoming.length,
                        children: [for (final r in data.upcoming) ReminderTile(reminder: r, showDocument: true)],
                      ),
                    if (data.suggestions.isNotEmpty)
                      _Section(
                        title: t('reminders.suggestionsTitle'),
                        hint: t('reminders.suggestionsPageHint'),
                        count: data.suggestions.length,
                        children: [for (final s in data.suggestions) SuggestionTile(suggestion: s, showDocument: true)],
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.count, required this.children, this.hint, this.empty});
  final String title;
  final int count;
  final String? hint, empty;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Icon(Icons.notifications_active_outlined, size: 18, color: context.colors.primary),
              const SizedBox(width: 6),
              Text(title, style: context.text.titleSmall),
              const SizedBox(width: 6),
              Text('$count', style: TextStyle(color: context.colors.onSurfaceVariant)),
            ],
          ),
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
            child: Text(hint!, style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant)),
          ),
        const SizedBox(height: 6),
        Card(
          margin: EdgeInsets.zero,
          child: count == 0 && empty != null
              ? Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  child: Text(empty!, style: TextStyle(color: context.colors.onSurfaceVariant)),
                )
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    children: [
                      for (var i = 0; i < children.length; i++) ...[if (i > 0) const Divider(height: 1), children[i]],
                    ],
                  ),
                ),
        ),
      ],
    ),
  );
}
