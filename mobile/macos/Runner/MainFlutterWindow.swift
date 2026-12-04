import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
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
    ModifierRepair.install()

    super.awakeFromNib()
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
