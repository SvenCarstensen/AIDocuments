// Die Dokumentliste: Suche (Stichworte oder KI-Frage), Filter, Sortierung, Kacheln oder Liste, Export als ZIP.
// In breiten Fenstern stehen die Filter dauerhaft neben der Liste, sonst in einem Blatt von unten.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
import '../widgets/upload.dart';
import 'document_screen.dart';
import 'duplicate_screen.dart';

/// Filterwünsche von außen (Schlagwort in der Dokumentansicht, Status-Hinweise).
final _externalQuery = ValueNotifier<DocumentQuery?>(null);

/// Der Bereich, den die Liste gerade zeigt – dorthin gehen auch Dateien, die in das Fenster gezogen werden.
String _uploadArea = '';

final _searchFocus = FocusNode();

/// So breit ist die Filterspalte neben der Liste.
const _filterPaneWidth = 300.0;

class DocumentsScreen extends StatefulWidget {
  const DocumentsScreen({super.key});

  static void applyTag(String tag) => _externalQuery.value = DocumentQuery(tags: [tag]);

  /// Leer = der allgemeine Bereich.
  static String get uploadArea => _uploadArea;

  /// Setzt die Schreibmarke in das Suchfeld (Strg/⌘+F).
  static void focusSearch() => _searchFocus.requestFocus();

  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();
}

const _pageSize = 30;
const _sortPreference = 'documents.sort';

class _DocumentsScreenState extends State<DocumentsScreen> {
  static Future<void>? _sortWrite;

  DocumentQuery _query = DocumentQuery();
  SortOrder? _sortChoice;
  bool _preferencesLoaded = false;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  bool _aiMode = true;
  // Am Desktop ist Platz für Kacheln – dort die Vorgabe, bis man selbst umschaltet
  bool _grid = isDesktop;
  bool _asking = false;

  final List<Doc> _items = [];
  int _total = 0;
  int _page = 0;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  Facets? _facets;

  int _generation = 0;
  Future<void>? _reloadRequest;
  Timer? _debounce;
  Timer? _poll;
  StreamSubscription<Set<Topic>>? _sub;

