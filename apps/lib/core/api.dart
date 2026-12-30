// Anbindung an den AIDocuments-Server – wie die Web-Oberfläche: Sitzungs-Cookie, CSRF-Token aus dem Cookie
// XSRF-TOKEN im Header X-XSRF-TOKEN, Fehler als Problem-JSON mit "detail", frische Bestätigung per App-Code.

import 'dart:io';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:path_provider/path_provider.dart';

import 'i18n.dart';
import 'models.dart';

class ApiError implements Exception {
  ApiError(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

/// Meldung zu einem Fehler, wie die Oberfläche sie zeigt.
String errorMessage(Object? error) {
  if (error is ApiError) return error.message;
  if (error is DioException) return t('errors.unreachable');
  if (error is SocketException) return t('errors.unreachable');
  return t('errors.unexpected');
}

/// Mehr als so viele Dokumente liefert der Server nicht in einer Antwort.
const maxPageSize = 100;

class Api {
  Api._();
  static final Api instance = Api._();

  late Dio _dio;
  PersistCookieJar? _jar;
  Uri? _base;

  /// Fragt einen frischen Code aus der Authenticator-App ab; true, sobald der Server ihn angenommen hat.
  Future<bool> Function()? confirmHandler;

  /// Die Sitzung ist abgelaufen oder beendet – zurück zur Anmeldung.
  void Function()? onExpired;

  Uri get baseUri => _base!;
  String get baseUrl => _base.toString().replaceAll(RegExp(r'/$'), '');
  bool get configured => _base != null;

  /// Richtet die Verbindung zu einem Server ein; die Cookies (Sitzung) bleiben je Server erhalten.
  Future<void> configure(String url) async {
    final base = _serverBase(url);
    final dir = await getApplicationSupportDirectory();
    final key = base.authority.replaceAll(RegExp(r'[^A-Za-z0-9]'), '_');
    final jar = PersistCookieJar(storage: FileStorage('${dir.path}/cookies/$key/'));
    _base = base;
    _jar = jar;
    _dio = Dio(BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(minutes: 5),
      sendTimeout: const Duration(minutes: 10),
      validateStatus: (_) => true,
      listFormat: ListFormat.multi,
      followRedirects: false,
    ));
    _dio.interceptors.add(CookieManager(jar));
  }

  static Uri _serverBase(String url) => Uri.parse(url.endsWith('/') ? url : '$url/');

  Future<void> clearCookies() async => _jar?.deleteAll();

  /// URL und Cookies für die Admin-Einstellungen des ausgewählten Servers.
  Future<({Uri url, List<Map<String, Object>> cookies})?> adminSettingsPage(String serverUrl) async {
    final base = _base;
    final jar = _jar;
    if (base == null || jar == null || base != _serverBase(serverUrl)) return null;
    if ((base.scheme != 'https' && base.scheme != 'http') ||
        base.host.isEmpty ||
        base.authority.contains('@') ||
        base.hasQuery ||
        base.hasFragment) {
      return null;
    }

    final url = base.resolve('settings/mailboxes');
    final cookies = <Map<String, Object>>[];
    final included = <(String, String)>{};
    for (final cookie in await jar.loadForRequest(url)) {
      if (cookie.name != 'JSESSIONID' && cookie.name != 'XSRF-TOKEN') continue;
      final path = cookie.path;
      if (path == null || !path.startsWith('/') || cookie.value.isEmpty) continue;
      final pathPrefix = path.endsWith('/') ? path : '$path/';
      if (url.path != path && !url.path.startsWith(pathPrefix)) continue;
      // CookieJar 4.x prüft Secure und Ablauf nicht gemeinsam. Für WebKit müssen beide Prüfungen gelten.
      if (cookie.secure && url.scheme != 'https') continue;
      final domain = cookie.domain;
      final stored = domain == null
          ? jar.hostCookies[url.host]
          : jar.domainCookies[domain.startsWith('.') ? domain.substring(1) : domain];
      // Nach einem Neustart enthält die Pfad-Map des CookieJar JSON-deserialisierte Maps.
      final storedCookie = stored?.cast<String, Map<String, dynamic>>()[path]?[cookie.name];
      if (storedCookie is! SerializableCookie || storedCookie.isExpired()) continue;
      if (!included.add((cookie.name, path))) continue;
      cookies.add({
        'name': cookie.name,
        'value': cookie.value,
        'path': path,
        'secure': cookie.secure,
        'httpOnly': cookie.httpOnly,
      });
    }
    if (!identical(jar, _jar)) return null;
    return (url: url, cookies: cookies);
  }

  Future<String?> _csrfToken() async {
    final cookies = await _jar!.loadForRequest(_base!);
    for (final cookie in cookies) {
      if (cookie.name == 'XSRF-TOKEN') return Uri.decodeComponent(cookie.value);
    }
    return null;
  }

  Future<Response<dynamic>> _send(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? query,
    String? contentType,
    ResponseType responseType = ResponseType.json,
    void Function(int, int)? onSendProgress,
  }) async {
    final headers = <String, dynamic>{'Accept-Language': I18n.instance.acceptLanguage};
    if (method != 'GET') {
      final token = await _csrfToken();
      if (token != null) headers['X-XSRF-TOKEN'] = token;
    }
    return _dio.request(
      path,
      data: data,
      queryParameters: query,
      onSendProgress: onSendProgress,
      options: Options(method: method, headers: headers, contentType: contentType, responseType: responseType),
    );
  }

