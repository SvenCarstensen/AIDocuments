# AIDocuments – App (Flutter: iOS, Android, Windows, Linux und macOS)

Die App für eine AIDocuments-Installation: Dokumentliste, Suche, Detailansicht, Wiedervorlage, Verträge, Verlauf.
Die Verwaltung (Benutzer, Postfächer, KI, Sicherungen) bleibt in der Web-Oberfläche.

- **Telefon und Tablet** (iOS, Android): Dokumente per Kamera erfassen (Kantenerkennung, Trapezkorrektur, mehrere
  Seiten als ein Dokument), Dateien über das Teilen-Menü weitergeben.
- **Desktop** (Windows, Linux, macOS): Navigation links, Filter dauerhaft neben der Liste, PDF neben den Angaben
  zum Dokument. Hochladen per Dateiauswahl oder durch Hineinziehen in das Fenster, Herunterladen mit
  „Speichern unter“. F5 bzw. Strg/⌘+R lädt neu, Strg/⌘+F springt in die Suche. Einen Kamera-Scan gibt es hier nicht.

```bash
flutter run                      # auf dem angeschlossenen Gerät bzw. Simulator/Emulator
flutter run -d macos             # Desktop: macos, windows oder linux – jeweils auf dem eigenen System
flutter test                     # Unit-Tests (Homographie, Eckenerkennung)
tool/sync_locales.sh             # Sprachdateien aus frontend/src/locales übernehmen
```

Beim ersten Start fragt die App nach der Serveradresse (im Android-Emulator ist der eigene Rechner `10.0.2.2`).

- Veröffentlichung im Google Play Store: [store/play/README.md](store/play/README.md)
- iOS ab 15.0, Android ab 7.0 (API 24)
- Mit Xcode 27 scheitert `flutter build ios --simulator` an `lipo`; `flutter run -d <Simulator-ID>` funktioniert.

## Desktop bauen

Flutter baut jede Desktop-Fassung nur auf dem System, für das sie gedacht ist.

| System  | Befehl                  | Ergebnis                                              | Voraussetzung |
|---------|-------------------------|-------------------------------------------------------|---------------|
| macOS   | `flutter build macos`   | `build/macos/Build/Products/Release/AIDocuments.app`  | Xcode; läuft ab macOS 12 |
| Windows | `flutter build windows` | `build\windows\x64\runner\Release\` (ganzer Ordner)   | Visual Studio mit „Desktopentwicklung mit C++“ |
| Linux   | `flutter build linux`   | `build/linux/<x64 oder arm64>/release/bundle/` (ganzer Ordner) | `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev` |

- Unter Linux öffnen sich Dateiauswahl und „Speichern unter“ über `xdg-desktop-portal` – auf üblichen
  Desktops (GNOME, KDE) ist das vorhanden.
- Die macOS-App läuft in der Sandbox und darf nur ins Netz sowie an Dateien, die man selbst auswählt
  (`macos/Runner/*.entitlements`). Zum Weitergeben an andere muss sie signiert und notarisiert werden.
- Die App-Symbole aller drei Systeme entstehen aus `assets/images/logo.svg`:
  `dart run tool/desktop_icons.dart` (auf einem Mac, nach einer Änderung am Logo).
