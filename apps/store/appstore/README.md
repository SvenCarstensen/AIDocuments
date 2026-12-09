# App Store – publishing the apps for iPhone, iPad and Mac

Everything needed for the entry in the App Store: account, signing, builds, texts, screenshots and the answers for
the forms of App Store Connect.

- **One app record, two platforms.** iOS (iPhone and iPad) and macOS share the identifier
  **`de.appcreation.aidocuments`** and the name “AIDocuments”. In the store this is one app that runs on iPhone,
  iPad and Mac; each platform has its own build, screenshots, description and review.
- **Seller:** AppCreation GmbH, team ID `XD4PFLFCHB` (enrolled on 8 December 2026). The identifier belongs to this
  team – an identifier registered in another team would have to be transferred later.

Status (9 December 2026): the team exists, the identifier is registered and the app record exists in App Store
Connect (Apple ID `6844938693`, versions 1.0.0 for iOS and macOS). Entered there: name, subtitle, categories,
content rights, age rating (4+), price (free), availability, privacy policy URL and the answer “Data Not
Collected”, and for both platforms promotional text, description, keywords, URLs, copyright and review notes in
German (primary language) and English (U.S.). Build 1.0.0 (1) of both platforms is signed,
uploaded (section 3) and selected in its version. The contact and the username of the review account are
entered, the privacy answers are published and China mainland is deselected (174 countries and regions). The
screenshots are uploaded (German; 6 iPhone, 5 iPad, 5 Mac). The trader status under the EU Digital Services Act
is declared (active). Both versions were submitted on 9 December 2026 and are “Waiting for Review”; with the
automatic release they go live as soon as Apple approves them.

## 1. Developer account of the company

1. Create an Apple Account for the company at https://account.apple.com/account – with a company email address
   and the details of a person who may represent AppCreation GmbH. Two-factor authentication is mandatory.
2. Enrol at https://developer.apple.com/programs/enroll/ as **Company / Organization**. Apple asks for the legal
   name, the **D-U-N-S number** (the one used for Google Play), the website and a phone number, verifies the
   company (usually with a call or an email; here it took a few hours) and then charges 99 euros per year.
3. In App Store Connect accept the current agreements (*Business*) and, because the app is offered in the EU,
   state the **trader status** with address, phone number and email address (Digital Services Act). Without it
   the app cannot be offered in the EU.

## 2. Identifier, certificates and profiles

The identifier `de.appcreation.aidocuments` is registered in the developer portal (*Certificates, Identifiers &
Profiles › Identifiers*) as an explicit App ID without capabilities. With the account of the company signed in to
Xcode (*Settings › Accounts*), Xcode creates certificates and profiles by itself when a build is exported
(section 3). The team ID is shown under *Membership details* in the developer account.

The app needs no special capabilities: no push notifications, no iCloud, no app groups.

## 3. Builds

Both platforms are archived **without** a development signature and signed only when they are exported; that way
the team needs neither registered devices nor development profiles. Xcode creates the distribution certificates
(“Apple Distribution” and “3rd Party Mac Developer Installer”, managed by Apple in the cloud) and the profiles by
itself during the export. [ExportOptions.plist](ExportOptions.plist) holds the team ID and the method
`app-store-connect`.

```bash
cd apps

# iPhone and iPad: archive unsigned, then sign and export -> build/ios/ipa/aidocuments.ipa
flutter build ipa --release --no-codesign
xcodebuild -exportArchive -archivePath build/ios/archive/Runner.xcarchive -exportPath build/ios/ipa \
  -exportOptionsPlist store/appstore/ExportOptions.plist -allowProvisioningUpdates

# Mac: build, archive (signed ad hoc, which keeps the sandbox entitlements), then sign and export
# -> build/macos/pkg/AIDocuments.pkg
flutter build macos --release
xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
  -archivePath build/macos/AIDocuments.xcarchive archive
xcodebuild -exportArchive -archivePath build/macos/AIDocuments.xcarchive -exportPath build/macos/pkg \
  -exportOptionsPlist store/appstore/ExportOptions.plist -allowProvisioningUpdates
```

To upload, run the two `-exportArchive` commands again with a copy of the plist in which `destination` is `upload`
instead of `export` (and any other `-exportPath`); Xcode then sends the build to App Store Connect with the account
of the company. A few minutes later it appears under *TestFlight* and can be selected in the version.

- `flutter build ipa --release` with `FLUTTER_XCODE_DEVELOPMENT_TEAM` does **not** work for a team without devices:
  the archive step asks for a development profile (“Your team has no devices”).