  bool _needsConfirmation(Response<dynamic> response) =>
      response.statusCode == 403 && response.data is Map && (response.data as Map)['code'] == 'confirmationRequired';

  Future<Response<dynamic>> _request(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? query,
    String? contentType,
    ResponseType responseType = ResponseType.json,
    void Function(int, int)? onSendProgress,
  }) async {
    Future<Response<dynamic>> send() => _send(method, path,
        data: data, query: query, contentType: contentType, responseType: responseType, onSendProgress: onSendProgress);
    var response = await send();
    if (_needsConfirmation(response)) {
      // Änderungen an Konten, Postfächern und Einstellungen verlangen einen frischen Code – abfragen, einmal wiederholen
      final handler = confirmHandler;
      if (handler != null && await handler()) response = await send();
    } else if (response.statusCode == 403 && method != 'GET' && !path.startsWith('/api/auth/status')) {
      // Möglicherweise fehlte nur das CSRF-Cookie: neu holen, einmal wiederholen.
      await _send('GET', '/api/auth/status');
      response = await send();
    }
    final status = response.statusCode ?? 0;
    if (status == 401 && !path.startsWith('/api/auth/')) onExpired?.call();
    if (status < 200 || status >= 300) {
      var message = status == 403 ? t('errors.forbidden') : t('errors.server', {'status': status});
      final body = response.data;
      if (body is Map && body['detail'] is String) message = body['detail'];
      throw ApiError(status, message);
    }
    return response;
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async =>
      (await _request('GET', path, query: query)).data;
  Future<dynamic> post(String path, {Object? body, Map<String, dynamic>? query}) async =>
      (await _request('POST', path, data: body, query: query)).data;
  Future<dynamic> put(String path, {Object? body}) async => (await _request('PUT', path, data: body)).data;
  Future<dynamic> delete(String path, {Map<String, dynamic>? query}) async =>
      (await _request('DELETE', path, query: query)).data;

  /// Rohdaten (PDF, Vorschaubild) mit der Sitzung des Angemeldeten.
  Future<Uint8List> bytes(String path, {Map<String, dynamic>? query}) async {
    final response = await _request('GET', path, query: query, responseType: ResponseType.bytes);
    return Uint8List.fromList(response.data as List<int>);
  }

  /// Lädt eine Datei in den Zwischenspeicher der App (zum Anzeigen oder Weitergeben).
  Future<File> download(String path, String filename, {Map<String, dynamic>? query}) async {
    final data = await bytes(path, query: query);
    // unter macOS gibt es den Ordner erst, wenn die App ihn anlegt
    final dir = await (await getTemporaryDirectory()).create(recursive: true);
    final safe =filename.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final file = File('${dir.path}/${DateTime.now().microsecondsSinceEpoch}_$safe');
    await file.writeAsBytes(data, flush: true);
    return file;
  }

  // ---------- Anmeldung ----------

  Future<AuthStatus> authStatus() async => AuthStatus.fromJson(await get('/api/auth/status'));

  /// null = es fehlt noch der Code aus der Authenticator-App.
  Future<User?> login(String username, String password) async {
    final data = await post('/api/auth/login', body: {'username': username, 'password': password}) as Json;
    return data['twoFactorRequired'] == true ? null : User.fromJson(data);
  }

  Future<User> loginTwoFactor(String code) async =>
      User.fromJson(await post('/api/auth/login/two-factor', body: {'code': code}));
  Future<void> confirmCode(String code) => post('/api/auth/confirm', body: {'code': code});
  Future<TwoFactorStatus> twoFactorStatus() async => TwoFactorStatus.fromJson(await get('/api/auth/two-factor'));
  Future<TwoFactorSetup> twoFactorSetup() async => TwoFactorSetup.fromJson(await post('/api/auth/two-factor/setup'));
  Future<List<String>> twoFactorEnable(String password, String code) async {
    final data = await post('/api/auth/two-factor/enable', body: {'password': password, 'code': code}) as Json;
    return (data['recoveryCodes'] as List).cast<String>();
  }

  Future<void> twoFactorDisable(String password, String code) =>
      post('/api/auth/two-factor/disable', body: {'password': password, 'code': code});
  Future<void> logout() => post('/api/auth/logout');
  Future<User> updateProfile({String? email, required bool notifyNewDocuments, required bool notifyAdmin}) async =>
      User.fromJson(await put('/api/auth/profile',
          body: {'email': email, 'notifyNewDocuments': notifyNewDocuments, 'notifyAdmin': notifyAdmin}));
  Future<void> changePassword(String current, String next) =>
      post('/api/auth/password', body: {'currentPassword': current, 'newPassword': next});

  // ---------- Dokumente ----------

  Future<SystemInfo> system() async => SystemInfo.fromJson(await get('/api/system'));

  Future<PageResult<Doc>> documents(DocumentQuery query, int page, int size) async => PageResult.fromJson(
      await get('/api/documents', query: {...query.toParams(), 'page': page, 'size': size}), Doc.fromJson);

  /// Export, Schritt 1: merkt sich alle Treffer (kann eine Bestätigung per App-Code verlangen).
  Future<({String token, int count})> prepareExport(DocumentQuery query) async {
    final data = await post('/api/documents/export', query: query.toParams()) as Json;
    return (token: data['token'] as String, count: (data['count'] as num).toInt());
  }

  String exportPath(String token) => '/api/documents/export/${Uri.encodeComponent(token)}';

  Future<Facets> facets() async => Facets.fromJson(await get('/api/documents/facets'));
  Future<Doc> document(String id) async => Doc.fromJson(await get('/api/documents/$id'));
  Future<String> documentText(String id) async => ((await get('/api/documents/$id/text')) as Json)['content'] ?? '';
  Future<Doc> updateDocument(String id, DocumentUpdate update) async =>
      Doc.fromJson(await put('/api/documents/$id', body: update.toJson()));
  Future<void> deleteDocument(String id, {bool asDuplicate = false}) =>
      delete('/api/documents/$id', query: asDuplicate ? {'duplicate': 'true'} : null);
  Future<String> chat(String id, List<ChatMessage> messages) async =>
      ((await post('/api/documents/$id/chat', body: {'messages': messages.map((m) => m.toJson()).toList()})) as Json)['answer'] ??
      '';
  Future<AskResult> askSearch(String question) async =>
      AskResult.fromJson(await post('/api/documents/ask', body: {'question': question}));
  Future<PageResult<HistoryEntry>> history(int page, int size) async =>
      PageResult.fromJson(await get('/api/history', query: {'page': page, 'size': size}), HistoryEntry.fromJson);
  Future<Doc> undoHistory(String entryId) async => Doc.fromJson(await post('/api/history/$entryId/undo'));
  Future<Doc> notDuplicate(String id) async => Doc.fromJson(await post('/api/documents/$id/not-duplicate'));

  /// [area] leer = der allgemeine Bereich; [combine] fasst die Fotos zu einem Dokument mit je einer Seite zusammen.
  Future<List<UploadResult>> upload(List<File> files,
      {String area = '', bool combine = false, void Function(int, int)? onProgress}) async {
    final form = FormData();
    for (final file in files) {
      form.files.add(MapEntry('files', await MultipartFile.fromFile(file.path, filename: file.uri.pathSegments.last)));
    }
    if (area.isNotEmpty) form.fields.add(MapEntry('area', area));
    if (combine) form.fields.add(const MapEntry('combine', 'true'));
    final response = await _request('POST', '/api/documents', data: form, onSendProgress: onProgress);
    return (response.data as List).map((e) => UploadResult.fromJson(e as Json)).toList();
  }

  String filePath(String id) => '/api/documents/$id/file';
  String originalPath(String id) => '/api/documents/$id/original';
  String eInvoiceXmlPath(String id) => '/api/documents/$id/e-invoice';
  String versionPath(String id, int number) => '/api/documents/$id/versions/$number/file';
  String thumbnailPath(Doc doc) => '/api/documents/${doc.id}/thumbnail?v=${Uri.encodeComponent(doc.thumbnailStamp)}';
  String pageImagePath(String id, int page, String? stamp, {int width = 240}) =>
      '/api/documents/$id/pages/$page/image?width=$width&v=${Uri.encodeComponent(stamp ?? 'original')}';

  /// Der Link zum Weitergeben – vollständig, mit der Adresse des Servers.
  String shareLink(String token) => '$baseUrl/s/$token';

  Future<Doc> rearrangePages(String id, List<({int page, int rotate})> pages) async => Doc.fromJson(await post(
      '/api/documents/$id/pages',
      body: {'pages': pages.map((p) => {'page': p.page, 'rotate': p.rotate}).toList()}));
  Future<({Doc original, String createdId})> splitDocument(String id, int fromPage) async {
    final data = await post('/api/documents/$id/split', body: {'fromPage': fromPage}) as Json;
    return (original: Doc.fromJson(data['original']), createdId: data['createdId'] as String);
  }

  Future<Doc> mergeDocuments(String id, List<String> ids) async =>
      Doc.fromJson(await post('/api/documents/$id/merge', body: {'documentIds': ids}));
  Future<Doc> restoreOriginal(String id) async => Doc.fromJson(await post('/api/documents/$id/restore-original'));
  Future<List<DocVersion>> versions(String id) async =>
      ((await get('/api/documents/$id/versions')) as List).map((e) => DocVersion.fromJson(e)).toList();
  Future<Doc> restoreVersion(String id, int number) async =>
      Doc.fromJson(await post('/api/documents/$id/versions/$number/restore'));

  Future<List<DocShare>> shares(String id) async =>
      ((await get('/api/documents/$id/shares')) as List).map((e) => DocShare.fromJson(e)).toList();
  Future<DocShare> createShare(String id, {required String recipient, required bool canEdit, int? expiresInDays}) async =>
      DocShare.fromJson(await post('/api/documents/$id/shares',
          body: {'recipient': recipient, 'canEdit': canEdit, 'expiresInDays': expiresInDays}));
  Future<void> revokeShare(String id, String shareId) => delete('/api/documents/$id/shares/$shareId');

  // ---------- Kalender, Wiedervorlage und Verträge ----------

  Future<List<CalendarEntry>> calendar(String month) async =>
      ((await get('/api/calendar', query: {'month': month})) as List).map((e) => CalendarEntry.fromJson(e)).toList();

  Future<Json> appointmentScan(String method) async =>
      (await _request(method, '/api/settings/ai/appointments')).data as Json;

  Future<RemindersOverview> reminders({required bool mine}) async =>
      RemindersOverview.fromJson(await get('/api/reminders', query: {'mine': mine}));
  Future<int> reminderCount() async => ((await get('/api/reminders/count')) as Json)['due'] as int? ?? 0;
  Future<DocumentReminders> documentReminders(String id) async =>
      DocumentReminders.fromJson(await get('/api/documents/$id/reminders'));
  Future<Reminder> createReminder(String documentId, Json body) async =>
      Reminder.fromJson(await post('/api/documents/$documentId/reminders', body: body));
  Future<void> dismissSuggestion(String documentId, String date, String label) =>
      post('/api/documents/$documentId/reminders/dismiss', body: {'date': date, 'label': label});
  Future<List<Person>> reminderAssignees(String documentId) async =>
      ((await get('/api/documents/$documentId/reminders/assignees')) as List).map((e) => Person.fromJson(e)).toList();
  Future<Reminder> updateReminder(String id, Json body) async =>
      Reminder.fromJson(await put('/api/reminders/$id', body: body));
  Future<Reminder> setReminderDone(String id, bool done) async =>
      Reminder.fromJson(await post('/api/reminders/$id/${done ? 'done' : 'reopen'}'));
  Future<void> deleteReminder(String id) => delete('/api/reminders/$id');

  Future<List<Contract>> contracts() async =>
      ((await get('/api/contracts')) as List).map((e) => Contract.fromJson(e)).toList();

  /// null, wenn zum Dokument keine Vertragsangaben erfasst sind (204).
  Future<Contract?> documentContract(String id) async {
    final data = await get('/api/documents/$id/contract');
    return data is Map<String, dynamic> ? Contract.fromJson(data) : null;
  }

  Future<Contract> saveContract(String id, Json body) async =>
      Contract.fromJson(await put('/api/documents/$id/contract', body: body));
  Future<void> deleteContract(String id) => delete('/api/documents/$id/contract');

  Future<List<Area>> areas() async => ((await get('/api/areas')) as List).map((e) => Area.fromJson(e)).toList();
}

final api = Api.instance;
