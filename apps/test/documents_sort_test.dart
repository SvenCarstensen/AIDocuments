import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidocuments/core/api.dart';
import 'package:aidocuments/core/format.dart';
import 'package:aidocuments/core/i18n.dart';
import 'package:aidocuments/core/models.dart';
import 'package:aidocuments/core/session.dart';
import 'package:aidocuments/screens/documents_screen.dart';
import 'package:aidocuments/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _fixtureOrigin = 'https://documents.fixture.invalid';
const _fixtureCorrespondent = 'Example Office';

String _title(int index) => 'Document ${index.toString().padLeft(3, '0')}';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await I18n.instance.init();
  });

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp(
      'aidocs-sort-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => directory.path,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
    await api.configure(_fixtureOrigin);
    await api.clearCookies();
  });

  for (final (view, label) in [
    ('list', 'Listenansicht'),
    ('grid', 'Rasteransicht'),
  ]) {
    testWidgets('Sortiert die $label und zeigt echte Dokumentdaten', (
      tester,
    ) async {
      final fixture = _DocumentsFixture(3);
      _setDocumentPreferences(view, sort: 'newest');
      await HttpOverrides.runZoned(() async {
        await _showDocuments(tester);
        await _expectSelectedSort(tester, 'Newest first');
        final dated = fixture.documents.first;
        final addedDate = formatDate(dated['createdAt'] as String);
        final documentDate = formatDate(dated['documentDate'] as String);
        final undated = fixture.documents.last;
        final receivedDate = formatDate(undated['createdAt'] as String);
        expect(find.text(addedDate), findsOneWidget);
        expect(find.text(documentDate), findsNothing);
        expect(
          find.text('$_fixtureCorrespondent · $receivedDate'),
          findsOneWidget,
        );

        await _chooseSort(tester, 'By document date');

        expect(fixture.requests, [
          (sort: 'newest', page: 0, size: 30),
          (sort: 'date', page: 0, size: 30),
        ]);
        expect(
          find.text('$_fixtureCorrespondent · $receivedDate'),
          findsNothing,
        );
        expect(find.text(_fixtureCorrespondent), findsOneWidget);
        expect(find.text(addedDate), findsNothing);
        expect(find.text(documentDate), findsOneWidget);

        final first = tester.getTopLeft(find.text(_title(1)));
        final second = tester.getTopLeft(find.text(_title(2)));
        final last = tester.getTopLeft(find.text(_title(3)));
        if (view == 'grid') {
          expect(first.dx, lessThan(second.dx));
          expect(second.dx, lessThan(last.dx));
        } else {
          expect(first.dy, lessThan(second.dy));
          expect(second.dy, lessThan(last.dy));
        }

        final requestsBeforeSearch = fixture.requests.length;
        await _searchDocuments(tester);
        expect(fixture.requests.skip(requestsBeforeSearch), [
          (sort: 'date', page: 0, size: 30),
        ]);
        expect(
          find.text('$_fixtureCorrespondent · $receivedDate'),
          findsNothing,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }, createHttpClient: (_) => fixture);
    });
  }

  testWidgets(
    'Behält das ausdrücklich gewählte Dokumentdatum nach dem Neustart und in der Suche',
    (tester) async {
      final fixture = _DocumentsFixture(3);
      _setDocumentPreferences('list');
      await HttpOverrides.runZoned(() async {
        await _showDocuments(tester);
        expect(fixture.requests, [(sort: 'date', page: 0, size: 30)]);
        await _chooseSort(tester, 'By document date');

        final requestsBeforeRestart = fixture.requests.length;
        await _restartDocuments(tester);
        await _expectSelectedSort(tester, 'By document date');
        await _searchDocuments(tester);
        expect(fixture.requests.skip(requestsBeforeRestart), [
          (sort: 'date', page: 0, size: 30),
          (sort: 'date', page: 0, size: 30),
        ]);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('documents.sort'), 'date');
        await tester.pumpWidget(const SizedBox.shrink());
      }, createHttpClient: (_) => fixture);
    },
  );

  for (final (sort, label) in [
    ('newest', 'Newest first'),
    ('relevance', 'Best matches'),
  ]) {
    testWidgets('Merkt sich nach dem Wechsel auf „$label“ die Auswahl', (
      tester,
    ) async {
      final fixture = _DocumentsFixture(3);
      _setDocumentPreferences('list', sort: 'date');
      await HttpOverrides.runZoned(() async {
        await _showDocuments(tester);
        await _searchDocuments(tester);
        await _chooseSort(tester, label);
        expect(fixture.requests, [
          (sort: 'date', page: 0, size: 30),
          (sort: 'date', page: 0, size: 30),
          (sort: sort, page: 0, size: 30),
        ]);

        final requestsBeforeRestart = fixture.requests.length;
        await _restartDocuments(tester);
        await _searchDocuments(tester);

        expect(fixture.requests.skip(requestsBeforeRestart), [
          (sort: 'newest', page: 0, size: 30),
          (sort: sort, page: 0, size: 30),
        ]);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('documents.sort'), sort);
        await tester.pumpWidget(const SizedBox.shrink());
      }, createHttpClient: (_) => fixture);
    });
  }

  for (final (storedSort, label) in [
    (null, 'gespeicherte'),
    ('unsupported', 'gültige'),
  ]) {
    testWidgets(
      'Sortiert ohne $label Auswahl nach Dokumentdatum und in der Suche nach Relevanz',
      (tester) async {
        final fixture = _DocumentsFixture(3);
        _setDocumentPreferences('list', sort: storedSort);
        await HttpOverrides.runZoned(() async {
          await _showDocuments(tester);
          expect(fixture.requests, [(sort: 'date', page: 0, size: 30)]);
          await _expectSelectedSort(tester, 'By document date');

          await _searchDocuments(tester);
          await _expectSelectedSort(tester, 'Best matches');
          await tester.tap(find.byTooltip(t('shell.search.clear')));
          await tester.pumpAndSettle();
          await _expectSelectedSort(tester, 'By document date');

          expect(fixture.requests, [
            (sort: 'date', page: 0, size: 30),
            (sort: 'relevance', page: 0, size: 30),
            (sort: 'date', page: 0, size: 30),
          ]);
          await tester.pumpWidget(const SizedBox.shrink());
        }, createHttpClient: (_) => fixture);
      },
    );
  }

  testWidgets(
    'Stille Aktualisierung lässt jenseits von 100 Dokumenten keine Seite aus',
    (tester) async {
      final fixture = _DocumentsFixture(123);
      _setDocumentPreferences('list');
      await HttpOverrides.runZoned(() async {
        await _showDocuments(tester);
        expect(fixture.requests, [(sort: 'date', page: 0, size: 30)]);

        final scrollable = find.ancestor(
          of: find.byType(SliverList),
          matching: find.byType(Scrollable),
        );
        Future<void> scrollToDocument(int index) async {
          final document = find.text(_title(index));
          await tester.scrollUntilVisible(
            document,
            400,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          expect(document, findsOneWidget);
        }

        await scrollToDocument(97);
        expect(fixture.requests.last, (sort: 'date', page: 3, size: 30));
        final requestsBeforeRefresh = fixture.requests.length;

        // Nach 30 Sekunden lädt die Liste ohne Benutzereingriff neu.
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        final refreshed = fixture.requests.skip(requestsBeforeRefresh);
        expect(refreshed.map((request) => request.sort), everyElement('date'));
        final refreshedIndices = refreshed.expand((request) {
          final size = request.size.clamp(1, 100);
          return Iterable.generate(
            size,
            (offset) => request.page * size + offset + 1,
          );
        }).toSet();
        expect(
          refreshedIndices,
          containsAll(Iterable.generate(120, (index) => index + 1)),
        );

        // Der bisherige Reload hatte hier die Dokumente 101 bis 120 verloren.
        await scrollToDocument(101);
        await scrollToDocument(120);
        expect(fixture.requests.last, (sort: 'date', page: 4, size: 30));
        await scrollToDocument(123);
        expect(find.text(_fixtureCorrespondent), findsOneWidget);
        final receivedDate = formatDate(
          fixture.documents.last['createdAt'] as String,
        );
        expect(
          find.text('$_fixtureCorrespondent · $receivedDate'),
          findsNothing,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }, createHttpClient: (_) => fixture);
    },
  );
}

void _setDocumentPreferences(String view, {String? sort}) {
  SharedPreferences.setMockInitialValues({
    'view': view,
    'searchMode': 'keywords',
    'documents.sort': ?sort,
  });
}

Future<void> _showDocuments(WidgetTester tester) async {
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: session,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: const DocumentsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _restartDocuments(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  // Der simulierte Neustart lädt den Cache aus demselben Speicher neu.
  SharedPreferences.resetStatic();
  await _showDocuments(tester);
}

Future<void> _searchDocuments(WidgetTester tester) async {
  await tester.enterText(find.byType(EditableText), 'Document');
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

Future<void> _openSortMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip(t('documents.sort.label')));
  await tester.pumpAndSettle();
}

Future<void> _expectSelectedSort(WidgetTester tester, String label) async {
  await _openSortMenu(tester);
  final option = find.ancestor(
    of: find.text(label),
    matching: find.byType(PopupMenuItem<SortOrder>),
  );
  final check = find.byIcon(Icons.check);
  expect(find.descendant(of: option, matching: check), findsOneWidget);
  expect(check, findsOneWidget);
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

Future<void> _chooseSort(WidgetTester tester, String label) async {
  await _openSortMenu(tester);
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

class _DocumentsFixture extends Fake implements HttpClient {
  _DocumentsFixture(int count)
    : documents = [
        for (var index = 1; index <= count; index++)
          {
            'id': 'doc-$index',
            'title': _title(index),
            'createdAt': DateTime.utc(2025, 1, index, 12).toIso8601String(),
            if (index < count)
              'documentDate': isoDate(DateTime(2024, 1, count - index)),
            if (index == count) 'correspondent': _fixtureCorrespondent,
          },
      ];

  final List<Json> documents;
  final requests = <({String sort, int page, int size})>[];

  @override
  Duration idleTimeout = Duration.zero;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    expect(method, 'GET');
    expect(url.origin, _fixtureOrigin);
    if (url.path == '/api/documents/facets') return _JsonRequest({});

    expect(url.path, '/api/documents');
    final params = url.queryParameters;
    final page = int.parse(params['page']!);
    final requestedSize = int.parse(params['size']!);
    final sort = params['sort']!;
    requests.add((sort: sort, page: page, size: requestedSize));

    final size = requestedSize.clamp(1, 100);
    final ordered = sort == 'date' ? documents : documents.reversed;
    return _JsonRequest({
      'items': ordered.skip(page * size).take(size).toList(),
      'total': documents.length,
      'page': page,
      'size': size,
    });
  }
}

class _JsonRequest extends Fake implements HttpClientRequest {
  _JsonRequest(this.body);

  final Json body;

  @override
  final HttpHeaders headers = _JsonHeaders();
  @override
  bool followRedirects = false;
  @override
  int maxRedirects = 0;
  @override
  bool persistentConnection = false;
  @override
  Future<HttpClientResponse> close() async => _JsonResponse(body);
}

class _JsonResponse extends Stream<List<int>> implements HttpClientResponse {
  _JsonResponse(Json body) : _body = utf8.encode(jsonEncode(body));

  final List<int> _body;

  @override
  final HttpHeaders headers = _JsonHeaders();
  @override
  int get statusCode => 200;
  @override
  String get reasonPhrase => 'OK';
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(_body).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _JsonHeaders extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void forEach(void Function(String name, List<String> values) action) {
    action(HttpHeaders.contentTypeHeader, ['application/json; charset=utf-8']);
  }
}