  @override
  void initState() {
    super.initState();
    _uploadArea = '';
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 600) _loadMore();
    });
    _sub = session.changes.listen((topics) {
      if (topics.contains(Topic.documents) || topics.contains(Topic.document)) _reload(silent: true);
    });
    _externalQuery.addListener(_onExternal);
    unawaited(_initializePreferences());
    // Solange etwas verarbeitet wird, eng nachfragen; sonst gelegentlich nach neuen Eingängen sehen.
    _poll = Timer.periodic(const Duration(seconds: 5), (tick) {
      if (_reloadRequest != null) return;
      final working = (session.system?.processing ?? 0) > 0 || _items.any((d) => d.busy);
      if (working || tick.tick % 6 == 0) _reload(silent: true);
    });
  }

  Future<void> _initializePreferences() async {
    SharedPreferences? prefs;
    try {
      final pendingWrite = _sortWrite;
      if (pendingWrite != null) await pendingWrite;
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      debugPrint('Dokumenteinstellungen konnten nicht geladen werden.');
    }
    if (!mounted) return;
    setState(() {
      _aiMode = prefs?.get('searchMode') != 'keywords';
      _grid = (prefs?.get('view') ?? (isDesktop ? 'grid' : 'list')) == 'grid';
      _sortChoice = SortOrder.values.asNameMap()[prefs?.get(_sortPreference)];
      _query = _withSelectedSort(_query);
      _preferencesLoaded = true;
    });
    unawaited(_reload());
    unawaited(_loadFacets());
  }

  @override
  void dispose() {
    _externalQuery.removeListener(_onExternal);
    _sub?.cancel();
    _poll?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  void _onExternal() {
    final query = _externalQuery.value;
    if (query == null) return;
    _externalQuery.value = null;
    _search.clear();
    _debounce?.cancel();
    _setQuery(query);
  }

  DocumentQuery _withSelectedSort(DocumentQuery query) {
    final sort = switch (_sortChoice) {
      null when query.q.isEmpty => SortOrder.date,
      SortOrder.relevance when query.q.isEmpty => SortOrder.newest,
      final choice => choice,
    };
    return query.copyWith(sort: sort, clearSort: sort == null);
  }

  void _selectSort(SortOrder order) {
    _sortChoice = order;
    _setQuery(_query);
    // Schnelle Auswahlen in derselben Reihenfolge schreiben, auch wenn die Liste neu geöffnet wird.
    final write = (_sortWrite ?? Future<void>.value()).then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (await prefs.setString(_sortPreference, order.name)) return;
      } catch (_) {}
      debugPrint('Die Sortierung der Dokumentliste konnte nicht gespeichert werden.');
    });
    _sortWrite = write;
    unawaited(write.whenComplete(() {
      if (identical(_sortWrite, write)) _sortWrite = null;
    }));
  }

  void _setQuery(DocumentQuery nextQuery) {
    final query = _withSelectedSort(nextQuery);
    _uploadArea = query.area;
    setState(() {
      if (_query.sort != query.sort) {
        _items.clear();
        _total = 0;
        _page = 0;
        _hasMore = false;
      }
      _query = query;
    });
    _reload();
  }

  Future<void> _loadFacets() async {
    try {
      final facets = await api.facets();
      if (mounted) setState(() => _facets = facets);
    } catch (_) {}
  }

  /// Lädt die erste Seite neu. Im Hintergrund bleiben die bisherigen Seiten sichtbar und werden neu geladen.
  Future<void> _reload({bool silent = false}) async {
    if (!_preferencesLoaded) return;
    final generation = ++_generation;
    final pageCount = silent && !_loading ? _page + 1 + (_loadingMore ? 1 : 0) : 1;
    if (!silent || _loadingMore) {
      setState(() {
        _loadingMore = false;
        if (!silent) {
          _loading = true;
          _error = null;
        }
      });
    }

    final request = _reloadPages(_query, generation, pageCount, silent: silent);
    _reloadRequest = request;
    try {
      await request;
    } finally {
      if (identical(_reloadRequest, request)) _reloadRequest = null;
    }
  }

  Future<void> _reloadPages(DocumentQuery query, int generation, int pageCount, {required bool silent}) async {
    try {
      // Ganze 30er-Seiten bündeln, damit der nächste Abruf am gleichen Seitenübergang beginnt.
      final pagesPerBatch = pageCount.clamp(1, maxPageSize ~/ _pageSize);
      final items = <String, Doc>{};
      var pagesLoaded = 0;
      late PageResult<Doc> result;
      do {
        final batchPages = pageCount - pagesLoaded >= pagesPerBatch ? pagesPerBatch : 1;
        result = await api.documents(query, pagesLoaded ~/ batchPages, batchPages * _pageSize);
        if (!mounted || generation != _generation) return;
        for (final doc in result.items) {
          items.putIfAbsent(doc.id, () => doc);
        }
        pagesLoaded += batchPages;
      } while (result.hasMore && pagesLoaded < pageCount);

      setState(() {
        _items
          ..clear()
          ..addAll(items.values);
        _total = result.total;
        _page = pagesLoaded - 1;
        _hasMore = result.hasMore;
        _loading = false;
        _error = null;
      });
      if (silent) unawaited(_loadFacets());
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        if (!silent || _items.isEmpty) _error = e;
      });
    }
  }

  Future<void> _loadMore() async {
    if (!_hasMore || _loadingMore || _loading) return;
    setState(() => _loadingMore = true);
    final generation = _generation;
    try {
      final pending = _reloadRequest;
      if (pending != null) await pending;
      if (!mounted || generation != _generation || !_hasMore) return;
      final result = await api.documents(_query, _page + 1, _pageSize);
      if (!mounted || generation != _generation) return;
      // Kommen währenddessen neue Dokumente hinzu, verschieben sich die Seiten – jedes nur einmal zeigen.
      final seen = _items.map((d) => d.id).toSet();
      setState(() {
        _items.addAll(result.items.where((d) => seen.add(d.id)));
        _page = result.page;
        _total = result.total;
        _hasMore = result.hasMore;
      });
    } catch (e) {
      if (mounted && generation == _generation) showError(context, e);
    } finally {
      if (mounted && generation == _generation) setState(() => _loadingMore = false);
    }
  }

  bool get _aiActive => session.aiEnabled && _aiMode;

  void _setSearchText(String text) => _setQuery(_query.copyWith(q: text, clearAi: true));

  void _onSearchChanged(String value) {
    setState(() {});
    if (_aiActive) return; // die KI-Suche fragt erst beim Absenden
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      final text = value.trim();
      if (text != _query.q) _setSearchText(text);
    });
  }

  Future<void> _onSearchSubmitted(String value) async {
    final text = value.trim();
    _debounce?.cancel();
    if (!_aiActive || text.isEmpty) {
      _setSearchText(text);
      return;
    }
    setState(() => _asking = true);
    try {
      final result = await api.askSearch(text);
      if (!mounted) return;
      _setQuery(DocumentQuery(
        q: result.text,
        category: result.category ?? '',
        correspondent: result.correspondent ?? '',
        tags: result.tags,
        from: result.from ?? '',
        to: result.to ?? '',
        aiQuestion: result.question,
      ));
    } catch (e) {
      if (!mounted) return;
      showMessage(context, '${errorMessage(e)} ${t('shell.search.askFailed')}', error: true);
      _setQuery(DocumentQuery(q: text));
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  Future<void> _toggleMode() async {
    final next = !_aiMode;
    _debounce?.cancel();
    setState(() {
      _aiMode = next;
      _search.clear();
    });
    if (_query.q.isNotEmpty || _query.aiQuestion != null) _setSearchText('');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('searchMode', next ? 'ai' : 'keywords');
  }

  Future<void> _toggleView() async {
    setState(() => _grid = !_grid);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('view', _grid ? 'grid' : 'list');
  }

  Future<void> _export() async {
    try {
      final prepared = await api.prepareExport(_query);
      if (!mounted) return;
      showMessage(context, t('documents.export.started', {'count': prepared.count}),
          description: t('documents.export.contents'));
      final file = await api.download(api.exportPath(prepared.token), 'aidocuments-export.zip');
      if (!mounted) return;
      await deliverFile(context, file, name: 'aidocuments-export.zip', mimeType: 'application/zip');
    } catch (e) {
      if (mounted) showMessage(context, t('documents.export.failed'), error: true, description: errorMessage(e));
    }
  }

  void _open(Doc doc) {
    final compare = _query.duplicates && doc.duplicateOf != null;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => compare ? DuplicateScreen(id: doc.id) : DocumentScreen(id: doc.id, initial: doc)),
    );
  }

  void _toggleTag(String tag) {
    final tags = [..._query.tags];
    tags.contains(tag) ? tags.remove(tag) : tags.add(tag);
    _setQuery(_query.copyWith(tags: tags));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final system = s.system;
    final searching = _query.q.isNotEmpty;
    final wide = context.isWide;
    final list = RefreshIndicator(
      onRefresh: () async {
        await Future.wait([_reload(silent: true), _loadFacets(), session.refreshSystem()]);
      },
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: _searchBar(context)),
          SliverToBoxAdapter(child: _notices(context, system)),
          SliverToBoxAdapter(child: _toolbar(context, system, searching)),
          if (_query.activeCount > 0) SliverToBoxAdapter(child: _activeFilters(context)),
          ..._content(context, system, searching),
          SliverToBoxAdapter(
            child: Padding(
              // unter der Liste Platz für den schwebenden Knopf, wo es ihn gibt
              padding: EdgeInsets.only(bottom: wide ? 24 : 96, top: 8),
              child: _loadingMore ? const Center(child: CircularProgressIndicator()) : null,
            ),
          ),
        ],
      ),
    );
    return Scaffold(
      // in breiten Fenstern steht „Hochladen“ neben der Suche
      floatingActionButton: wide
          ? null
          : FloatingActionButton.extended(
              onPressed: () => showAddMenu(context, area: _query.area),
              icon: const Icon(Icons.add),
              label: Text(t('shell.upload')),
            ),
      body: SafeArea(
        bottom: false,
        child: context.isTwoPane
            ? Row(children: [
                SizedBox(width: _filterPaneWidth, child: _filterPane(context, system)),
                const VerticalDivider(width: 1),
                Expanded(child: list),
              ])
            : list,
      ),
    );
  }

  /// Die Filter als Spalte neben der Liste – jede Auswahl gilt sofort.
  Widget _filterPane(BuildContext context, SystemInfo? system) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 8, 0),
          child: SizedBox(
            height: 48,
            child: Row(children: [
              Expanded(
                child: Text(t('documents.filters.title'),
                    style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              ),
              if (_query.activeCount > 0)
                TextButton(onPressed: () => _setQuery(_query.cleared()), child: Text(t('documents.filters.removeAll'))),
            ]),
          ),
        ),
        Expanded(
          child: _FilterPanel(query: _query, facets: _facets, system: system, compact: true, onChanged: _setQuery),
        ),
      ]);

  Widget _searchBar(BuildContext context) {
    final aiAvailable = session.aiEnabled;
    final wide = context.isWide;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Row(children: [
        // in breiten Fenstern steht das Logo in der Leiste links
        if (!wide) ...[const Logo(size: 30), const SizedBox(width: 10)],
        Expanded(
          child: TextField(
            controller: _search,
            focusNode: _searchFocus,
            textInputAction: TextInputAction.search,
            onChanged: _onSearchChanged,
            onSubmitted: _onSearchSubmitted,
            decoration: InputDecoration(
              hintText: _aiActive ? t('app.search.placeholderAi') : t('app.search.placeholder'),
              filled: true,
              fillColor: context.colors.surfaceContainerHighest.withValues(alpha: 0.6),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              prefixIcon: aiAvailable
                  ? IconButton(
                      tooltip: t('shell.search.labelAi'),
                      onPressed: _toggleMode,
                      icon: _asking
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Icon(_aiActive ? Icons.auto_awesome : Icons.search,
                              color: _aiActive ? context.colors.primary : null),
                    )
                  : const Icon(Icons.search),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: t('shell.search.clear'),
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _debounce?.cancel();
                        _search.clear();
                        _setSearchText('');
                      },
                    ),
            ),
          ),
        ),
        if (wide) ...[
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: () => showAddMenu(context, area: _query.area),
            icon: const Icon(Icons.add, size: 20),
            label: Text(t('shell.upload')),
          ),
        ],
      ]),
    );
  }

  Widget _notices(BuildContext context, SystemInfo? system) {
    final notices = <Widget>[
      if (system != null && !system.aiEnabled)
        Notice('${t('documents.aiNotice.text')}${system.builtinOcr ? ' ${t('documents.aiNotice.builtinOcr')}' : ''}',
            tone: Tone.warn),
      if (system != null && system.license.state != 'FREE' && system.license.state != 'LICENSED' && system.license.state != 'UNSET')
        Notice(t('license.missingUser'), tone: Tone.warn),
      if (_query.aiQuestion != null)
        Notice(t('documents.aiSearch.notice', {'question': _query.aiQuestion}), icon: Icons.auto_awesome),
    ];
    if (notices.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(children: [for (final n in notices) Padding(padding: const EdgeInsets.only(bottom: 8), child: n)]),
    );
  }

  Widget _toolbar(BuildContext context, SystemInfo? system, bool searching) {
    final inProgress = system?.processing ?? 0;
    final remaining = system?.estimatedSecondsRemaining;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 4),
      child: Row(children: [
        Expanded(
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
            Text(
              searching
                  ? t('documents.searchResults', {'count': _total, 'query': _query.q})
                  : t('common.documentCount', {'count': _total}),
              style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
            if (inProgress > 0)
              Pill(
                [
                  t('documents.progress.inProgress', {'documents': inProgress}),
                  if (remaining != null) formatRemaining(remaining),
                ].join(' · '),
                tone: Tone.brand,
                spinning: true,
              ),
            if (_loading && _items.isNotEmpty)
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          ]),
        ),
        if (!context.isTwoPane)
          IconButton(
            tooltip: t('documents.filters.title'),
            onPressed: () => _openFilters(context, system),
            icon: Badge(
              isLabelVisible: _query.activeCount > 0,
              label: Text('${_query.activeCount}'),
              child: const Icon(Icons.tune),
            ),
          ),
        PopupMenuButton<SortOrder>(
          tooltip: t('documents.sort.label'),
          icon: const Icon(Icons.sort),
          enabled: _preferencesLoaded,
          onSelected: _selectSort,
          itemBuilder: (_) => [
            if (searching) _sortItem(SortOrder.relevance, t('documents.sort.relevance')),
            _sortItem(SortOrder.newest, t('documents.sort.newest')),
            _sortItem(SortOrder.date, t('documents.sort.date')),
          ],
        ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert),
          onSelected: (value) {
            if (value == 'view') _toggleView();
            if (value == 'export') _export();
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'view',
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(_grid ? Icons.view_list_outlined : Icons.grid_view),
                title: Text(_grid ? t('documents.view.list') : t('documents.view.grid')),
              ),
            ),
            PopupMenuItem(
              value: 'export',
              enabled: _total > 0,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.archive_outlined),
                title: Text(t('documents.export.label', {'count': _total})),
              ),
            ),
          ],
        ),
      ]),
    );
  }

  PopupMenuItem<SortOrder> _sortItem(SortOrder order, String label) => PopupMenuItem(
        value: order,
        child: Row(children: [
          SizedBox(width: 28, child: _query.sort == order ? const Icon(Icons.check, size: 18) : null),
          Text(label),
        ]),
      );

  Widget _activeFilters(BuildContext context) {
    Widget chip(String label, VoidCallback onRemove) => InputChip(
          label: Text(label),
          onDeleted: onRemove,
          visualDensity: VisualDensity.compact,
          backgroundColor: context.tones.brandSoft,
          labelStyle: TextStyle(color: context.tones.brandInk, fontWeight: FontWeight.w500),
          side: BorderSide.none,
        );
    final q = _query;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (q.area.isNotEmpty) chip(session.areaNameById(q.area), () => _setQuery(q.copyWith(area: ''))),
        if (q.category.isNotEmpty) chip(documentTypeLabel(q.category), () => _setQuery(q.copyWith(category: ''))),
        if (q.correspondent.isNotEmpty) chip(q.correspondent, () => _setQuery(q.copyWith(correspondent: ''))),
        for (final tag in q.tags) chip('# $tag', () => _toggleTag(tag)),
        if (q.status == 'FAILED') chip(t('documents.filters.failed'), () => _setQuery(q.copyWith(status: ''))),
        if (q.duplicates) chip(t('documents.filters.duplicates'), () => _setQuery(q.copyWith(duplicates: false))),
        if (q.retentionExpired)
          chip(t('documents.filters.retentionExpired'), () => _setQuery(q.copyWith(retentionExpired: false))),
        if (q.from.isNotEmpty)
          chip(t('documents.filters.activeFrom', {'date': formatDate(q.from)}), () => _setQuery(q.copyWith(from: ''))),
        if (q.to.isNotEmpty)
          chip(t('documents.filters.activeTo', {'date': formatDate(q.to)}), () => _setQuery(q.copyWith(to: ''))),
        TextButton(onPressed: () => _setQuery(q.cleared()), child: Text(t('documents.filters.removeAll'))),
      ]),
    );
  }

  List<Widget> _content(BuildContext context, SystemInfo? system, bool searching) {
    if (_error != null && _items.isEmpty) {
      return [SliverToBoxAdapter(child: ErrorView(_error, onRetry: _reload))];
    }
    if (_loading && _items.isEmpty) {
      return [const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())))];
    }
    if (_items.isEmpty) {
      final libraryEmpty = system?.documents == 0 && !searching && _query.activeCount == 0;
      return [
        SliverToBoxAdapter(
          child: libraryEmpty
              ? EmptyState(
                  icon: Icons.folder_open_outlined,
                  title: t('documents.empty.libraryTitle'),
                  text: t(isDesktop ? 'app.desktop.libraryHint' : 'app.empty.libraryHint'))
              : EmptyState(
                  icon: Icons.search_off,
                  title: t('documents.empty.noResultsTitle'),
                  text: searching ? t('documents.empty.noResultsSearch') : t('documents.empty.noResultsFilters'),
                  action: _query.activeCount > 0
                      ? OutlinedButton(onPressed: () => _setQuery(_query.cleared()), child: Text(t('documents.filters.clear')))
                      : null,
                ),
        ),
      ];
    }
    if (_grid) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 240,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.66,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final doc = _items[index];
                return _DocumentCard(
                  doc: doc,
                  metadata: metaLine(doc, sort: _query.sort),
                  onTap: () => _open(doc),
                );
              },
              childCount: _items.length,
            ),
          ),
        ),
      ];
    }
    return [
      SliverList.separated(
        itemCount: _items.length,
        separatorBuilder: (_, _) => const Divider(height: 1, indent: 84),
        itemBuilder: (context, index) {
          final doc = _items[index];
          return _DocumentRow(
            doc: doc,
            metadata: metaLine(doc, sort: _query.sort),
            activeTags: _query.tags,
            onTap: () => _open(doc),
            onTag: _toggleTag,
          );
        },
      ),
    ];
  }

  Future<void> _openFilters(BuildContext context, SystemInfo? system) async {
    final result = await showModalBottomSheet<DocumentQuery>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _FilterSheet(query: _query, facets: _facets, system: system),
    );
    if (result != null) _setQuery(result);
  }
}

