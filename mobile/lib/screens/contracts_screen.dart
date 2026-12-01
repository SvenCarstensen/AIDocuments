// Vertragsübersicht: alle sichtbaren Verträge – zuerst die, bei denen bald etwas zu tun ist.

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../widgets/contracts.dart';
import 'document_screen.dart';

class ContractsScreen extends StatefulWidget {
  const ContractsScreen({super.key});
  @override
  State<ContractsScreen> createState() => _ContractsScreenState();
}

class _ContractsScreenState extends State<ContractsScreen> {
  bool _all = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(t('contracts.title'))),
        body: Loaded<List<Contract>>(
          load: api.contracts,
          topics: const {Topic.contracts},
          builder: (context, contracts, reload) {
            final shown = contracts.where((c) => _all || c.status != 'ENDED').toList();
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                  child: Text(t('contracts.pageIntro'), style: TextStyle(color: context.colors.onSurfaceVariant)),
                ),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(value: false, label: Text(t('contracts.scope.running'))),
                    ButtonSegment(value: true, label: Text(t('contracts.scope.all'))),
                  ],
                  selected: {_all},
                  onSelectionChanged: (v) => setState(() => _all = v.first),
                ),
                const SizedBox(height: 12),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: EmptyState(
                      icon: Icons.draw_outlined,
                      title: t('contracts.emptyTitle'),
                      text: t('contracts.emptyText'),
                    ),
                  )
                else
                  Card(
                    margin: EdgeInsets.zero,
                    child: Column(children: [
                      for (var i = 0; i < shown.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        _ContractTile(contract: shown[i]),
                      ],
                    ]),
                  ),
              ]),
            );
          },
        ),
      );
}

class _ContractTile extends StatelessWidget {
  const _ContractTile({required this.contract});
  final Contract contract;

  @override
  Widget build(BuildContext context) {
    final c = contract;
    final next = c.cancelled || c.status == 'ENDED' || c.keyDate == null
        ? null
        : c.noticeDeadline != null
            ? t('contracts.row.cancelBy', {'date': formatLongDate(c.noticeDeadline)})
            : t('contracts.row.endsOn', {'date': formatLongDate(c.keyDate)});
    final meta = [
      c.partner,
      c.amount,
      c.endDate != null ? t('contracts.row.term', {'date': formatLongDate(c.endDate)}) : t('contracts.openEnded'),
      if (c.renewalMonths != null && c.renewalMonths! > 0) t('contracts.row.renews', {'count': c.renewalMonths}),
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    return ListTile(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DocumentScreen(id: c.documentId))),
      title: Text(c.documentTitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (meta.isNotEmpty) Text(meta, maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          ContractStatusPill(c.status),
          if (next != null) Text(next, style: TextStyle(fontWeight: FontWeight.w600, color: context.colors.onSurface)),
        ]),
      ]),
      trailing: const Icon(Icons.chevron_right),
    );
  }
}
