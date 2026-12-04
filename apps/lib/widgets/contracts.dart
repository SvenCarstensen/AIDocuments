// Vertragsangaben eines Dokuments: Laufzeit, Kündigungsfrist, Verlängerung – mit Erinnerung vor der Frist.

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _statusTone = {
  'ACTIVE': Tone.ok,
  'DUE_SOON': Tone.warn,
  'NOTICE_MISSED': Tone.danger,
  'CANCELLED': Tone.neutral,
  'ENDED': Tone.neutral,
  'OPEN_ENDED': Tone.brand,
};

class ContractStatusPill extends StatelessWidget {
  const ContractStatusPill(this.status, {super.key});
  final String status;
  @override
  Widget build(BuildContext context) => Pill(t('contracts.status.$status'), tone: _statusTone[status] ?? Tone.neutral);
}

String _months(int? value) => value == null || value == 0 ? '–' : t('contracts.months', {'count': value});

void _refresh() => session.changed({Topic.contracts, Topic.reminders});

class ContractCard extends StatelessWidget {
  const ContractCard({super.key, required this.doc});
  final Doc doc;

  @override
  Widget build(BuildContext context) => Loaded<Contract?>(
        load: () => api.documentContract(doc.id),
        topics: const {Topic.contracts},
        loading: const SizedBox.shrink(),
        error: (_, _) => const SizedBox.shrink(),
        builder: (context, contract, _) {
          if (contract == null && !doc.canEdit) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SectionCard(
              title: t('contracts.cardTitle'),
              icon: Icons.draw_outlined,
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              trailing: contract == null
                  ? null
                  : Row(mainAxisSize: MainAxisSize.min, children: [
                      ContractStatusPill(contract.status),
                      if (doc.canEdit)
                        PopupMenuButton<String>(
                          onSelected: (action) async {
                            if (action == 'edit') {
                              await showContractDialog(context, doc, contract);
                            } else {
                              final ok = await confirm(context,
                                  title: t('contracts.remove.title'),
                                  text: t('contracts.remove.text'),
                                  confirmLabel: t('common.delete'),
                                  danger: true);
                              if (!ok) return;
                              try {
                                await api.deleteContract(doc.id);
                                _refresh();
                                if (context.mounted) showMessage(context, t('contracts.removed'));
                              } catch (e) {
                                if (context.mounted) showError(context, e);
                              }
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(value: 'edit', child: Text(t('contracts.edit'))),
                            PopupMenuItem(value: 'delete', child: Text(t('contracts.remove.label'))),
                          ],
                        ),
                    ]),
              child: contract == null
                  ? Row(children: [
                      Expanded(child: Text(t('contracts.none'), style: TextStyle(color: context.colors.onSurfaceVariant))),
                      OutlinedButton(onPressed: () => showContractDialog(context, doc, null), child: Text(t('contracts.add'))),
                    ])
                  : Column(children: [
                      if (contract.partner != null) DetailRow(t('contracts.fields.partner'), contract.partner),
                      if (contract.startDate != null) DetailRow(t('contracts.fields.startDate'), formatLongDate(contract.startDate)),
                      DetailRow(t('contracts.fields.endDate'),
                          contract.endDate != null ? formatLongDate(contract.endDate) : t('contracts.openEnded')),
                      if (contract.renewalMonths != null && contract.renewalMonths! > 0)
                        DetailRow(t('contracts.fields.renewal'), _months(contract.renewalMonths)),
                      if (contract.noticeMonths != null && contract.noticeMonths! > 0)
                        DetailRow(t('contracts.fields.notice'), _months(contract.noticeMonths)),
                      if (contract.noticeDeadline != null && !contract.cancelled)
                        DetailRow(t('contracts.fields.deadline'), formatLongDate(contract.noticeDeadline)),
                      if (contract.amount != null) DetailRow(t('contracts.fields.amount'), contract.amount),
                    ]),
            ),
          );
        },
      );
}

Future<void> showContractDialog(BuildContext context, Doc doc, Contract? contract) => Navigator.push(
      context,
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => _ContractScreen(doc: doc, contract: contract)),
    );

class _ContractScreen extends StatefulWidget {
  const _ContractScreen({required this.doc, this.contract});
  final Doc doc;
  final Contract? contract;
  @override
  State<_ContractScreen> createState() => _ContractScreenState();
}