class _DocumentRow extends StatelessWidget {
  const _DocumentRow({
    required this.doc,
    required this.metadata,
    required this.activeTags,
    required this.onTap,
    required this.onTag,
  });
  final Doc doc;
  final String metadata;
  final List<String> activeTags;
  final VoidCallback onTap;
  final ValueChanged<String> onTag;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: context.colors.onSurfaceVariant, fontSize: 13);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              width: 56,
              height: 74,
              decoration: BoxDecoration(border: Border.all(color: context.colors.outlineVariant)),
              child: Opacity(opacity: doc.busy ? 0.5 : 1, child: DocThumbnail(doc)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(doc.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              const SizedBox(height: 3),
              Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (doc.category != null) Pill(documentTypeLabel(doc.category!)),
                StatusPill(doc),
                if (metadata.isNotEmpty) Text(metadata, style: muted),
              ]),
              if (doc.snippet != null || doc.summary != null) ...[
                const SizedBox(height: 4),
                doc.snippet != null
                    ? Snippet(doc.snippet!, maxLines: 2, style: muted)
                    : Text(doc.summary!, maxLines: 2, overflow: TextOverflow.ellipsis, style: muted),
              ],
              if (doc.tags.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(spacing: 4, runSpacing: 4, children: [
                  for (final tag in doc.tags.take(5)) TagChip(tag, active: activeTags.contains(tag), onTap: () => onTag(tag)),
                ]),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({required this.doc, required this.metadata, required this.onTap});
  final Doc doc;
  final String metadata;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Stack(fit: StackFit.expand, children: [
                Opacity(opacity: doc.busy ? 0.5 : 1, child: DocThumbnail(doc)),
                Positioned(
                  left: 6,
                  right: 6,
                  top: 6,
                  child: Row(children: [
                    if (doc.category != null) Flexible(child: Pill(documentTypeLabel(doc.category!))),
                    const Spacer(),
                    StatusPill(doc),
                  ]),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(doc.title,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                if (metadata.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(metadata,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant)),
                ],
              ]),
            ),
          ]),
        ),
      );
}

