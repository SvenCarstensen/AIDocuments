// Ein Dokument: PDF-Ansicht, Hinweise, Wiedervorlage, Vertrag, E-Rechnung, Freigaben, Übersicht/Volltext/Fragen –
// und die Aktionen Herunterladen, Bearbeiten, Seiten, Fassungen, Teilen, Löschen.
// In breiten Fenstern steht das PDF in voller Höhe links, alles Übrige in einer Spalte rechts daneben.

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/document_types.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/platform.dart';
import '../core/session.dart';
import '../ui/deliver.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../widgets/contracts.dart';
import '../widgets/document_chat.dart';
import '../widgets/edit_document.dart';
import '../widgets/einvoice.dart';
import '../widgets/pages_editor.dart';
import '../widgets/pdf_view.dart';
import '../widgets/reminders.dart';
import '../widgets/shares.dart';
import '../widgets/versions.dart';
import 'duplicate_screen.dart';
import 'home_shell.dart';

class DocumentScreen extends StatefulWidget {
  const DocumentScreen({super.key, required this.id, this.initial});
  final String id;
  final Doc? initial;
  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  late Doc? _doc = widget.initial;
  Object? _error;
  int _tab = 0;
  Timer? _poll;
  StreamSubscription<Set<Topic>>? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = session.changes.listen((topics) {
      if (topics.contains(Topic.document)) _load();
    });
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_doc?.busy ?? false) _load();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final doc = await api.document(widget.id);
      if (!mounted) return;
      setState(() {
        _doc = doc;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _updated(Doc doc) {
    setState(() => _doc = doc);
    session.changed({Topic.documents, Topic.history, Topic.versions});
  }

  Future<void> _share(Doc doc) async {
    try {
      final file = await api.download(api.filePath(doc.id), _pdfName(doc), query: {'download': 'true'});
      if (!mounted) return;
      await deliverFile(context, file, name: _pdfName(doc), mimeType: 'application/pdf', subject: doc.title);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _delete(Doc doc) async {
    final ok = await confirm(context,
        title: t('document.delete.title'),
        text: t('document.delete.text', {'title': doc.title}),
        confirmLabel: t('document.delete.confirm'),
        danger: true);
    if (!ok || !mounted) return;
    try {
      await api.deleteDocument(doc.id);
      session.changed({Topic.documents, Topic.history, Topic.system});
      if (!mounted) return;
      showMessage(context, t('document.deleted'));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _action(String action, Doc doc) async {
    switch (action) {
      case 'edit':
        final updated = await showEditDocument(context, doc);
        if (updated != null) _updated(updated);
      case 'pages':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => PagesEditor(doc: doc, onChanged: _updated)));
      case 'versions':
        await showVersions(context, doc, onRestored: _updated);
      case 'share':
        await showCreateShare(context, doc);
      case 'download':
        await _share(doc);
      case 'delete':
        await _delete(doc);
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    if (doc == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _error != null ? ErrorView(_error, onRetry: _load) : const Center(child: CircularProgressIndicator()),
      );
    }
    final editable = doc.canEdit;
    return Scaffold(
      appBar: AppBar(
        title: Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: t('document.download'), icon: Icon(deliverIcon), onPressed: () => _share(doc)),
          if (editable)
            IconButton(
              tooltip: t('common.edit'),
              icon: const Icon(Icons.edit_outlined),
              onPressed: doc.busy ? null : () => _action('edit', doc),
            ),
          PopupMenuButton<String>(
            onSelected: (value) => _action(value, doc),
            itemBuilder: (_) => [
              if (editable)
                _menu('pages', Icons.auto_stories_outlined, t('pages.button'), enabled: !doc.busy && (doc.pageCount ?? 0) > 0),
              _menu('versions', Icons.history, t('document.versions.title'), enabled: !doc.busy),
              if (editable) _menu('share', Icons.link, t('share.button')),
              if (doc.canDelete)
                _menu('delete', Icons.delete_outline, t('common.delete'), enabled: !doc.retentionLocked, danger: true),
            ],
          ),
        ],
      ),
      body: context.isTwoPane
          ? LayoutBuilder(
              builder: (context, constraints) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 0, 12),
                    child: PdfPreview(doc: doc, height: constraints.maxHeight - 16),
                  ),
                ),
                SizedBox(width: _detailsPaneWidth, child: _details(context, doc, showPdf: false)),
              ]),
            )
          : _details(context, doc, showPdf: true),
    );
  }

  /// Alles zum Dokument untereinander; [showPdf] zeigt die PDF-Ansicht mit in der Spalte (schmale Fenster).
  Widget _details(BuildContext context, Doc doc, {required bool showPdf}) {
    final editable = doc.canEdit;
    return RefreshIndicator(
      onRefresh: () async {
        await _load();
        session.changed({Topic.reminders, Topic.contracts, Topic.shares});
      },
      child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
        _header(context, doc),
        const SizedBox(height: 12),
        if (showPdf) ...[PdfPreview(doc: doc), const SizedBox(height: 12)],
        ..._notices(context, doc),
        if (doc.eInvoice != null) ...[EInvoiceCard(doc: doc), const SizedBox(height: 12)],
        if (editable) SharesCard(doc: doc),
        RemindersCard(doc: doc),
        const SizedBox(height: 12),
        ContractCard(doc: doc),
        SegmentedButton<int>(
          segments: [
            ButtonSegment(value: 0, label: Text(t('document.tabs.overview'))),
            ButtonSegment(value: 1, label: Text(t('document.tabs.text'))),
            ButtonSegment(value: 2, label: Text(t('document.tabs.chat'))),
          ],
          selected: {_tab},
          showSelectedIcon: false,
          onSelectionChanged: (value) => setState(() => _tab = value.first),
        ),
        const SizedBox(height: 12),
        switch (_tab) {
          0 => _overview(context, doc),
          1 => _FullText(doc: doc),
          _ => DocumentChat(doc: doc),
        },
      ]),
    );
  }

  PopupMenuItem<String> _menu(String value, IconData icon, String label, {bool enabled = true, bool danger = false}) {
    final color = danger ? context.tones.danger : null;
    return PopupMenuItem(
      value: value,
      enabled: enabled,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon, color: color),
        title: Text(label, style: TextStyle(color: color)),
      ),
    );
  }

  Widget _header(BuildContext context, Doc doc) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SelectableText(doc.title, style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (doc.category != null) Pill(documentTypeLabel(doc.category!), tone: Tone.brand),
          StatusPill(doc),
          if (doc.correspondent != null) Text(doc.correspondent!, style: TextStyle(color: context.colors.onSurfaceVariant)),
          if (doc.documentDate != null)
            Text(formatLongDate(doc.documentDate), style: TextStyle(color: context.colors.onSurfaceVariant)),
        ]),
      ]);

  List<Widget> _notices(BuildContext context, Doc doc) {
    final list = <Widget>[
      if (doc.busy) Notice(t('document.processingNotice')),
      if (doc.status == DocumentStatus.FAILED && doc.errorMessage != null) Notice(doc.errorMessage!, tone: Tone.danger),
      if (doc.status == DocumentStatus.INDEXED && doc.errorMessage != null) Notice(doc.errorMessage!, tone: Tone.warn),
      if (doc.status == DocumentStatus.TEXT_ONLY) Notice(t('document.textOnlyNotice'), tone: Tone.warn),
      if (doc.status == DocumentStatus.TEXT_ONLY && doc.errorMessage != null) Notice(doc.errorMessage!, tone: Tone.warn),
      if (doc.access == Permission.READ) Notice(t('document.readOnly')),
      if (doc.duplicateOf != null) _DuplicateNotice(doc: doc, onChanged: _updated),
    ];
    return [for (final n in list) Padding(padding: const EdgeInsets.only(bottom: 12), child: n)];
  }

  Widget _overview(BuildContext context, Doc doc) => Column(children: [
        if (doc.summary != null) ...[
          SectionCard(
            title: t('document.fields.summary'),
            icon: Icons.auto_awesome,
            child: SelectableText(doc.summary!, style: const TextStyle(height: 1.45)),
          ),
          const SizedBox(height: 12),
        ],
        SectionCard(
          title: t('document.fields.tags'),
          child: TagEditor(doc: doc, disabled: doc.busy || !doc.canEdit, onChanged: (d) => setState(() => _doc = d)),
        ),
        const SizedBox(height: 12),
        if (doc.keyFacts.isNotEmpty) ...[
          SectionCard(
            title: t('document.keyFacts'),
            child: Column(children: [for (final f in doc.keyFacts) DetailRow(f.label, f.value)]),
          ),
          const SizedBox(height: 12),
        ],
        SectionCard(
          title: t('document.details.title'),
          child: Column(children: [
            if (session.areas.length > 1) DetailRow(t('areas.label'), session.areaNameById(doc.areaId)),
            if (doc.retainUntil != null)
              DetailRow(
                t('document.retention.label'),
                doc.retentionLocked
                    ? t('document.retention.until', {'date': formatLongDate(doc.retainUntil)})
                    : t('document.retention.expired', {'date': formatLongDate(doc.retainUntil)}),
              ),
            DetailRow(t('document.details.file'), doc.originalFilename),
            DetailRow(
              t('document.details.size'),
              '${doc.pageCount != null ? '${t('document.details.pageCount', {'count': doc.pageCount})} · ' : ''}'
              '${formatBytes(doc.sizeBytes)}',
            ),
            if (doc.language != null) DetailRow(t('document.details.language'), doc.language!.toUpperCase()),
            DetailRow(
              t('document.details.source'),
              null,
              valueWidget: Row(children: [
                Icon(sourceIcon(doc.source), size: 16, color: context.colors.onSurfaceVariant),
                const SizedBox(width: 6),
                Flexible(child: Text(t('document.source.${doc.source.name}'))),
              ]),
            ),
            if (doc.mailSubject != null) DetailRow(t('document.details.mailSubject'), doc.mailSubject),
            if (doc.mailFrom != null) DetailRow(t('document.details.mailFrom'), doc.mailFrom),
            if (doc.mailReceivedAt != null) DetailRow(t('document.details.mailReceived'), formatDateTime(doc.mailReceivedAt)),
            DetailRow(t('document.details.added'), formatDateTime(doc.createdAt)),
            if (doc.ocrUsed)
              DetailRow(t('document.details.text'), null,
                  valueWidget: Align(
                      alignment: Alignment.centerLeft, child: Pill(t('documents.ocrBadge'), icon: Icons.document_scanner_outlined))),
          ]),
        ),
      ]);
}

