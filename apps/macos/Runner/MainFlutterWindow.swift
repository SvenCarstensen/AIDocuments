import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var adminSettingsChannel: FlutterMethodChannel?
  private var adminSettingsSheet: AdminSettingsSheet?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    self.contentMinSize = NSSize(width: 480, height: 600)
    // Größe und Lage wie beim letzten Mal; beim ersten Start ein großzügiges Fenster in der Bildschirmmitte
    if !self.setFrameUsingName("MainWindow") {
      self.setContentSize(NSSize(width: 1280, height: 820))
      self.center()
    }
    self.setFrameAutosaveName("MainWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerAdminSettingsChannel(for: flutterViewController)
    ModifierRepair.install()

    super.awakeFromNib()
  }

  private func registerAdminSettingsChannel(for controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "de.appcreation.aidocuments/admin_settings",
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "open" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self, self.adminSettingsSheet == nil, self.attachedSheet == nil else {
        result(FlutterError(code: "settings_busy", message: nil, details: nil))
        return
      }
      guard let request = AdminSettingsRequest(arguments: call.arguments) else {
        result(FlutterError(code: "settings_invalid", message: nil, details: nil))
        return
      }
      let controller = AdminSettingsSheet(parent: self, request: request)
      self.adminSettingsSheet = controller
      controller.present { [weak self] in
        self?.adminSettingsSheet = nil
        result(nil)
      }
    }
    adminSettingsChannel = channel
  }
}

/// Ergänzt bei Tastenereignissen das Kennzeichen für die linke Sondertaste, wenn nur das allgemeine gesetzt ist.
///
/// Fernsteuerungen wie Parsec und manche Tastatur-Werkzeuge melden „⌘ ist gedrückt“ ohne die Angabe, ob die linke
/// oder die rechte Taste gemeint ist. Flutter liest aber allein diese Angabe (FlutterEmbedderKeyResponder): ⌘V, ⌘C
/// oder ⌘A kämen dort als bloßes V, C oder A an und täten nichts – Einfügen und Kopieren gingen nicht.
enum ModifierRepair {
  /// Je Sondertaste: das allgemeine Kennzeichen, die gerätebezogenen für links und rechts, das für links.
  private static let modifiers: [(flag: NSEvent.ModifierFlags, sides: UInt, left: UInt)] = [
    (.control, 0x1 | 0x200 | 0x2000, 0x1),
    (.shift, 0x2 | 0x4, 0x2),
    (.command, 0x8 | 0x10, 0x8),
    (.option, 0x20 | 0x40, 0x20),
  ]

  static func install() {
    NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { repaired($0) }
  }

  private static func repaired(_ event: NSEvent) -> NSEvent {
    let flags = event.modifierFlags
    var missing: UInt = 0
    for modifier in modifiers where flags.contains(modifier.flag) && flags.rawValue & modifier.sides == 0 {
      missing |= modifier.left
    }
    guard missing != 0, let copy = event.cgEvent?.copy() else { return event }
    copy.flags = CGEventFlags(rawValue: copy.flags.rawValue | UInt64(missing))
    return NSEvent(cgEvent: copy) ?? event
  }
}
