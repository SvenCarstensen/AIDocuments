// Wiedervorlage: Termine an einem Dokument anlegen, bearbeiten, erledigen – und Vorschläge der KI übernehmen.

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../screens/document_screen.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

void _refresh() => session.changed({Topic.reminders});

class DueDate extends StatelessWidget {
  const DueDate(this.date, {super.key, this.done = false});
  final String date;
  final bool done;
  @override
  Widget build(BuildContext context) {
    final days = daysFromToday(date);
    final color = done
        ? context.colors.onSurfaceVariant
        : days < 0
        ? context.tones.danger
        : days == 0
        ? context.tones.warn
        : context.colors.onSurfaceVariant;
    return Text(
      formatDue(date),
      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color),
    );
  }
}

const _repeatOptions = [1, 3, 6, 12, 24];

String repeatLabel(int months) {
  if (months == 0) return t('reminders.repeat.none');
  return _repeatOptions.contains(months)
      ? t('reminders.repeat.m$months')
      : t('reminders.repeat.months', {'count': months});
}

/// Termin anlegen oder bearbeiten – Datum, Notiz, Wiederholung und wer sich kümmert.
Future<void> showReminderDialog(
  BuildContext context, {
  required String documentId,
  Reminder? reminder,
  ReminderSuggestion? preset,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ReminderSheet(documentId: documentId, reminder: reminder, preset: preset),
  );
}

class _ReminderSheet extends StatefulWidget {
  const _ReminderSheet({required this.documentId, this.reminder, this.preset});
  final String documentId;
  final Reminder? reminder;
  final ReminderSuggestion? preset;
  @override
  State<_ReminderSheet> createState() => _ReminderSheetState();
}

class _ReminderSheetState extends State<_ReminderSheet> {
  late String _due = widget.reminder?.dueDate ?? widget.preset?.date ?? todayIso();
  late final _note = TextEditingController(text: widget.reminder?.note ?? widget.preset?.label ?? '');
  late String _assignee = widget.reminder?.assigneeId ?? session.user!.id;
  late int _repeat = widget.reminder?.repeatMonths ?? 0;
  List<Person>? _people;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    api
        .reminderAssignees(widget.documentId)
        .then((p) {
          if (mounted) setState(() => _people = p);
        })
        .catchError((_) {});
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final body = {
        'dueDate': _due,
        'note': _note.text.trim().isEmpty ? null : _note.text.trim(),
        'assigneeId': _assignee,
        'fromSuggestion': widget.preset != null,
        'repeatMonths': _repeat == 0 ? null : _repeat,
      };
      widget.reminder != null
          ? await api.updateReminder(widget.reminder!.id, body)
          : await api.createReminder(widget.documentId, body);
      _refresh();
      if (!mounted) return;
      showMessage(context, widget.reminder != null ? t('reminders.saved') : t('reminders.created'));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = session.user!;
    final people = _people ?? [Person(me.id, me.username)];
    final options = {0, ..._repeatOptions, if (widget.reminder?.repeatMonths != null) widget.reminder!.repeatMonths!};
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.reminder != null ? t('reminders.edit') : t('reminders.add'), style: context.text.titleLarge),
            const SizedBox(height: 14),
            if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 12)],
            DateField(
              label: t('reminders.dueDate'),
              value: _due,
              onChanged: (v) => setState(() => _due = v ?? todayIso()),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              minLines: 1,
              maxLines: 3,
              maxLength: 500,
              decoration: InputDecoration(labelText: t('reminders.note'), hintText: t('reminders.notePlaceholder')),
            ),
            const SizedBox(height: 6),
            DropdownButtonFormField<int>(
              initialValue: _repeat,
              decoration: InputDecoration(
                labelText: t('reminders.repeat.label'),
                helperText: _repeat != 0 ? t('reminders.repeat.hint') : null,
                helperMaxLines: 3,
              ),
              items: [for (final m in options) DropdownMenuItem(value: m, child: Text(repeatLabel(m)))],
              onChanged: (v) => setState(() => _repeat = v ?? 0),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: people.any((p) => p.id == _assignee) ? _assignee : people.first.id,
              decoration: InputDecoration(
                labelText: t('reminders.assignee'),
                helperText: t('reminders.assigneeHint'),
                helperMaxLines: 3,
              ),
              items: [
                for (final p in people)
                  DropdownMenuItem(
                    value: p.id,
                    child: Text(p.id == me.id ? t('reminders.me', {'name': p.username}) : p.username),
                  ),
              ],
              onChanged: (v) => setState(() => _assignee = v ?? _assignee),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(widget.reminder != null ? t('common.save') : t('reminders.create')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Eine Zeile: Termin mit Erledigt-Haken, Notiz, zuständige Person; optional mit Dokumenttitel.
class ReminderTile extends StatelessWidget {
  const ReminderTile({super.key, required this.reminder, this.showDocument = false});
  final Reminder reminder;
  final bool showDocument;

  @override
  Widget build(BuildContext context) {
    final r = reminder;
    final meta = [
      formatLongDate(r.dueDate),
      if (r.assigneeName != null) t('reminders.assignedTo', {'name': r.assigneeName}),
      if (r.repeatMonths != null) repeatLabel(r.repeatMonths!),
      if (r.source == 'CONTRACT') t('reminders.fromContract'),
      if (r.done && r.doneBy != null) t('reminders.doneBy', {'name': r.doneBy}),
    ].join(' · ');
    return Opacity(
      opacity: r.done ? 0.6 : 1,
      child: ListTile(
        contentPadding: const EdgeInsets.only(left: 4, right: 0),
        leading: Checkbox(
          value: r.done,
          onChanged: (_) async {
            try {
              await api.setReminderDone(r.id, !r.done);
              _refresh();
              if (!r.done && context.mounted) showMessage(context, t('reminders.markedDone'));
            } catch (e) {
              if (context.mounted) showError(context, e);
            }
          },
        ),
        title: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DueDate(r.dueDate, done: r.done),
            if (showDocument)
              Text(r.documentTitle, style: const TextStyle(fontWeight: FontWeight.w600))
            else if (r.note != null)
              Text(r.note!, style: TextStyle(decoration: r.done ? TextDecoration.lineThrough : null)),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showDocument && r.note != null) Text(r.note!),
            Text(meta, style: const TextStyle(fontSize: 12)),
          ],
        ),
        onTap: showDocument
            ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => DocumentScreen(id: r.documentId)))
            : null,
        trailing: PopupMenuButton<String>(
          onSelected: (action) async {
            if (action == 'edit') {
              await showReminderDialog(context, documentId: r.documentId, reminder: r);
            } else if (action == 'delete') {
              final ok = await confirm(
                context,
                title: t('reminders.delete.title'),
                text: t('reminders.delete.text'),
                confirmLabel: t('common.delete'),
                danger: true,
              );
              if (!ok) return;
              try {
                await api.deleteReminder(r.id);
                _refresh();
                if (context.mounted) showMessage(context, t('reminders.deleted'));
              } catch (e) {
                if (context.mounted) showError(context, e);
              }
            }
          },
          itemBuilder: (_) => [
            if (!r.done) PopupMenuItem(value: 'edit', child: Text(t('reminders.edit'))),
            PopupMenuItem(value: 'delete', child: Text(t('reminders.delete.label'))),
          ],
        ),
      ),
    );
  }
}