/// So breit ist die Spalte mit den Angaben neben dem PDF.
const _detailsPaneWidth = 460.0;

String _pdfName(Doc doc) {
  final base = doc.originalFilename.replaceAll(RegExp(r'\.[^.]+$'), '');
  return '${base.isEmpty ? doc.title : base}.pdf';
}

class _FullText extends StatelessWidget {
  const _FullText({required this.doc});
  final Doc doc;
  @override
  Widget build(BuildContext context) => SectionCard(
        child: Loaded<String>(
          key: ValueKey(doc.processedAt),
          load: () => api.documentText(doc.id),
          builder: (context, text, _) => text.isEmpty
              ? Text(t('document.noText'), style: TextStyle(color: context.colors.onSurfaceVariant))
              : SelectableText(text, style: const TextStyle(fontSize: 13.5, height: 1.5)),
        ),
      );
}

/// Hinweis auf ein mögliches Duplikat – mit Weg zum Vergleich und der Möglichkeit, es zu verneinen.
class _DuplicateNotice extends StatelessWidget {
  const _DuplicateNotice({required this.doc, required this.onChanged});
  final Doc doc;
  final ValueChanged<Doc> onChanged;
  @override
  Widget build(BuildContext context) => Loaded<Doc>(
        load: () => api.document(doc.duplicateOf!),
        loading: const SizedBox.shrink(),
        error: (_, _) => const SizedBox.shrink(),
        builder: (context, other, _) => Notice(
          t('document.duplicate.notice', {'title': other.title}),
          tone: Tone.warn,
          action: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            TextButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DuplicateScreen(id: doc.id))),
              child: Text(t('duplicates.compare')),
            ),
            if (doc.canEdit)
              TextButton(
                onPressed: () async {
                  try {
                    final updated = await api.notDuplicate(doc.id);
                    onChanged(updated);
                    session.changed({Topic.system});
                    if (context.mounted) showMessage(context, t('document.duplicate.dismissed'));
                  } catch (e) {
                    if (context.mounted) showError(context, e);
                  }
                },
                child: Text(t('document.duplicate.dismiss')),
              ),
          ]),
        ),
      );
}

