import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/i18n.dart';
import '../core/session.dart';
import 'account_screen.dart';
import 'contracts_screen.dart';
import 'documents_screen.dart';
import 'history_screen.dart';
import 'reminders_screen.dart';

/// Die Anwendung nach der Anmeldung: Dokumente, Wiedervorlage, Verträge, Historie und Konto.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  /// Wechselt zur Dokumentliste mit einem Filter – etwa von einem Schlagwort in der Dokumentansicht.
  static void showDocuments(BuildContext context, {String? tag}) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    context.findAncestorStateOfType<_HomeShellState>()?._select(0);
    if (tag != null) DocumentsScreen.applyTag(tag);
  }

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  void _select(int index) => setState(() => _index = index);

  @override
  Widget build(BuildContext context) {
    final due = context.select<Session, int>((s) => s.remindersDue);
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [DocumentsScreen(), RemindersScreen(), ContractsScreen(), HistoryScreen(), AccountScreen()],
      ),
      bottomNavigationBar: NavigationBarTheme(
        // fünf Ziele auf schmalem Telefon: kleinere Schrift, damit „Wiedervorlage“ in eine Zeile passt
        data: NavigationBarTheme.of(context).copyWith(
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              fontSize: 11,
              fontWeight: states.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: _select,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.description_outlined),
              selectedIcon: const Icon(Icons.description),
              label: t('app.nav.documents'),
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: due > 0,
                label: Text(due > 99 ? '99+' : '$due'),
                child: const Icon(Icons.notifications_outlined),
              ),
              selectedIcon: const Icon(Icons.notifications),
              label: t('app.nav.reminders'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.draw_outlined),
              selectedIcon: const Icon(Icons.draw),
              label: t('contracts.nav'),
            ),
            NavigationDestination(icon: const Icon(Icons.history), label: t('history.nav')),
            NavigationDestination(
              icon: const Icon(Icons.person_outline),
              selectedIcon: const Icon(Icons.person),
              label: t('app.nav.account'),
            ),
          ],
        ),
      ),
    );
  }
}
