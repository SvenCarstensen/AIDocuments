# Google Play – Veröffentlichung der Android-App

Alles, was für den Eintrag im Play Store gebraucht wird: Signatur, Build, Texte, Grafiken und die Angaben für die
Formulare der Play Console. Kennung der App: **`de.appcreation.aidocuments`** – nach dem ersten Hochladen nicht
mehr änderbar.

## 1. Upload-Schlüssel anlegen (einmalig)

Google Play signiert die App für die Nutzer selbst („Play App Signing“). Hochgeladen wird mit einem eigenen
**Upload-Schlüssel**. Den legt man einmal an und bewahrt ihn sicher auf (Passwort-Manager plus Sicherung) – ohne ihn
kann man keine Updates mehr hochladen, bis Google ihn auf Antrag zurücksetzt.

```bash
keytool -genkey -v -keystore ~/upload-keystore-aidocuments.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

Dann `android/key.properties.example` nach `android/key.properties` kopieren und ausfüllen (Pfad zur `.jks`-Datei,
beide Passwörter, Alias `upload`). Beide Dateien sind per `.gitignore` vom Repo ausgeschlossen.

## 2. App-Bundle bauen

```bash
cd mobile
flutter build appbundle --release
```

Ergebnis: `build/app/outputs/bundle/release/app-release.aab`. Ohne `android/key.properties` wird mit dem
Debug-Schlüssel signiert – das lehnt die Play Console ab; Gradle baut trotzdem, damit man die Release-Fassung lokal
testen kann (`flutter build apk --release`).

Meldet Flutter am Ende „failed to strip debug symbols from native libraries“, fehlen die **Android SDK
Command-line Tools** (Android Studio → Settings → Android SDK → SDK Tools → „Android SDK Command-line Tools
(latest)“). Das Bundle ist trotzdem vollständig: Die Bibliotheken sind ohne Debug-Symbole gepackt, die Symbole liegen
für Google getrennt unter `BUNDLE-METADATA/`.

Versionsnummer: `version:` in `pubspec.yaml` – `1.0.0+1` heißt Version 1.0.0, Build (versionCode) 1. Jede hochgeladene
Fassung braucht einen höheren Build.

Die Release-Fassung ist mit R8 verkleinert, Ziel ist Android 16 (API 36), Mindestversion Android 7.0 (API 24); die
nativen Bibliotheken sind für 16-KB-Speicherseiten ausgerichtet (geprüft auf einem 16-KB-Emulator).

## 3. Play Console – Eintrag anlegen

1. Entwicklerkonto (Organisation) für die AppCreation GmbH – siehe unten „Entwicklerkonto“.
2. *App erstellen*: Name „AIDocuments“, Standardsprache Deutsch, App (nicht Spiel), kostenlos.
3. *Store-Eintrag*: Texte aus [listing-de.md](listing-de.md) und [listing-en.md](listing-en.md), Grafiken aus
   [graphics/](graphics/):
   - App-Symbol 512 × 512: `graphics/icon-512.png`
   - Vorstellungsgrafik 1024 × 500: `graphics/feature-graphic-de.jpg` bzw. `graphics/feature-graphic-en.jpg`
   - Smartphone-Screenshots (1280 × 2560, Reihenfolge wie die Nummern): `graphics/phone-*.png` – fiktive
     Beispieldokumente aus der Screenshot-Instanz (`frontend/screenshots`), englische Oberfläche
4. *Datenschutzerklärung*: https://www.appcreation.de/apps/aidocuments/datenschutz/ (Quelle: Website-Projekt
   appcreation.de, `frontend/src/pages/apps/`; Vorlage [privacy-policy.md](privacy-policy.md)). Produktseite der App:
   https://www.appcreation.de/apps/aidocuments/
5. *App-Zugriff*: Die App braucht einen AIDocuments-Server und ein Konto. Für die Prüfung durch Google einen
   erreichbaren Demo-Server (HTTPS) mit einem Konto **ohne** Zwei-Faktor-Anmeldung angeben – Serveradresse,
   Benutzername und Passwort, dazu der Hinweis: „Beim ersten Start die Serveradresse eingeben, dann anmelden.“
   Ohne Zugang lehnt Google die App ab.
6. *Datensicherheit*: Antworten siehe unten.
7. *Inhaltsbewertung* (IARC-Fragebogen): Kategorie „Dienstprogramm, Produktivität, Kommunikation oder Sonstiges“;
   keine Gewalt, keine sexuellen Inhalte, keine Glücksspiele; Nutzer können keine Inhalte mit anderen Nutzern
   der App öffentlich teilen (Teilen-Links gehen nur an ausgewählte Personen) – ergibt „USK ab 0“ / „PEGI 3“.
8. *Zielgruppe*: 18 Jahre und älter (Dokumentenablage, keine Ausrichtung auf Kinder).
9. *Werbung*: enthält keine Werbung. *Nachrichten-App*, *Gesundheit*, *Finanzfunktionen*: nein.
10. *Release*: zuerst **Interner Test** (bis 100 Tester, ohne Prüfungswartezeit), dann Produktion. Neue
    Privat-Entwicklerkonten müssen vorher einen geschlossenen Test mit 12 Testern über 14 Tage machen – für
    Organisationskonten gilt das nicht.

## Entwicklerkonto

Für ein **Organisationskonto** verlangt Google:

- ein Google-Konto, das das Entwicklerkonto besitzt – am besten ein eigenes für die Firma (z. B.
  play@appcreation.de als Google-Konto), nicht ein privates
- eine **D-U-N-S-Nummer** der AppCreation GmbH (kostenlos bei Dun & Bradstreet, dauert einige Tage); Name und Adresse
  im Konto müssen genau dem D-U-N-S-Eintrag entsprechen
- Website der Firma, Kontakt-E-Mail und -Telefon (werden teilweise im Store angezeigt und von Google bestätigt)
- einmalig 25 US-Dollar Registrierungsgebühr
- Identitätsbestätigung der Person, die das Konto anlegt

## Datensicherheit (Formular „Data safety“)

Grundlage: Die App überträgt Daten ausschließlich an den AIDocuments-Server, dessen Adresse der Nutzer selbst
eingibt (meist sein eigener). Die AppCreation GmbH erhält keine Daten; es gibt keine Analyse-, Werbe- oder
Absturzberichts-Dienste.

| Frage | Antwort |
|---|---|
| Erhebt oder teilt die App Nutzerdaten? | Ja (Übertragung an den vom Nutzer gewählten Server) |
| Werden alle Daten bei der Übertragung verschlüsselt? | **Nein** – die Verbindung ist nur verschlüsselt, wenn der Server HTTPS nutzt; im Heimnetz ist auch `http://` möglich |
| Können Nutzer das Löschen ihrer Daten beantragen? | Ja – Dokumente und Konto werden auf dem eigenen Server gelöscht; in der App: abmelden bzw. deinstallieren |