/// Ein Vorschlag der KI: übernehmen (öffnet den Dialog vorbelegt) oder verwerfen.
class SuggestionTile extends StatelessWidget {
  const SuggestionTile({super.key, required this.suggestion, this.showDocument = false});
  final ReminderSuggestion suggestion;
  final bool showDocument;

  @override
  Widget build(BuildContext context) {
    final s = suggestion;
    // Knöpfe unter dem Text – neben dem Titel bliebe auf dem Telefon kaum Platz für ihn
    return InkWell(
      onTap: showDocument
          ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => DocumentScreen(id: s.documentId)))
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 0, 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 12),
              child: Icon(Icons.auto_awesome, color: context.colors.primary, size: 20),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      DueDate(s.date),
                      Text(
                        showDocument ? s.documentTitle : s.label,
                        style: TextStyle(fontWeight: showDocument ? FontWeight.w600 : FontWeight.normal),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [formatLongDate(s.date), if (showDocument) s.label].join(' · '),
                    style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant),
                  ),
                  Row(
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => showReminderDialog(context, documentId: s.documentId, preset: s),
                        icon: const Icon(Icons.add_alarm, size: 18),
                        label: Text(t('reminders.accept')),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: context.colors.onSurfaceVariant,
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () async {
                          try {
                            await api.dismissSuggestion(s.documentId, s.date, s.label);
                            _refresh();
                          } catch (e) {
                            if (context.mounted) showError(context, e);
                          }
                        },
                        child: Text(t('reminders.dismiss')),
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
}

/// Wiedervorlage in der Dokumentansicht: Vorschläge, offene und erledigte Termine, „Termin anlegen“.
class RemindersCard extends StatefulWidget {
  const RemindersCard({super.key, required this.doc});
  final Doc doc;
  @override
  State<RemindersCard> createState() => _RemindersCardState();
}

class _RemindersCardState extends State<RemindersCard> {
  bool _showDone = false;

  @override
  Widget build(BuildContext context) => Loaded<DocumentReminders>(
    load: () => api.documentReminders(widget.doc.id),
    topics: const {Topic.reminders, Topic.contracts},
    loading: const SizedBox.shrink(),
    error: (_, _) => const SizedBox.shrink(),
    builder: (context, data, _) {
      final open = data.reminders.where((r) => !r.done).toList();
      final done = data.reminders.where((r) => r.done).toList();
      return SectionCard(
        title: t('reminders.cardTitle'),
        icon: Icons.notifications_active_outlined,
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        trailing: TextButton.icon(
          icon: const Icon(Icons.edit_calendar_outlined, size: 18),
          label: Text(t('reminders.add')),
          onPressed: () => showReminderDialog(context, documentId: widget.doc.id),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (data.suggestions.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 6, right: 8),
                decoration: BoxDecoration(color: context.tones.brandSoft, borderRadius: BorderRadius.circular(10)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: Text(
                        t('reminders.suggestionsHint'),
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.tones.brandInk),
                      ),
                    ),
                    for (final s in data.suggestions) SuggestionTile(suggestion: s),
                  ],
                ),
              ),
            for (final r in open) ReminderTile(reminder: r),
            if (open.isEmpty && data.suggestions.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(t('reminders.none'), style: TextStyle(color: context.colors.onSurfaceVariant)),
              ),
            if (done.isNotEmpty) ...[
              TextButton(
                onPressed: () => setState(() => _showDone = !_showDone),
                child: Text(_showDone ? t('reminders.hideDone') : t('reminders.showDone', {'count': done.length})),
              ),
              if (_showDone)
                for (final r in done) ReminderTile(reminder: r),
            ],
          ],
        ),
      );
    },
  );
}