/// So oft muss ein Schlagwort vorkommen, damit es in der Übersicht der Filter erscheint.
const _minTagCount = 3;

/// Die Filter als Blatt von unten: erst „Anwenden“ übernimmt die Auswahl.
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.query, required this.facets, required this.system});
  final DocumentQuery query;
  final Facets? facets;
  final SystemInfo? system;
  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late DocumentQuery _q = widget.query;

  @override
  Widget build(BuildContext context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        maxChildSize: 0.95,
        builder: (context, controller) => Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 0),
            child: Row(children: [
              Expanded(child: Text(t('documents.filters.title'), style: context.text.titleLarge)),
              TextButton(onPressed: () => setState(() => _q = _q.cleared()), child: Text(t('documents.filters.removeAll'))),
            ]),
          ),
          Expanded(
            child: _FilterPanel(
              query: _q,
              facets: widget.facets,
              system: widget.system,
              controller: controller,
              onChanged: (q) => setState(() => _q = q),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, _q),
                  child: Text(t('documents.filters.apply')),
                ),
              ),
            ),
          ),
        ]),
      );
}

/// Die Filter selbst: Bereich, Art, Schlagworte, Korrespondent, Datum, Status. Meldet jede Änderung.
class _FilterPanel extends StatefulWidget {
  const _FilterPanel({
    required this.query,
    required this.facets,
    required this.system,
    required this.onChanged,
    this.controller,
    this.compact = false,
  });
  final DocumentQuery query;
  final Facets? facets;
  final SystemInfo? system;
  final ValueChanged<DocumentQuery> onChanged;
  final ScrollController? controller;