/// So viele Schlagworte behält der Server je Dokument.
const _maxTags = 12;
String _cleanTag(String raw) {
  final tag = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  return tag.length > 100 ? tag.substring(0, 100) : tag;
}

/// Die Schlagworte eines Dokuments: antippen führt zur Liste aller Dokumente damit, × entfernt, „Hinzufügen“
/// öffnet ein Feld mit Vorschlägen. Jede Änderung wird sofort gespeichert.
class TagEditor extends StatefulWidget {
  const TagEditor({super.key, required this.doc, required this.disabled, required this.onChanged});
  final Doc doc;
  final bool disabled;
  final ValueChanged<Doc> onChanged;
  @override
  State<TagEditor> createState() => _TagEditorState();
}

class _TagEditorState extends State<TagEditor> {
  late List<String> _tags = [...widget.doc.tags];
  Future<void> _queue = Future.value();

  @override
  void didUpdateWidget(TagEditor old) {
    super.didUpdateWidget(old);
    if (old.doc.tags.join('|') != widget.doc.tags.join('|')) _tags = [...widget.doc.tags];
  }

  void _save(List<String> tags) {
    final previous = _tags;
    setState(() => _tags = tags);
    // Nacheinander speichern: Jede Änderung schickt die ganze Liste, die letzte muss auch als letzte ankommen.
    _queue = _queue.then((_) async {
      try {
        final updated = await api.updateDocument(widget.doc.id, DocumentUpdate.of(widget.doc, tags: tags));
        if (mounted && _tags == tags) widget.onChanged(updated);
        session.changed({Topic.documents});
      } catch (e) {
        if (mounted) {
          setState(() => _tags = previous);
          showError(context, e);
        }
      }
    });
  }

