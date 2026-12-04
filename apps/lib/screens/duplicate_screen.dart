// Zwei Dokumente, die sich inhaltlich gleichen: das früher und das später eingegangene.
// Hier lässt sich eines davon löschen – oder vermerken, dass es keine Duplikate sind.

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../widgets/pdf_view.dart';
import 'document_screen.dart';

class DuplicateScreen extends StatefulWidget {
  const DuplicateScreen({super.key, required this.id});
  final String id;
  @override
  State<DuplicateScreen> createState() => _DuplicateScreenState();
}

class _DuplicateScreenState extends State<DuplicateScreen> {
  Doc? _later, _earlier;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final later = await api.document(widget.id);
      final earlier = later.duplicateOf == null ? null : await api.document(later.duplicateOf!);
      if (!mounted) return;
      if (earlier == null) {
        // inzwischen kein Duplikat mehr – dann gibt es nichts zu vergleichen
        _open(widget.id);
        return;
      }
      setState(() {
        _later = later;
        _earlier = earlier;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _open(String id) =>
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => DocumentScreen(id: id)));

  void _refreshLists() => session.changed({Topic.documents, Topic.system, Topic.history});

  Future<void> _dismiss() async {
    setState(() => _busy = true);
    try {
      await api.notDuplicate(widget.id);
      _refreshLists();
      if (!mounted) return;
      showMessage(context, t('document.duplicate.dismissed'));
      _open(widget.id);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Doc doc, String keepId) async {
    final ok = await confirm(context,
        title: t('document.delete.title'),
        text: t('document.delete.text', {'title': doc.title}),
        confirmLabel: t('document.delete.confirm'),
        danger: true);
    if (!ok) return;
    try {
      await api.deleteDocument(doc.id, asDuplicate: true);
      _refreshLists();
      if (!mounted) return;
      showMessage(context, t('document.deleted'));
      _open(keepId);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final later = _later, earlier = _earlier;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(t('duplicates.title')),
          bottom: later == null
              ? null
              : TabBar(tabs: [Tab(text: t('duplicates.older')), Tab(text: t('duplicates.newer'))]),
          actions: [
            if (later != null && later.canEdit)
              TextButton(onPressed: _busy ? null : _dismiss, child: Text(t('document.duplicate.dismiss'))),
          ],
        ),
        body: _error != null
            ? ErrorView(_error, onRetry: () {
                setState(() => _error = null);
                _load();
              })
            : later == null || earlier == null
                ? const Center(child: CircularProgressIndicator())
                : Column(children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Text(t('duplicates.subtitle'), style: TextStyle(color: context.colors.onSurfaceVariant)),
                    ),
                    Expanded(
                      child: TabBarView(children: [
                        _Side(doc: earlier, onDelete: () => _delete(earlier, later.id)),
                        _Side(doc: later, onDelete: () => _delete(later, earlier.id)),
                      ]),
                    ),
                  ]),
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({required this.doc, required this.onDelete});
  final Doc doc;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant);
    return ListView(padding: const EdgeInsets.all(12), children: [
      Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            InkWell(
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DocumentScreen(id: doc.id, initial: doc))),
              child: Text(doc.title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 6),
            Wrap(spacing: 5, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(formatDateTime(doc.createdAt), style: muted),
              Text('·', style: muted),
              Icon(sourceIcon(doc.source), size: 14, color: context.colors.onSurfaceVariant),
              Text(t('document.source.${doc.source.name}'), style: muted),
              Text('·', style: muted),
              Text(doc.originalFilename, style: muted),
              if (doc.sizeBytes > 0) ...[Text('·', style: muted), Text(formatBytes(doc.sizeBytes), style: muted)],
            ]),
            if (doc.canDelete) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: context.tones.danger),
                onPressed: doc.retentionLocked ? null : onDelete,
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text(t('duplicates.deleteThis')),
              ),
              if (doc.retentionLocked && doc.retainUntil != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(t('document.retention.locked', {'date': formatLongDate(doc.retainUntil)}), style: muted),
                ),
            ],
          ]),
        ),
      ),
      const SizedBox(height: 12),
      PdfPreview(doc: doc, height: MediaQuery.sizeOf(context).height * 0.62),
    ]);
  }
}
