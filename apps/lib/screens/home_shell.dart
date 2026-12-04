import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/i18n.dart';
import '../core/platform.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../widgets/drop_zone.dart';
import 'account_screen.dart';
import 'contracts_screen.dart';
import 'documents_screen.dart';
import 'history_screen.dart';
import 'reminders_screen.dart';

/// Die Anwendung nach der Anmeldung: Dokumente, Wiedervorlage, Verträge, Historie und Konto –
/// auf dem Telefon mit Leiste am unteren Rand, in breiten Fenstern (Desktop, Tablet) mit Leiste links.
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

typedef _Destination = ({IconData icon, IconData selectedIcon, String label, int badge});

/// Ab dieser Fensterbreite zeigt die Leiste links die Namen neben den Symbolen.
const _extendedRailWidth = 1360.0;

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  void _select(int index) => setState(() => _index = index);

  void _search() {
    _select(0);
    DocumentsScreen.focusSearch();
  }

  Widget _icon(_Destination d, {bool selected = false}) {
    final icon = Icon(selected ? d.selectedIcon : d.icon);
    if (selected || d.badge == 0) return icon;
    return Badge(label: Text(d.badge > 99 ? '99+' : '${d.badge}'), child: icon);
  }

  @override
  Widget build(BuildContext context) {
    final due = context.select<Session, int>((s) => s.remindersDue);
    final destinations = <_Destination>[
      (icon: Icons.description_outlined, selectedIcon: Icons.description, label: t('app.nav.documents'), badge: 0),
      (icon: Icons.notifications_outlined, selectedIcon: Icons.notifications, label: t('app.nav.reminders'), badge: due),
      (icon: Icons.draw_outlined, selectedIcon: Icons.draw, label: t('contracts.nav'), badge: 0),
      (icon: Icons.history, selectedIcon: Icons.history, label: t('history.nav'), badge: 0),
      (icon: Icons.person_outline, selectedIcon: Icons.person, label: t('app.nav.account'), badge: 0),
    ];
    final wide = context.isWide;
    Widget body = IndexedStack(
      index: _index,
      children: const [DocumentsScreen(), RemindersScreen(), ContractsScreen(), HistoryScreen(), AccountScreen()],
    );
    if (wide) {
      body = Row(children: [
        SafeArea(right: false, child: _rail(context, destinations)),
        const VerticalDivider(width: 1),
        Expanded(child: body),
      ]);
    }
    if (isDesktop) {
      final mac = defaultTargetPlatform == TargetPlatform.macOS;
      body = CallbackShortcuts(
        bindings: {SingleActivator(LogicalKeyboardKey.keyF, meta: mac, control: !mac): _search},
        child: Focus(
          autofocus: true,
          child: FileDropZone(area: () => DocumentsScreen.uploadArea, child: body),
        ),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: wide
          ? null
          : NavigationBarTheme(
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
                  for (final d in destinations)
                    NavigationDestination(icon: _icon(d), selectedIcon: _icon(d, selected: true), label: d.label),
                ],
              ),
            ),
    );
  }

  Widget _rail(BuildContext context, List<_Destination> destinations) {
    final extended = MediaQuery.sizeOf(context).width >= _extendedRailWidth;
    return NavigationRail(
      selectedIndex: _index,
      onDestinationSelected: _select,
      extended: extended,
      minExtendedWidth: 208,
      labelType: extended ? NavigationRailLabelType.none : NavigationRailLabelType.all,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      leading: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 10),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Logo(size: 34),
          if (extended) ...[
            const SizedBox(width: 10),
            Text('AIDocuments', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          ],
        ]),
      ),
      // Am Desktop lässt sich keine Liste zum Aktualisieren herunterziehen – dafür dieser Knopf (und F5)
      trailing: isDesktop
          ? Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: IconButton(
                    tooltip: t('app.desktop.refresh'),
                    icon: const Icon(Icons.refresh),
                    onPressed: session.refreshAll,
                  ),
                ),
              ),
            )
          : null,
      destinations: [
        for (final d in destinations)
          NavigationRailDestination(icon: _icon(d), selectedIcon: _icon(d, selected: true), label: Text(d.label)),
      ],
    );
  }
}
