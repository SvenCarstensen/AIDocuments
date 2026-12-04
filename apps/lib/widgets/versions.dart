// Die Fassungen der PDF-Datei: ansehen, weitergeben, wiederherstellen (als neue Fassung).

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/deliver.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'pdf_view.dart';

Future<void> showVersions(BuildContext context, Doc doc, {required ValueChanged<Doc> onRestored}) => Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => _VersionsScreen(doc: doc, onRestored: onRestored)),
    );

class _VersionsScreen extends StatelessWidget {
  const _VersionsScreen({required this.doc, required this.onRestored});
  final Doc doc;
  final ValueChanged<Doc> onRestored;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(t('document.versions.title'))),
        body: Loaded<List<DocVersion>>(
          load: () => api.versions(doc.id),
          topics: const {Topic.versions},
          builder: (context, versions, reload) => ListView(padding: const EdgeInsets.all(12), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text(t('document.versions.intro'), style: TextStyle(color: context.colors.onSurfaceVariant)),
            ),
            Card(
              child: Column(children: [
                for (final v in versions)
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: context.tones.brandSoft,
                      child: Text('${v.number}', style: TextStyle(color: context.tones.brandInk, fontWeight: FontWeight.w600)),
                    ),
                    title: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      Text(t('document.versions.kinds.${v.kind}', {'from': v.restoredFrom ?? ''}),
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (v.current) Pill(t('document.versions.current'), tone: Tone.brand),
                    ]),
                    subtitle: Text([
                      if (v.createdAt != null) formatDateTime(v.createdAt),
                      if (v.createdBy != null) t('history.by', {'user': v.createdBy}),
                      if (v.pageCount != null) t('document.details.pageCount', {'count': v.pageCount}),
                      if (v.sizeBytes != null) formatBytes(v.sizeBytes!),
                    ].join(' · ')),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PdfScreen(
                          title: t('document.versions.view', {'number': v.number}),
                          path: api.versionPath(doc.id, v.number),
                          stamp: 'v${v.number}',
                          name: '${doc.title} (${v.number}).pdf',
                        ),
                      ),
                    ),
                    trailing: PopupMenuButton<String>(
                      onSelected: (action) async {
                        if (action == 'share') {
                          try {
                            final name = '${doc.title} (${v.number}).pdf';
                            final file = await cachedPdf(api.versionPath(doc.id, v.number), 'v${v.number}', name);
                            if (!context.mounted) return;
                            await deliverFile(context, file, name: name, mimeType: 'application/pdf');
                          } catch (e) {
                            if (context.mounted) showError(context, e);
                          }
                        } else if (action == 'restore') {
                          final ok = await confirm(context,
                              title: t('document.versions.restoreTitle', {'number': v.number}),
                              text: t('document.versions.restoreText'),
                              confirmLabel: t('document.versions.restoreConfirm'));
                          if (!ok) return;
                          try {
                            final updated = await api.restoreVersion(doc.id, v.number);
                            onRestored(updated);
                            await reload();
                            if (context.mounted) showMessage(context, t('document.versions.restored', {'number': v.number}));
                          } catch (e) {
                            if (context.mounted) showError(context, e);
                          }
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 'share', child: Text(t('document.versions.download', {'number': v.number}))),
                        if (!v.current && doc.canEdit)
                          PopupMenuItem(value: 'restore', child: Text(t('document.versions.restore', {'number': v.number}))),
                      ],
                    ),
                  ),
              ]),
            ),
          ]),
        ),
      );
}
