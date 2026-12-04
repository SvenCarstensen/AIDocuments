// Seiten bearbeiten: umsortieren, drehen, entfernen, ab einer Seite in ein eigenes Dokument trennen und andere
// Dokumente anhängen. Gespeichert wird als neue Fassung – die bisherige bleibt erhalten.

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../screens/document_screen.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class _Item {
  _Item(this.page);
  final int page; // die bisherige Seite (ab 1)
  int rotate = 0;
  bool removed = false;
}

void _refreshLists() => session.changed({Topic.documents, Topic.versions, Topic.history, Topic.system});

class PagesEditor extends StatefulWidget {
  const PagesEditor({super.key, required this.doc, required this.onChanged});
  final Doc doc;
  final ValueChanged<Doc> onChanged;
  @override
  State<PagesEditor> createState() => _PagesEditorState();
}

class _PagesEditorState extends State<PagesEditor> {
  late final List<_Item> _items = [for (var i = 1; i <= (widget.doc.pageCount ?? 0); i++) _Item(i)];
  bool _busy = false;

  List<_Item> get _kept => _items.where((i) => !i.removed).toList();
  bool get _changed {
    for (var i = 0; i < _items.length; i++) {
      final item = _items[i];
      if (item.removed || item.rotate % 360 != 0 || item.page != i + 1) return true;
    }
    return false;
  }

