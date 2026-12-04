# Google Play – publishing the Android app

Everything needed for the entry in the Play Store: signing, build, texts, graphics and the answers for the forms of
the Play Console. Identifier of the app: **`de.appcreation.aidocuments`** – it cannot be changed after the first
upload.

## 1. Create the upload key (once)

Google Play signs the app for the users itself (“Play App Signing”). Uploads are signed with your own **upload
key**. You create it once and keep it safe (password manager plus a backup) – without it no more updates can be
uploaded until Google resets it on request.

```bash
keytool -genkey -v -keystore ~/upload-keystore-aidocuments.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

Then copy `android/key.properties.example` to `android/key.properties` and fill it in (path to the `.jks` file,
both passwords, alias `upload`). Both files are excluded from the repository by `.gitignore`.

## 2. Build the app bundle

```bash
cd apps
flutter build appbundle --release
```

Result: `build/app/outputs/bundle/release/app-release.aab`. Without `android/key.properties` the bundle is signed
with the debug key – the Play Console rejects that; Gradle builds anyway, so that the release version can be tested
locally (`flutter build apk --release`).

If Flutter reports “failed to strip debug symbols from native libraries” at the end, the **Android SDK Command-line
Tools** are missing (Android Studio → Settings → Android SDK → SDK Tools → “Android SDK Command-line Tools
(latest)”). The bundle is complete nevertheless: the libraries are packed without debug symbols, and the symbols
are stored separately for Google under `BUNDLE-METADATA/`.

Version number: `version:` in `pubspec.yaml` – `1.0.0+1` means version 1.0.0, build (versionCode) 1. Every uploaded
version needs a higher build.

The release version is shrunk with R8, targets Android 16 (API 36) and requires at least Android 7.0 (API 24); the
native libraries are aligned for 16 KB memory pages (checked on a 16 KB emulator).

## 3. Play Console – create the entry

1. Developer account (organisation) for AppCreation GmbH – see “Developer account” below.
2. *Create app*: name “AIDocuments”, default language German, app (not game), free.
3. *Store listing*: texts from [listing-de.md](listing-de.md) and [listing-en.md](listing-en.md), graphics from
   [graphics/](graphics/):
   - App icon 512 × 512: `graphics/icon-512.png`
   - Feature graphic 1024 × 500: `graphics/feature-graphic-de.jpg` or `graphics/feature-graphic-en.jpg`
   - Phone screenshots (1280 × 2560, in the order of their numbers): `graphics/phone-*.png` – fictitious sample
     documents from the screenshot instance (`frontend/screenshots`), English user interface
4. *Privacy policy*: https://www.appcreation.de/apps/aidocuments/datenschutz/ (source: website project
   appcreation.de, `frontend/src/pages/apps/`; template [privacy-policy.md](privacy-policy.md)). Product page of
   the app: https://www.appcreation.de/apps/aidocuments/
5. *App access*: the app needs an AIDocuments server and an account. For the review by Google, state a reachable
   demo server (HTTPS) with an account **without** two-factor sign-in – server address, username and password,
   plus the note: “Enter the server address on first start, then sign in.” Without access Google rejects the app.
6. *Data safety*: answers see below.
7. *Content rating* (IARC questionnaire): category “Utility, Productivity, Communication, or Other”; no violence,
   no sexual content, no gambling; users cannot share content publicly with other users of the app (sharing links
   only go to selected people) – this results in “USK 0” / “PEGI 3”.
8. *Target audience*: 18 years and older (document archive, not aimed at children).
9. *Ads*: contains no ads. *News app*, *Health*, *Financial features*: no.
10. *Release*: first **Internal testing** (up to 100 testers, no waiting time for review), then production. New
    personal developer accounts first have to run a closed test with 12 testers for 14 days – this does not apply
    to organisation accounts.

## Developer account

For an **organisation account** Google requires:

- a Google account that owns the developer account – preferably a separate one for the company (e.g.
  play@appcreation.de as a Google account), not a private one
- a **D-U-N-S number** of AppCreation GmbH (free of charge from Dun & Bradstreet, takes a few days); name and
  address in the account must match the D-U-N-S entry exactly
- website of the company, contact email and phone number (partly shown in the store and verified by Google)
- a one-time registration fee of 25 US dollars
- identity verification of the person who creates the account

## Data safety (form “Data safety”)

Basis: the app transfers data exclusively to the AIDocuments server whose address the user enters themselves
(usually their own). AppCreation GmbH receives no data; there are no analytics, advertising or crash-reporting
services.

| Question | Answer |
|---|---|
| Does the app collect or share user data? | Yes (transfer to the server chosen by the user) |
| Is all data encrypted in transit? | **No** – the connection is only encrypted if the server uses HTTPS; in a home network `http://` is possible as well |
| Can users request that their data be deleted? | Yes – documents and account are deleted on the user's own server; in the app: sign out or uninstall |

Data collected (all: *not shared*, *collection required*, purpose **App functionality** – for the account
additionally **Account management**):

| Data type | What for |
|---|---|
| Personal info › User IDs (username) | signing in to the server |
| Personal info › Email address | only if the user enters it for notifications |
| Photos and videos › Photos | scanned pages and selected photos, uploaded as a document |
| Files and docs | uploaded PDFs and images, document contents |
| Messages › Other in-app messages | questions about a document (“Ask”) |
| App activity › Other user-generated content | tags, notes, follow-ups, contract details |

Not collected: location, contacts, calendar, financial data (apart from document contents, see above), health,
device IDs, crash and diagnostic data.

Permissions of the app: `INTERNET` (server), `CAMERA` (photographing documents, only on tap), plus
`ACCESS_NETWORK_STATE` from a library. Photos from the gallery come through the Android photo picker – without
storage or media permission.
