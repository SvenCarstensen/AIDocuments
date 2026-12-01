import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/i18n.dart';
import 'core/session.dart';
import 'screens/auth_screens.dart';
import 'screens/home_shell.dart';
import 'ui/confirm_code.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

final navigatorKey = GlobalKey<NavigatorState>();

class ThemeSetting extends ChangeNotifier {
  ThemeMode mode = ThemeMode.system;
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    mode = ThemeMode.values.firstWhere((m) => m.name == prefs.getString('theme'), orElse: () => ThemeMode.system);
  }

  Future<void> set(ThemeMode next) async {
    mode = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme', next.name);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final theme = ThemeSetting();
  await Future.wait([I18n.instance.init(), theme.load()]);
  installConfirmHandler(navigatorKey);
  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: I18n.instance),
      ChangeNotifierProvider.value(value: session),
      ChangeNotifierProvider.value(value: theme),
    ],
    child: const AiDocumentsApp(),
  ));
  await session.start();
}

class AiDocumentsApp extends StatelessWidget {
  const AiDocumentsApp({super.key});

  @override
  Widget build(BuildContext context) {
    final i18n = context.watch<I18n>();
    final theme = context.watch<ThemeSetting>();
    return MaterialApp(
      key: ValueKey(i18n.language),
      title: 'AIDocuments',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: theme.mode,
      // Für Datumsauswahl und Systemtexte: die Sprache, wenn Flutter sie kennt (sonst Englisch)
      locale: Locale(kMaterialSupportedLanguages.contains(i18n.language) ? i18n.language : 'en'),
      supportedLocales: [for (final code in kMaterialSupportedLanguages) Locale(code)],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const Root(),
    );
  }
}

/// Entscheidet anhand des Anmeldestatus zwischen Serverwahl, Anmeldung und Anwendung.
class Root extends StatelessWidget {
  const Root({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    return switch (s.phase) {
      Phase.starting => const Scaffold(body: Center(child: Logo(size: 56))),
      Phase.noServer => const ServerScreen(),
      Phase.unreachable => const UnreachableScreen(),
      Phase.setupRequired => const SetupRequiredScreen(),
      Phase.login => const LoginScreen(),
      Phase.twoFactorRequired => const TwoFactorRequiredScreen(),
      Phase.ready => const HomeShell(),
    };
  }
}