  void _done(Doc updated) {
    widget.onChanged(updated);
    _refreshLists();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final updated = await api.rearrangePages(
          widget.doc.id, [for (final item in _kept) (page: item.page, rotate: item.rotate % 360)]);
      _done(updated);
      if (!mounted) return;
      showMessage(context, t('pages.saved'));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _split(int fromPage) async {
    final ok = await confirm(context,
        title: t('pages.split.title'), text: t('pages.split.text', {'page': fromPage}), confirmLabel: t('pages.split.confirm'));
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = await api.splitDocument(widget.doc.id, fromPage);
      _done(result.original);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      showMessage(context, t('pages.split.done'),
          action: SnackBarAction(
            label: t('pages.split.open'),
            onPressed: () => navigator.push(MaterialPageRoute(builder: (_) => DocumentScreen(id: result.createdId))),
          ));
      navigator.pop();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _merge() async {
    final updated = await Navigator.push<Doc>(
        context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => _MergeScreen(doc: widget.doc)));
    if (updated == null || !mounted) return;
    _done(updated);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.doc;
    final changed = _changed;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('pages.title')),
        actions: [
          TextButton(
            onPressed: !changed || _kept.isEmpty || _busy ? null : _save,
            child: Text(t('common.save')),
          ),
        ],
      ),
      body: Column(children: [
        if (_busy) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(t('pages.intro'), style: TextStyle(color: context.colors.onSurfaceVariant)),
        ),
        if (_kept.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Notice(t('pages.noneLeft'), tone: Tone.warn)),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            itemCount: _items.length,
            onReorderItem: (from, to) => setState(() {
              _items.insert(to, _items.removeAt(from));
            }),
            itemBuilder: (context, index) {
              final item = _items[index];
              return Card(
                key: ValueKey(item.page),
                margin: const EdgeInsets.only(bottom: 8),
                child: Opacity(
                  opacity: item.removed ? 0.45 : 1,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(children: [
                      SizedBox(
                        width: 72,
                        height: 96,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: ColoredBox(
                            color: context.colors.surfaceContainerHighest,
                            child: AnimatedRotation(
                              turns: item.rotate / 360,
                              duration: const Duration(milliseconds: 200),
                              child: ServerImage(
                                api.pageImagePath(doc.id, item.page, doc.modifiedAt),
                                fit: BoxFit.contain,
                                alignment: Alignment.center,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(t('pages.page', {'number': index + 1}), style: const TextStyle(fontWeight: FontWeight.w600)),
                          if (item.page != index + 1)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Pill(t('pages.wasPage', {'number': item.page}), tone: Tone.brand),
                            ),
                          const SizedBox(height: 4),
                          Row(children: [
                            IconButton(
                              tooltip: t('pages.rotate'),
                              icon: const Icon(Icons.rotate_right),
                              onPressed: item.removed ? null : () => setState(() => item.rotate += 90),
                            ),
                            item.removed
                                ? IconButton(
                                    tooltip: t('pages.keep'),
                                    icon: const Icon(Icons.undo),
                                    onPressed: () => setState(() => item.removed = false),
                                  )
                                : IconButton(
                                    tooltip: t('pages.remove'),
                                    icon: Icon(Icons.delete_outline, color: context.tones.danger),
                                    onPressed: () => setState(() => item.removed = true),
                                  ),
                            IconButton(
                              tooltip: changed ? t('pages.saveFirst') : t('pages.split.here'),
                              icon: const Icon(Icons.content_cut),
                              onPressed: index == 0 || changed || _busy ? null : () => _split(index + 1),
                            ),
                          ]),
                        ]),
                      ),
                      ReorderableDragStartListener(
                        index: index,
                        child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle)),
                      ),
                    ]),
                  ),
                ),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: changed || _busy ? null : _merge,
                icon: const Icon(Icons.note_add_outlined),
                label: Text(changed ? t('pages.saveFirst') : t('pages.merge.button')),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Andere Dokumente auswählen, deren Seiten angehängt werden; sie kommen danach in den Papierkorb.
class _MergeScreen extends StatefulWidget {
  const _MergeScreen({required this.doc});
  final Doc doc;
  @override
  State<_MergeScreen> createState() => _MergeScreenState();
}

class _MergeScreenState extends State<_MergeScreen> {
  final _selected = <Doc>[];
  List<Doc>? _results;
  Object? _error;
  Timer? _debounce;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _search(String q) async {
    try {
      final page = await api.documents(DocumentQuery(q: q, sort: SortOrder.newest), 0, 20);
      if (mounted) setState(() => _results = page.items.where((d) => d.id != widget.doc.id).toList());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _merge() async {
    setState(() => _busy = true);
    try {
      final updated = await api.mergeDocuments(widget.doc.id, [for (final d in _selected) d.id]);
      if (!mounted) return;
      showMessage(context, t('pages.merge.done', {'count': _selected.length}));
      Navigator.pop(context, updated);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return Scaffold(
      appBar: AppBar(title: Text(t('pages.merge.title'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(t('pages.merge.intro', {'title': widget.doc.title}), style: TextStyle(color: context.colors.onSurfaceVariant)),
        const SizedBox(height: 12),
        TextField(
          autofocus: true,
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: t('pages.merge.search')),
          onChanged: (q) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 300), () => _search(q.trim()));
          },
        ),
        const SizedBox(height: 12),
        if (_error != null)
          Notice(errorMessage(_error!), tone: Tone.danger)
        else if (results == null)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
        else if (results.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(t('pages.merge.none'), textAlign: TextAlign.center, style: TextStyle(color: context.colors.onSurfaceVariant)),
          )
        else
          Card(
            margin: EdgeInsets.zero,
            child: Column(children: [
              for (final candidate in results) _candidate(candidate),
            ]),
          ),
        const SizedBox(height: 8),
        Text(t('pages.merge.hint'), style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant)),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton(
            onPressed: _selected.isEmpty || _busy ? null : _merge,
            child: Text(t('pages.merge.confirm', {'count': _selected.length})),
          ),
        ),
      ),
    );
  }

  Widget _candidate(Doc candidate) {
    final position = _selected.indexWhere((d) => d.id == candidate.id);
    final reason = !candidate.canDelete
        ? t('pages.merge.noDeleteRight')
        : candidate.retentionLocked && candidate.retainUntil != null
            ? t('document.retention.locked', {'date': formatLongDate(candidate.retainUntil)})
            : null;
    return CheckboxListTile(
      value: position >= 0,
      onChanged: reason != null
          ? null
          : (_) => setState(() {
                if (position >= 0) {
                  _selected.removeAt(position);
                } else {
                  _selected.add(candidate);
                }
              }),
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(candidate.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(reason ?? t('document.details.pageCount', {'count': candidate.pageCount ?? 0})),
      secondary: position >= 0
          ? CircleAvatar(
              radius: 12,
              backgroundColor: context.colors.primary,
              child: Text('${position + 1}', style: TextStyle(fontSize: 12, color: context.colors.onPrimary)),
            )
          : null,
    );
  }
}