Erhobene Daten (alle: *nicht geteilt*, *Erhebung erforderlich*, Zweck **App-Funktionen** – beim Konto zusätzlich
**Kontoverwaltung**):

| Datentyp | Wozu |
|---|---|
| Persönliche Daten › Nutzer-IDs (Benutzername) | Anmeldung am Server |
| Persönliche Daten › E-Mail-Adresse | nur wenn der Nutzer sie für Benachrichtigungen einträgt |
| Fotos und Videos › Fotos | gescannte Seiten und ausgewählte Fotos, als Dokument hochgeladen |
| Dateien und Dokumente | hochgeladene PDFs und Bilder, Dokumentinhalte |
| Nachrichten › Sonstige In-App-Nachrichten | Fragen an ein Dokument („Ask“) |
| App-Aktivitäten › Sonstige nutzergenerierte Inhalte | Schlagworte, Notizen, Wiedervorlagen, Vertragsdaten |

Nicht erhoben: Standort, Kontakte, Kalender, Finanzdaten (abgesehen von Dokumentinhalten, s. o.), Gesundheit,
Geräte-IDs, Absturz- und Diagnosedaten.

Berechtigungen der App: `INTERNET` (Server), `CAMERA` (Dokumente fotografieren, nur auf Tippen), dazu
`ACCESS_NETWORK_STATE` aus einer Bibliothek. Fotos aus der Mediathek kommen über die Android-Fotoauswahl – ohne
Speicher- oder Medienberechtigung.
