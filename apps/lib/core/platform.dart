// Wo die App läuft: Telefon und Tablet (iOS, Android) oder Desktop (Windows, Linux, macOS).
// Am Desktop gibt es Maus, Tastatur und Fenster in beliebiger Größe – aber keine Kamera und kein Teilen-Menü.

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

bool get isDesktop =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

/// Ab dieser Breite steht die Navigation als Leiste am linken Rand statt unten.
const wideLayoutWidth = 720.0;

/// Ab dieser Breite ist Platz für zwei Spalten: Filter neben der Liste, PDF neben den Angaben.
const twoPaneWidth = 1080.0;

extension LayoutWidth on BuildContext {
  /// Breit und hoch genug für die Leiste links (ein Telefon im Querformat ist dafür zu niedrig).
  bool get isWide {
    final size = MediaQuery.sizeOf(this);
    return size.width >= wideLayoutWidth && size.height >= 560;
  }

  bool get isTwoPane => isWide && MediaQuery.sizeOf(this).width >= twoPaneWidth;
}
