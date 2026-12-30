import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'document_screen.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key, this.load});

  final Future<List<CalendarEntry>> Function(String month)? load;

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _month;
  DateTime? _selectedDay;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month, 1);
  }

  String get _monthKey => isoDate(_month).substring(0, 7);

  void _showMonth(DateTime date) {
    setState(() {
      _month = DateTime(date.year, date.month);
      _selectedDay = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(t('calendar.title')),
        actions: [
          if (session.isAdmin)
            IconButton(
              tooltip: t('calendar.scan'),
              icon: const Icon(Icons.event_repeat_outlined),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AppointmentScanDialog(
                  request: api.appointmentScan,
                  onAdded: () => session.changed({Topic.document}),
                ),
              ),
            ),
          TextButton(onPressed: () => _showMonth(DateTime.now()), child: Text(t('calendar.today'))),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Loaded<List<CalendarEntry>>(
            key: ValueKey(_monthKey),
            load: () => widget.load?.call(_monthKey) ?? api.calendar(_monthKey),
            topics: const {Topic.documents, Topic.document, Topic.areas},
            builder: (context, entries, reload) {
              final eventDays = {for (final e in entries) e.date};
              final filter = _selectedDay == null ? null : isoDate(_selectedDay!);
              final visible = filter == null ? entries : entries.where((e) => e.date == filter).toList();
              return RefreshIndicator(
                onRefresh: reload,
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: visible.isEmpty ? 2 : 1 + visible.length,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return _MonthGrid(
                        month: _month,
                        selectedDay: _selectedDay,
                        eventDays: eventDays,
                        onPrevious: () => _showMonth(DateTime(_month.year, _month.month - 1)),
                        onNext: () => _showMonth(DateTime(_month.year, _month.month + 1)),
                        onDayTap: (day) =>
                            setState(() => _selectedDay = DateUtils.isSameDay(_selectedDay, day) ? null : day),
                        onClearDay: () => setState(() => _selectedDay = null),
                      );
                    }
                    if (visible.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.only(top: 24),
                        child: EmptyState(icon: Icons.event_busy_outlined, title: t('calendar.empty')),
                      );
                    }
                    return _EntryTile(entry: visible[index - 1]);
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class AppointmentScanDialog extends StatefulWidget {
  const AppointmentScanDialog({super.key, required this.request, required this.onAdded});

  final Future<Json> Function(String method) request;
  final VoidCallback onAdded;

  @override
  State<AppointmentScanDialog> createState() => _AppointmentScanDialogState();
}

class _AppointmentScanDialogState extends State<AppointmentScanDialog> {
  Timer? _timer;
  int _sequence = 0;
  Json? _status;
  Object? _error;
  bool _busy = false;

  bool get _active => _status?['state'] == 'RUNNING' || _status?['state'] == 'STOPPING';

  @override
  void initState() {
    super.initState();
    _request('GET');
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _request(String method) async {
    _timer?.cancel();
    final sequence = ++_sequence;
    if (method != 'GET') setState(() => _busy = true);
    try {
      final data = await widget.request(method);
      if (!mounted || sequence != _sequence) return;
      final previous = _status?['added'] as int? ?? 0;
      setState(() {
        _status = data;
        _error = null;
        _busy = false;
      });
      if ((data['added'] as int) > previous) widget.onAdded();
      if (_active) {
        _timer = Timer(const Duration(seconds: 2), () => _request('GET'));
      }
    } catch (e) {
      if (!mounted || sequence != _sequence) return;
      setState(() {
        _busy = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _status;
    final state = data?['state'];
    final enabled = data?['enabled'] == true;
    return AlertDialog(
      scrollable: true,
      title: Text(t('calendar.scan')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (data == null && _error == null) const Center(child: CircularProgressIndicator()),
          if (data != null && !_active) Text(t(enabled ? 'calendar.scanHint' : 'shell.userMenu.aiNotConfigured')),
          if (data != null && state != 'IDLE') ...[
            if (_active) LinearProgressIndicator(value: data['total'] > 0 ? data['processed'] / data['total'] : null),
            const SizedBox(height: 12),
            if (state == 'STOPPING') Text(t('calendar.scanStopping')),
            if (state == 'CANCELLED') Text(t('calendar.scanStopped')),
            if (state == 'COMPLETED') Text(t('calendar.scanDone')),
            Text(t('calendar.scanProgress', data)),
          ],
          if (_error != null) Text(errorMessage(_error!), style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('common.close'))),
        if (_error != null)
          TextButton(onPressed: () => _request('GET'), child: Text(t('common.retry')))
        else if (state == 'RUNNING')
          TextButton(onPressed: _busy ? null : () => _request('DELETE'), child: Text(t('common.cancel')))
        else if (enabled && !_active)
          FilledButton(onPressed: _busy ? null : () => _request('POST'), child: Text(t('calendar.scan'))),
      ],
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.selectedDay,
    required this.eventDays,
    required this.onPrevious,
    required this.onNext,
    required this.onDayTap,
    required this.onClearDay,
  });

  final DateTime month;
  final DateTime? selectedDay;
  final Set<String> eventDays;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final ValueChanged<DateTime> onDayTap;
  final VoidCallback onClearDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final locale = I18n.instance.formatLocale;
    final daysInMonth = DateUtils.getDaysInMonth(month.year, month.month);
    final leadingBlanks = month.weekday - 1;
    final weekday = DateFormat.E(locale);
    final canPrevious = !(month.year == 1000 && month.month == 1);
    final canNext = !(month.year == 9999 && month.month == 12);

    return Column(
      children: [
        Row(
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left),
              tooltip: t('calendar.previous'),
              onPressed: canPrevious ? onPrevious : null,
            ),
            Expanded(
              child: Text(
                DateFormat.yMMMM(locale).format(month),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              tooltip: t('calendar.next'),
              onPressed: canNext ? onNext : null,
            ),
          ],
        ),
        Text(t('calendar.hint'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            mainAxisExtent: 24 + MediaQuery.textScalerOf(context).scale(20),
          ),
          itemCount: 7 + leadingBlanks + daysInMonth,
          itemBuilder: (context, index) {
            if (index < 7) {
              return Center(
                child: Text(
                  weekday.format(DateTime(month.year, month.month, 1 - leadingBlanks + index)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.bold),
                ),
              );
            }
            final day = index - 7 - leadingBlanks + 1;
            if (day < 1 || day > daysInMonth) return const SizedBox.shrink();
            final date = DateTime(month.year, month.month, day);
            final isToday = DateUtils.isSameDay(date, now);
            final isSelected = DateUtils.isSameDay(date, selectedDay);
            final hasEvent = eventDays.contains(isoDate(date));
            return Semantics(
              label: formatLongDate(isoDate(date)),
              button: true,
              selected: isSelected,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => onDayTap(date),
                child: Container(
                  decoration: BoxDecoration(
                    color: isSelected
                        ? theme.colorScheme.primary
                        : isToday
                        ? theme.colorScheme.primaryContainer
                        : null,
                    borderRadius: BorderRadius.circular(8),
                    border: isToday && !isSelected ? Border.all(color: theme.colorScheme.primary) : null,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '$day',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: isToday || isSelected ? FontWeight.bold : FontWeight.normal,
                          color: isSelected ? theme.colorScheme.onPrimary : null,
                        ),
                      ),
                      const SizedBox(height: 3),
                      if (hasEvent)
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: isSelected ? theme.colorScheme.onPrimary : theme.colorScheme.primary,
                            shape: BoxShape.circle,
                          ),
                        )
                      else
                        const SizedBox(height: 6),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        if (selectedDay != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: onClearDay, child: Text(t('calendar.month'))),
          ),
      ],
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry});

  final CalendarEntry entry;

  @override
  Widget build(BuildContext context) {
    final details = [
      if (entry.date.isNotEmpty) formatLongDate(entry.date),
      if (entry.time.isNotEmpty) entry.time,
      if (entry.location.isNotEmpty) entry.location,
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: ListTile(
        title: Text(entry.title),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (details.isNotEmpty) Text(details),
            if (entry.documentTitle.isNotEmpty) Text(entry.documentTitle),
          ],
        ),
        onTap: () =>
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => DocumentScreen(id: entry.documentId))),
      ),
    );
  }
}