class _ContractScreenState extends State<_ContractScreen> {
  late final c = widget.contract;
  late final _partner = TextEditingController(text: c?.partner ?? widget.doc.correspondent ?? '');
  late String? _start = c?.startDate;
  late String? _end = c?.endDate;
  late final _notice = TextEditingController(text: c?.noticeMonths?.toString() ?? '');
  late final _renewal = TextEditingController(text: c == null ? '12' : (c!.renewalMonths?.toString() ?? ''));
  late final _amount = TextEditingController(text: c?.amount ?? '');
  late final _reminderDays = TextEditingController(text: (c?.reminderDays ?? 14).toString());
  late bool _cancelled = c?.cancelled ?? false;
  late String _assignee = c?.assigneeId ?? session.user!.id;
  List<Person>? _people;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    api.reminderAssignees(widget.doc.id).then((p) {
      if (mounted) setState(() => _people = p);
    }).catchError((_) {});
  }

  int? _number(TextEditingController c) {
    final value = int.tryParse(c.text.trim());
    return value?.clamp(0, 999).toInt();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.saveContract(widget.doc.id, {
        'partner': _partner.text.trim().isEmpty ? null : _partner.text.trim(),
        'startDate': _start,
        'endDate': _end,
        'noticeMonths': _number(_notice),
        'renewalMonths': _number(_renewal),
        'amount': _amount.text.trim().isEmpty ? null : _amount.text.trim(),
        'reminderDays': _number(_reminderDays) ?? 14,
        'cancelled': _cancelled,
        'assigneeId': _assignee,
      });
      _refresh();
      if (!mounted) return;
      showMessage(context, t('contracts.saved'));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _numberField(TextEditingController controller, String label, {String? hint}) => TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label, helperText: hint, helperMaxLines: 3),
      );

  @override
  Widget build(BuildContext context) {
    final me = session.user!;
    final people = _people ?? [Person(me.id, me.username)];
    return Scaffold(
      appBar: AppBar(
        title: Text(c != null ? t('contracts.edit') : t('contracts.add')),
        actions: [TextButton(onPressed: _busy ? null : _save, child: Text(t('common.save')))],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(t('contracts.intro'), style: TextStyle(color: context.colors.onSurfaceVariant)),
        const SizedBox(height: 14),
        if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 12)],
        TextField(controller: _partner, maxLength: 255, decoration: InputDecoration(labelText: t('contracts.fields.partner'), counterText: '')),
        const SizedBox(height: 12),
        TextField(
          controller: _amount,
          maxLength: 100,
          decoration: InputDecoration(labelText: t('contracts.fields.amount'), helperText: t('contracts.amountHint'), counterText: ''),
        ),
        const SizedBox(height: 12),
        DateField(label: t('contracts.fields.startDate'), value: _start, onChanged: (v) => setState(() => _start = v)),
        const SizedBox(height: 12),
        DateField(
          label: t('contracts.fields.endDate'),
          hint: t('contracts.endDateHint'),
          value: _end,
          onChanged: (v) => setState(() => _end = v),
        ),
        const SizedBox(height: 12),
        _numberField(_notice, t('contracts.fields.notice'), hint: t('contracts.noticeHint')),
        const SizedBox(height: 12),
        _numberField(_renewal, t('contracts.fields.renewal'), hint: t('contracts.renewalHint')),
        const SizedBox(height: 12),
        _numberField(_reminderDays, t('contracts.fields.reminderDays')),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: people.any((p) => p.id == _assignee) ? _assignee : people.first.id,
          decoration: InputDecoration(labelText: t('reminders.assignee')),
          items: [
            for (final p in people)
              DropdownMenuItem(value: p.id, child: Text(p.id == me.id ? t('reminders.me', {'name': p.username}) : p.username)),
          ],
          onChanged: (v) => setState(() => _assignee = v ?? _assignee),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _cancelled,
          onChanged: (v) => setState(() => _cancelled = v),
          title: Text(t('contracts.fields.cancelled')),
          subtitle: Text(t('contracts.cancelledHint')),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : _save, child: Text(t('common.save'))),
      ]),
    );
  }
}