  /// Schmale Spalte: die beiden Datumsfelder untereinander.
  final bool compact;
  @override
  State<_FilterPanel> createState() => _FilterPanelState();
}

class _FilterPanelState extends State<_FilterPanel> {
  DocumentQuery get _q => widget.query;
  void _set(DocumentQuery query) => widget.onChanged(query);
  bool _allTags = false;
  bool _allCorrespondents = false;

  Widget _section(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(title.toUpperCase(),
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: context.colors.onSurfaceVariant)),
          ),
          const SizedBox(height: 4),
          ...children,
        ]),
      );

  Widget _facet(String label, int count, bool active, VoidCallback onTap) => ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        selected: active,
        selectedTileColor: context.tones.brandSoft,
        title: Text(label, overflow: TextOverflow.ellipsis),
        trailing: Text('$count'),
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) {
    final facets = widget.facets;
    final areas = session.areas;
    final system = widget.system;
    final frequentTags =
        facets?.tags.where((f) => f.count >= _minTagCount || _q.tags.contains(f.name)).toList() ?? const <FacetCount>[];
    final tags = _allTags ? frequentTags : frequentTags.take(18).toList();
    final correspondents = facets == null
        ? const <FacetCount>[]
        : (_allCorrespondents ? facets.correspondents : facets.correspondents.take(7).toList());
    final from = DateField(
      label: t('documents.filters.dateFrom'),
      value: _q.from,
      onChanged: (v) => _set(_q.copyWith(from: v ?? '')),
    );
    final to = DateField(
      label: t('documents.filters.dateTo'),
      value: _q.to,
      onChanged: (v) => _set(_q.copyWith(to: v ?? '')),
    );
    return ListView(controller: widget.controller, children: [
      if (facets == null)
        const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
      else if (facets.categories.isEmpty && facets.tags.isEmpty && facets.correspondents.isEmpty)
        Padding(padding: const EdgeInsets.all(20), child: Notice(t('documents.filters.hint'), icon: Icons.auto_awesome)),
      if (areas.length > 1)
        _section(t('areas.label'), [
          for (final area in areas)
            _facet(session.areaName(area), area.documentCount, _q.area == area.id,
                () => _set(_q.copyWith(area: _q.area == area.id ? '' : area.id))),
        ]),
      if (facets != null && facets.categories.isNotEmpty)
        _section(t('document.fields.category'), [
          for (final f in facets.categories)
            _facet(documentTypeLabel(f.name), f.count, _q.category == f.name,
                () => _set(_q.copyWith(category: _q.category == f.name ? '' : f.name))),
        ]),
      if (frequentTags.isNotEmpty)
        _section(t('document.fields.tags'), [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final f in tags)
                TagChip(f.name, count: f.count, active: _q.tags.contains(f.name), onTap: () {
                  final next = [..._q.tags];
                  next.contains(f.name) ? next.remove(f.name) : next.add(f.name);
                  _set(_q.copyWith(tags: next));
                }),
            ]),
          ),
          if (frequentTags.length > 18)
            TextButton(
              onPressed: () => setState(() => _allTags = !_allTags),
              child: Text(_allTags ? t('documents.filters.showLess') : t('documents.filters.showAll')),
            ),
        ]),
      if (correspondents.isNotEmpty)
        _section(t('document.fields.correspondent'), [
          for (final f in correspondents)
            _facet(f.name, f.count, _q.correspondent == f.name,
                () => _set(_q.copyWith(correspondent: _q.correspondent == f.name ? '' : f.name))),
          if (facets!.correspondents.length > 7)
            TextButton(
              onPressed: () => setState(() => _allCorrespondents = !_allCorrespondents),
              child: Text(_allCorrespondents ? t('documents.filters.showLess') : t('documents.filters.showAll')),
            ),
        ]),
      _section(t('document.fields.documentDate'), [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: widget.compact
              ? Column(children: [from, const SizedBox(height: 10), to])
              : Row(children: [Expanded(child: from), const SizedBox(width: 10), Expanded(child: to)]),
        ),
      ]),
      if (system != null &&
          (system.failed > 0 || system.duplicates > 0 || system.retentionExpired > 0 || _q.retentionExpired))
        _section(t('documents.filters.status'), [
          if (system.failed > 0)
            _facet(t('documents.filters.failed'), system.failed, _q.status == 'FAILED',
                () => _set(_q.copyWith(status: _q.status == 'FAILED' ? '' : 'FAILED'))),
          if (system.duplicates > 0)
            _facet(t('documents.filters.duplicates'), system.duplicates, _q.duplicates,
                () => _set(_q.copyWith(duplicates: !_q.duplicates))),
          if (system.retentionExpired > 0 || _q.retentionExpired)
            _facet(t('documents.filters.retentionExpired'), system.retentionExpired, _q.retentionExpired,
                () => _set(_q.copyWith(retentionExpired: !_q.retentionExpired))),
        ]),
      const SizedBox(height: 16),
    ]);
  }
}