  Future<void> _add() async {
    final facets = api.facets();
    final added = await showDialog<List<String>>(
      context: context,
      builder: (context) => _AddTagDialog(existing: _tags, facets: facets),
    );
    if (added == null) return;
    final next = [..._tags];
    for (final raw in added) {
      final tag = _cleanTag(raw);
      if (tag.isNotEmpty && !next.contains(tag) && next.length < _maxTags) next.add(tag);
    }
    if (next.length > _tags.length) _save(next..sort());
  }

  @override
  Widget build(BuildContext context) {
    if (_tags.isEmpty && widget.disabled) {
      return Text(t('app.tags.none'), style: TextStyle(color: context.colors.onSurfaceVariant));
    }
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final tag in _tags)
        TagChip(
          tag,
          onTap: () => HomeShell.showDocuments(context, tag: tag),
          onRemove: widget.disabled ? null : () => _save(_tags.where((t) => t != tag).toList()),
        ),
      if (!widget.disabled && _tags.length < _maxTags)
        ActionChip(
          avatar: const Icon(Icons.add, size: 16),
          label: Text(t('common.add')),
          visualDensity: VisualDensity.compact,
          onPressed: _add,
        ),
    ]);
  }
}

class _AddTagDialog extends StatefulWidget {
  const _AddTagDialog({required this.existing, required this.facets});
  final List<String> existing;
  final Future<Facets> facets;
  @override
  State<_AddTagDialog> createState() => _AddTagDialogState();
}

class _AddTagDialogState extends State<_AddTagDialog> {
  final _text = TextEditingController();
  List<String> _known = const [];

  @override
  void initState() {
    super.initState();
    widget.facets.then((f) {
      if (mounted) setState(() => _known = f.tags.map((t) => t.name).toList());
    }).catchError((_) {});
  }

  void _submit([String? value]) {
    // "rechnung, strom" ergibt zwei Schlagworte
    final parts = (value ?? _text.text).split(',').where((s) => s.trim().isNotEmpty).toList();
    Navigator.pop(context, parts);
  }

  @override
  Widget build(BuildContext context) {
    final needle = _cleanTag(_text.text);
    final suggestions =
        _known.where((n) => !widget.existing.contains(n) && (needle.isEmpty || n.contains(needle))).take(10).toList();
    return AlertDialog(
      title: Text(t('document.fields.tags')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          controller: _text,
          autofocus: true,
          maxLength: 100,
          onChanged: (_) => setState(() {}),
          onSubmitted: _submit,
          decoration: InputDecoration(hintText: t('document.tags.inputPlaceholder'), helperText: t('document.tags.inputHint'), helperMaxLines: 3),
        ),
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in suggestions) ActionChip(label: Text(s), onPressed: () => _submit(s)),
          ]),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('common.cancel'))),
        FilledButton(onPressed: _submit, child: Text(t('common.add'))),
      ],
    );
  }
}
