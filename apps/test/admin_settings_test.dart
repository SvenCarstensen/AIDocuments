import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidocuments/core/api.dart';
import 'package:aidocuments/core/i18n.dart';
import 'package:aidocuments/core/models.dart';
import 'package:aidocuments/core/session.dart';
import 'package:aidocuments/main.dart';
import 'package:aidocuments/screens/account_screen.dart';
import 'package:aidocuments/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _settingsChannel = MethodChannel(
  'de.appcreation.aidocuments/admin_settings',
);
const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

Map<String, Object> _userData(Role role) => {
  'id': 'fixture-user',
  'username': 'fixture',
  'role': role.name,
  'enabled': true,
  'twoFactorEnabled': true,
};

class _LoopbackHttpOverrides extends HttpOverrides {}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await I18n.instance.init();
  });

  tearDown(() {
    session.user = null;
    session.serverUrl = null;
    session.phase = Phase.starting;
    session.system = null;
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(_settingsChannel, null);
    messenger.setMockMethodCallHandler(_pathProvider, null);
  });

  for (final (platform, role, visible) in [
    (TargetPlatform.macOS, Role.ADMIN, true),
    (TargetPlatform.macOS, Role.USER, false),
    (TargetPlatform.windows, Role.ADMIN, false),
    (TargetPlatform.iOS, Role.ADMIN, false),
  ]) {
    testWidgets(
      'Einstellungen im Konto auf ${platform.name} mit ${role.name}',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        session.user = User.fromJson(_userData(role));
        session.phase = Phase.ready;
        final theme = ThemeSetting();
        addTearDown(theme.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: session),
              ChangeNotifierProvider.value(value: theme),
            ],
            child: MaterialApp(
              theme: buildTheme(Brightness.light),
              home: const AccountScreen(),
            ),
          ),
        );

        expect(
          find.byKey(const Key('admin-settings')),
          visible ? findsOneWidget : findsNothing,
        );
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  test(
    'Übergibt nur die Sitzungscookies für das Einstellungsfenster und lädt danach neu',
    () => HttpOverrides.runWithHttpOverrides(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final directory = await Directory.systemTemp.createTemp(
        'aidocs-settings-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      messenger.setMockMethodCallHandler(
        _pathProvider,
        (_) async => directory.path,
      );

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final origin = 'http://${server.address.address}:${server.port}';
      final calls = <String>[];
      final refreshRequests = Completer<void>();
      final refreshedPaths = <String>[];
      String? loginCsrfHeader;
      server.listen((request) async {
        final path = request.uri.path;
        calls.add(path);
        request.response.headers.contentType = ContentType.json;
        switch (path) {
          case '/api/auth/status':
            request.response.cookies.add(
              Cookie('XSRF-TOKEN', 'fixture%2Btoken')
                ..path = '/'
                ..httpOnly = false,
            );
            final loggedIn = request.cookies.any(
              (cookie) =>
                  cookie.name == 'JSESSIONID' &&
                  cookie.value == 'fixture-session',
            );
            request.response.write(
              jsonEncode({
                'setupRequired': false,
                'user': loggedIn ? _userData(Role.ADMIN) : null,
              }),
            );
          case '/api/auth/login':
            await request.drain<void>();
            loginCsrfHeader = request.headers.value('X-XSRF-TOKEN');
            request.response.cookies.addAll([
              Cookie('JSESSIONID', 'fixture-session')
                ..path = '/'
                ..httpOnly = true,
              Cookie('JSESSIONID', 'different-path')
                ..path = '/private'
                ..httpOnly = true,
              Cookie('other', 'unrelated')..path = '/',
            ]);
            request.response.write(jsonEncode(_userData(Role.ADMIN)));
          case '/api/system':
            refreshedPaths.add(path);
            request.response.write('{}');
          case '/api/areas':
            refreshedPaths.add(path);
            request.response.write('[]');
          case '/api/reminders/count':
            refreshedPaths.add(path);
            request.response.write('{"due":0}');
          default:
            request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
        if (refreshedPaths.length == 3 && !refreshRequests.isCompleted) {
          refreshRequests.complete();
        }
      });

      await api.configure(origin);
      await api.authStatus();
      session.user = await api.login('fixture', 'synthetic-password');
      expect(loginCsrfHeader, 'fixture+token');
      await api.configure(origin);
      session.serverUrl = origin;
      session.phase = Phase.ready;

      final methodCall = Completer<MethodCall>();
      final closeSheet = Completer<void>();
      messenger.setMockMethodCallHandler(_settingsChannel, (call) {
        methodCall.complete(call);
        return closeSheet.future;
      });

      final changes = session.changes.first;
      final opening = session.openAdminSettings();
      final call = await Future.any<MethodCall>([
        methodCall.future,
        opening.then<MethodCall>(
          (_) => throw StateError(
            'Das Einstellungsfenster wurde nicht aufgerufen',
          ),
        ),
      ]).timeout(const Duration(seconds: 5));
      expect(call.method, 'open');
      expect(call.arguments['url'], '$origin/settings/mailboxes');
      expect(call.arguments['language'], 'en');
      expect(
        call.arguments['cookies'],
        unorderedEquals([
          {
            'name': 'JSESSIONID',
            'value': 'fixture-session',
            'path': '/',
            'secure': false,
            'httpOnly': true,
          },
          {
            'name': 'XSRF-TOKEN',
            'value': 'fixture%2Btoken',
            'path': '/',
            'secure': false,
            'httpOnly': false,
          },
        ]),
      );
      expect(calls, ['/api/auth/status', '/api/auth/login']);

      closeSheet.complete();
      await opening;
      expect(
        await changes.timeout(const Duration(seconds: 5)),
        Topic.values.toSet(),
      );
      await refreshRequests.future.timeout(const Duration(seconds: 5));
      expect(calls[2], '/api/auth/status');
      expect(
        calls.skip(3),
        unorderedEquals(['/api/system', '/api/areas', '/api/reminders/count']),
      );
    }, _LoopbackHttpOverrides()),
  );

  test('Öffnet kein Einstellungsfenster ohne Sitzungscookie', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final directory = await Directory.systemTemp.createTemp(
      'aidocs-settings-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    messenger.setMockMethodCallHandler(
      _pathProvider,
      (_) async => directory.path,
    );
    messenger.setMockMethodCallHandler(_settingsChannel, (_) async {
      fail('Ohne Sitzungscookie darf der native Kanal nicht aufgerufen werden');
    });
    const origin = 'https://fixture.invalid';
    await api.configure(origin);
    session.user = User.fromJson(_userData(Role.ADMIN));
    session.serverUrl = origin;
    session.phase = Phase.ready;

    await expectLater(
      session.openAdminSettings(),
      throwsA(
        isA<ApiError>().having(
          (error) => error.message,
          'message',
          t('app.adminSettings.sessionRequired'),
        ),
      ),
    );
  });
}
