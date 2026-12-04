// Die Historie: neue Dokumente mit Quelle, Bearbeitungen und Löschungen – neueste zuerst.

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'document_screen.dart';

const _pageSize = 50;

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final List<HistoryEntry> _entries = [];
  int _loadedPages = 0;
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  Timer? _poll;
  StreamSubscription<Set<Topic>>? _changes;

  @override
  void initState() {
    super.initState();
    _changes = session.changes.listen((topics) {
      if (topics.contains(Topic.history) || topics.contains(Topic.documents)) _reload(quiet: true);
    });
    _reload();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _reload(quiet: true));
  }

  @override
  void dispose() {
    _changes?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  /// Lädt alle bisher angezeigten Seiten neu – so springt die Liste nicht zurück.
  Future<void> _reload({bool quiet = false}) async {
    if (!quiet && _entries.isEmpty) setState(() => _loading = true);
    try {
      final pages = _loadedPages < 1 ? 1 : _loadedPages;
      final first = await api.history(0, _pageSize * pages);
      if (!mounted) return;
      setState(() {
        _entries
          ..clear()
          ..addAll(first.items);
        _total = first.total;
        _loadedPages = pages;
        _error = null;
      });
    } catch (e) {
      if (mounted && !quiet) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _more() async {
    setState(() => _loadingMore = true);
    try {
      final next = await api.history(_loadedPages, _pageSize);
      if (!mounted) return;
      setState(() {
        _entries.addAll(next.items.where((e) => !_entries.any((x) => x.id == e.id)));
        _total = next.total;
        _loadedPages++;
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null && _entries.isEmpty) {
      body = ErrorView(_error, onRetry: () => _reload());
    } else {
      body = RefreshIndicator(
        onRefresh: () => _reload(quiet: true),
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Text(t('history.subtitle'), style: TextStyle(color: context.colors.onSurfaceVariant)),
          ),
          if (_entries.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: EmptyState(icon: Icons.history, title: t('history.empty')),
            )
          else
            Card(
              margin: EdgeInsets.zero,
              child: Column(children: [
                for (var i = 0; i < _entries.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _HistoryTile(entry: _entries[i]),
                ],
              ]),
            ),
          if (_entries.length < _total)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Center(
                child: OutlinedButton(
                  onPressed: _loadingMore ? null : _more,
                  child: _loadingMore
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(t('history.more')),
                ),
              ),
            ),
        ]),
      );
    }
    return Scaffold(appBar: AppBar(title: Text(t('history.title'))), body: body);
  }
}

class _HistoryTile extends StatefulWidget {
  const _HistoryTile({required this.entry});
  final HistoryEntry entry;
  @override
  State<_HistoryTile> createState() => _HistoryTileState();
}

class _HistoryTileState extends State<_HistoryTile> {
  bool _busy = false;

  Future<void> _undo() async {
    setState(() => _busy = true);
    try {
      await api.undoHistory(widget.entry.id);
      session.changed({Topic.history, Topic.documents, Topic.document, Topic.system});
      if (mounted) showMessage(context, t('history.undone'));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final tones = context.tones;
    final (icon, bg, fg) = switch (e.action) {
      HistoryAction.IMPORTED => (Icons.note_add_outlined, tones.brandSoft, tones.brandInk),
      HistoryAction.EDITED => (Icons.edit_outlined, context.colors.surfaceContainerHighest, context.colors.onSurface),
      HistoryAction.DELETED => (Icons.delete_outline, tones.dangerSoft, tones.danger),
    };
    final what = e.change != null && e.action != HistoryAction.IMPORTED
        ? '${t('history.actions.${e.action.name}')}: ${t('history.changes.${e.change}')}'
        : t('history.actions.${e.action.name}');
    final muted = TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant);
    final deleted = e.action == HistoryAction.DELETED;

    return Opacity(
      opacity: e.undoneAt != null ? 0.6 : 1,
      child: InkWell(
        onTap: deleted
            ? null
            : () => Navigator.push(context, MaterialPageRoute(builder: (_) => DocumentScreen(id: e.documentId))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(9)),
              child: Icon(icon, size: 18, color: fg),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  e.documentTitle,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    decoration: deleted ? TextDecoration.lineThrough : null,
                    color: deleted ? context.colors.onSurfaceVariant : null,
                  ),
                ),
                const SizedBox(height: 2),
                Text(formatDateTime(e.at), style: muted.copyWith(fontSize: 12)),
                const SizedBox(height: 2),
                Wrap(spacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(what, style: muted.copyWith(fontWeight: FontWeight.w600, color: context.colors.onSurface)),
                  if (e.source != null) ...[
                    Text('·', style: muted),
                    Icon(sourceIcon(e.source!), size: 14, color: context.colors.onSurfaceVariant),
                    Text(t('document.source.${e.source!.name}'), style: muted),
                  ],
                  Text('·', style: muted),
                  Text(e.user != null ? t('history.by', {'user': e.user}) : t('history.automatic'), style: muted),
                ]),
                if (e.origin != null)
                  Text(e.origin!, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted.copyWith(fontSize: 12)),
                if (e.undoneAt != null)
                  Text(
                    [
                      t('history.undone'),
                      if (e.undoneBy != null) t('history.by', {'user': e.undoneBy}),
                      formatDateTime(e.undoneAt),
                    ].join(' · '),
                    style: muted.copyWith(fontSize: 12),
                  ),
              ]),
            ),
            if (e.undoable)
              _busy
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : IconButton(tooltip: t('history.undo'), icon: const Icon(Icons.undo), onPressed: _undo),
          ]),
        ),
      ),
    );
  }
}
