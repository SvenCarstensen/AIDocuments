# AIDocuments – app (Flutter: iOS, Android, Windows, Linux and macOS)

The app for an AIDocuments installation includes document search, follow-ups, a calendar, contracts and history.
Tap the calendar icon under *Reminders* to see the appointments and deadlines found during AI analysis.
Administrators can use *Check documents for appointments* in the calendar toolbar to scan all previously
analyzed documents. The check adds calendar entries and preserves existing results. Reopen the dialog
to check progress or cancel.
On macOS, open **Account → Settings** as an administrator to manage the connected server’s mailboxes. The window uses your current session and also offers the other server settings. On other platforms, use the web interface for administration.

- **Phone and tablet** (iOS, Android): capture documents with the camera (edge detection, perspective correction,
  several pages as one document), pass files on through the share menu.
- **Desktop** (Windows, Linux, macOS): navigation at the left, filters permanently next to the list, PDF next to
  the details of a document. Upload with the file dialog or by dragging files into the window, download with
  “Save as”. F5 or Ctrl/⌘+R reloads, Ctrl/⌘+F jumps to the search. There is no camera scan here.

```bash
flutter run                      # on the connected device or simulator/emulator
flutter run -d macos             # desktop: macos, windows or linux – each on its own system
flutter test                     # unit tests (homography, corner detection)
tool/sync_locales.sh             # take over the language files from frontend/src/locales
```

On first start the app asks for the server address (in the Android emulator your own computer is `10.0.2.2`).

- Publishing in the Google Play Store: [store/play/README.md](store/play/README.md)
- iOS 15.0 or later, Android 7.0 (API 24) or later
- Xcode 27 needs Flutter 3.50 or later (older versions fail at `lipo`). The Android build uses Gradle 9.5.0, Android
  Gradle Plugin 9.3.1 and Kotlin 2.4.20, the versions Flutter 3.50 expects.
- After a Flutter upgrade run `flutter clean --include-xcode-workspace` once; otherwise the Apple builds stop at
  stale precompiled files.

## Building for desktop

Flutter builds each desktop version only on the system it is meant for.

| System  | Command                 | Result                                                | Requirement |
|---------|-------------------------|-------------------------------------------------------|-------------|
| macOS   | `flutter build macos`   | `build/macos/Build/Products/Release/AIDocuments.app`  | Xcode; runs on macOS 12 or later |
| Windows | `flutter build windows` | `build\windows\x64\runner\Release\` (whole folder)    | Visual Studio with “Desktop development with C++” |
| Linux   | `flutter build linux`   | `build/linux/<x64 or arm64>/release/bundle/` (whole folder) | `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev` |

- On Linux the file dialog and “Save as” open through `xdg-desktop-portal` – it is present on the usual desktops
  (GNOME, KDE).
- The macOS app runs in the sandbox and may only access the network and files that you select yourself
  (`macos/Runner/*.entitlements`). To pass it on to others it has to be signed and notarised.
- The app icons of all three systems are generated from `assets/images/logo.svg`:
  `dart run tool/desktop_icons.dart` (on a Mac, after a change to the logo).
