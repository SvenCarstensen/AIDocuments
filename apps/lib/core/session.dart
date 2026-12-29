// Zustand der App: welcher Server, wer angemeldet ist, Kennzahlen und Bereiche. Ändert sich etwas an den
// Daten, meldet [changed] es den Seiten, die davon abhängen (wie invalidateQueries in der Web-Oberfläche).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'i18n.dart';
import 'models.dart';

enum Phase { starting, noServer, unreachable, setupRequired, login, twoFactorRequired, ready }

/// Themen, nach denen Seiten neu laden.
enum Topic { documents, document, reminders, contracts, history, system, areas, shares, versions }

class Session extends ChangeNotifier {
  Session._();
  static final Session instance = Session._();
  static const _adminSettings = MethodChannel('de.appcreation.aidocuments/admin_settings');

  Phase phase = Phase.starting;
  String? serverUrl;
  User? user;
  SystemInfo? system;
  List<Area> areas = const [];
  int remindersDue = 0;
  Object? lastError;

  final _changes = StreamController<Set<Topic>>.broadcast();
  Stream<Set<Topic>> get changes => _changes.stream;

  Timer? _poll;
  int _sessionRevision = 0;
  bool _loggingOut = false;

  bool get isAdmin => user?.isAdmin ?? false;
  bool get aiEnabled => system?.aiEnabled ?? false;
  bool get canOpenAdminSettings =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS && phase == Phase.ready && isAdmin && !_loggingOut;

  Future<void> openAdminSettings() async {
    if (!canOpenAdminSettings) return;
    final server = serverUrl;
    if (server == null || !api.configured) throw _adminSettingsError();
    final revision = _sessionRevision;
    final account = user!.id;
    final base = api.baseUri;
    bool stillCurrent() =>
        canOpenAdminSettings &&
        _sessionRevision == revision &&
        serverUrl == server &&
        user?.id == account &&
        identical(api.baseUri, base);

    try {
      final page = await api.adminSettingsPage(server);
      if (!stillCurrent()) return;
      if (page == null) throw _adminSettingsError();
      if (!page.cookies.any((cookie) => cookie['name'] == 'JSESSIONID')) {
        throw ApiError(0, t('app.adminSettings.sessionRequired'));
      }
      await _adminSettings.invokeMethod<void>('open', {
        'url': page.url.toString(),
        'cookies': page.cookies,
        'title': t('settings.title'),
        'closeLabel': t('common.close'),
        'language': I18n.instance.language,
        'loadError': t('errors.unreachable'),
      });
    } on ApiError {
      rethrow;
    } catch (_) {
      if (stillCurrent()) throw _adminSettingsError();
      return;
    }

    if (!stillCurrent()) return;
    final AuthStatus status;
    try {
      status = await api.authStatus();
    } catch (_) {
      if (stillCurrent()) throw ApiError(0, t('errors.unreachable'));
      return;
    }
    if (!stillCurrent()) return;
    _applyStatus(status, loadAppData: false);
    if (phase == Phase.ready) refreshAll();
  }

  ApiError _adminSettingsError() => ApiError(0, t('app.adminSettings.openError'));

  /// Daten haben sich geändert – Seiten zu diesen Themen laden neu.
  void changed(Set<Topic> topics) {
    _changes.add(topics);
    if (topics.contains(Topic.system) || topics.contains(Topic.documents)) unawaited(refreshSystem());
    if (topics.contains(Topic.reminders)) unawaited(refreshReminderCount());
    if (topics.contains(Topic.areas)) unawaited(refreshAreas());
  }

  /// Alles neu laden – am Desktop der Ersatz für das Herunterziehen einer Liste.
  void refreshAll() => changed(Topic.values.toSet());

  Future<void> start() async {
    api.onExpired = () {
      if (phase == Phase.ready) unawaited(loadStatus());
    };
    final prefs = await SharedPreferences.getInstance();
    serverUrl = prefs.getString('serverUrl');
    if (serverUrl == null) {
      phase = Phase.noServer;
      notifyListeners();
      return;
    }
    await api.configure(serverUrl!);
    await loadStatus();
  }

  /// Prüft eine Adresse und merkt sie sich, wenn dort ein AIDocuments-Server antwortet.
  Future<void> connect(String url) async {
    var normalized = url.trim();
    if (!normalized.contains('://')) normalized = 'https://$normalized';
    normalized = normalized.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty) throw ApiError(0, t('app.server.invalid'));
    _sessionRevision++;
    await api.configure(normalized);
    final status = await api.authStatus();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('serverUrl', normalized);
    serverUrl = normalized;
    _applyStatus(status);
  }

  Future<void> changeServer() async {
    _sessionRevision++;
    _poll?.cancel();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('serverUrl');
    user = null;
    system = null;
    phase = Phase.noServer;
    notifyListeners();
  }

  Future<void> loadStatus() async {
    try {
      final status = await api.authStatus();
      lastError = null;
      _applyStatus(status);
    } catch (e) {
      lastError = e;
      phase = Phase.unreachable;
      notifyListeners();
    }
  }

  void _applyStatus(AuthStatus status, {bool loadAppData = true}) {
    user = status.user;
    if (status.setupRequired) {
      phase = Phase.setupRequired;
    } else if (user == null) {
      phase = Phase.login;
    } else if (user!.isAdmin && !user!.twoFactorEnabled) {
      // Pflicht für Administratoren – der Server lässt bis dahin ohnehin nichts anderes zu
      phase = Phase.twoFactorRequired;
    } else {
      phase = Phase.ready;
      if (loadAppData) unawaited(_loadAppData());
    }
    notifyListeners();
  }

  void signedIn(User signedIn) {
    _sessionRevision++;
    _applyStatus(AuthStatus(setupRequired: false, user: signedIn));
  }

  Future<void> logout() async {
    _sessionRevision++;
    _loggingOut = true;
    try {
      try {
        await api.logout();
      } catch (_) {/* die Sitzung endet hier ohnehin */}
      await api.clearCookies();
      _poll?.cancel();
      user = null;
      system = null;
      areas = const [];
      phase = Phase.login;
    } finally {
      _loggingOut = false;
    }
    notifyListeners();
  }

  Future<void> _loadAppData() async {
    await Future.wait([refreshSystem(), refreshAreas(), refreshReminderCount()]);
    _poll?.cancel();
    // Solange etwas verarbeitet wird, eng nachfragen; sonst gelegentlich nach neuen Eingängen sehen.
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (phase != Phase.ready) return;
      unawaited(refreshSystem());
      unawaited(refreshReminderCount());
    });
  }

  Future<void> refreshUser() async {
    final status = await api.authStatus();
    user = status.user ?? user;
    notifyListeners();
  }

  Future<void> refreshSystem() async {
    try {
      system = await api.system();
      notifyListeners();
    } catch (_) {/* die nächste Abfrage versucht es wieder */}
  }

  Future<void> refreshAreas() async {
    try {
      areas = await api.areas();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshReminderCount() async {
    try {
      remindersDue = await api.reminderCount();
      notifyListeners();
    } catch (_) {}
  }

  String areaName(Area? area) => (area?.name?.trim().isNotEmpty ?? false) ? area!.name!.trim() : t('areas.general');

  String areaNameById(String? id) {
    for (final area in areas) {
      if (area.id == id) return areaName(area);
    }
    return id == 'general' ? t('areas.general') : t('areas.unknown');
  }
}

final session = Session.instance;