- The upload warns that the archive contains no dSYM for `PDFium.framework`; the build is accepted nevertheless.
- Version number: `version:` in `pubspec.yaml` – `1.0.0+1` means version 1.0.0, build 1. Every uploaded build of a
  platform needs a higher build number.
- **Flutter 3.50 or newer is required with Xcode 27.** Flutter 3.44 fails at `flutter build macos --release` with
  “does not contain architectures "arm64 x86_64"”, because `lipo` of Xcode 27 no longer checks two architectures in
  one call. With Flutter 3.50.2 the release build is universal (Intel and Apple silicon). After a Flutter upgrade run
  `flutter clean --include-xcode-workspace` once, otherwise the builds stop at stale precompiled modules.
- `ITSAppUsesNonExemptEncryption` is `false` in both `Info.plist` files: the app only uses the encryption of the
  system (HTTPS). App Store Connect then does not ask about export compliance for every build.
- The app icon and launch image of the iOS version are generated from `assets/images/logo.svg`:
  `dart run tool/ios_icons.dart`.

## 4. App Store Connect – create the record

*Apps › + › New App*: platforms **iOS** and **macOS**, name “AIDocuments”, primary language German, bundle ID
`de.appcreation.aidocuments`, SKU `aidocuments`, full access.

- Texts: [listing-de.md](listing-de.md) and [listing-en.md](listing-en.md) – name, subtitle and privacy policy once
  for the app, description, keywords and promotional text for each platform.
- Screenshots: [screenshots/](screenshots/) – fictitious sample documents from the screenshot instance
  (`frontend/screenshots`), English user interface, light theme:
  - `iphone63-*.png` – 1206 × 2622, the **required** size (“iPhone with Dynamic Island, medium display”, 6.3″);
    scaled down from the 6.9″ pictures, whose aspect ratio is the same: `sips -z 2622 1206 iphone-1-….png --out …`
  - `iphone-*.png` – 1320 × 2868 (iPhone 6.9″, optional slot “large display” in the media manager), from the
    simulator “iPhone 18 Pro Max”
  - `ipad-*.png` – 2732 × 2048 (iPad 13″, landscape), from the simulator “iPad Air 13-inch (M4)”
  - `mac-*.png` – 2880 × 1800, the content of a window of 1440 × 900 points without its title bar
- Price: free. Availability: all countries and regions – except that App Store Connect refuses the submission as
  long as China mainland is selected: an app with AI functions needs a security assessment and a declaration on
  AI-generated content there. Deselect China mainland under *Pricing and Availability › Manage Availability*.
- Age rating: no violence, no sexual content, no gambling, no advertising, no unrestricted web access; users
  cannot exchange content with other users of the app. Result: the lowest rating.
- Content rights: the app shows no third-party content.

## 5. App privacy

Apple counts data as “collected” when the developer or their partners can access it. The app transfers data only
to the AIDocuments server whose address the user enters themselves; AppCreation GmbH receives nothing, and there
are no analytics, advertising or crash-reporting services. The answer is therefore **“Data Not Collected”**.
Privacy policy: https://www.appcreation.de/apps/aidocuments/datenschutz/ (template:
[../play/privacy-policy.md](../play/privacy-policy.md)).

## 6. App Review information

The reviewers need a reachable server and an account **without** two-factor sign-in; without access Apple rejects
the app. Enter the username and password under *Sign-In Information* and the following text under *Notes*, once
for each platform:

```text
AIDocuments is the client for a self-hosted document archive (open source server:
https://github.com/SvenCarstensen/AIDocuments). The app has no content of its own and no account with us.

How to test:
1. On first start the app asks for the server address. Enter: https://aidocuments.appcreation.de
2. Sign in with the demo account given above. It contains fictitious sample documents.

Accounts are created by the administrator of the respective server in its web interface, not in the app.
The app therefore offers neither registration nor account deletion.

The app allows connections without TLS (NSAllowsArbitraryLoads), because many users run their server in the home
network under an address such as http://nas.local:8080, for which no certificate can be issued. The local network
permission is used for the same purpose.

iPhone and iPad: the camera is used only to scan paper documents when the user taps "Scan".
Mac: files are only read and written where the user selects them (file dialog, drag and drop, "Save as").
```

Contact for the review: name, phone number and email address of a person at AppCreation GmbH.

## 7. Submit

Select the uploaded build for each platform, choose *Automatically release this version* (or manually) and submit
both platforms for review. They are reviewed independently of each other.
