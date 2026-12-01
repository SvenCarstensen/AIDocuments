# AIDocuments – mobile App (Flutter, iOS und Android)

Die App für eine AIDocuments-Installation: Dokumentliste, Suche, Detailansicht, Wiedervorlage, Verträge, Verlauf –
und Dokumente per Kamera erfassen (Kantenerkennung, Trapezkorrektur, mehrere Seiten als ein Dokument). Die
Verwaltung (Benutzer, Postfächer, KI, Sicherungen) bleibt in der Web-Oberfläche.

```bash
flutter run                      # auf dem angeschlossenen Gerät bzw. Simulator/Emulator
flutter test                     # Unit-Tests (Homographie, Eckenerkennung)
tool/sync_locales.sh             # Sprachdateien aus frontend/src/locales übernehmen
```

Beim ersten Start fragt die App nach der Serveradresse (im Android-Emulator ist der eigene Rechner `10.0.2.2`).

- Veröffentlichung im Google Play Store: [store/play/README.md](store/play/README.md)
- iOS ab 15.0, Android ab 7.0 (API 24)
- Mit Xcode 27 scheitert `flutter build ios --simulator` an `lipo`; `flutter run -d <Simulator-ID>` funktioniert.
