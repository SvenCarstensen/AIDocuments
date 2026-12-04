import 'package:aidocuments/scan/perspective.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// Dunkler Untergrund mit einer hellen Fläche [polygon] (in Pixeln); auf Wunsch mit „Schriftzeilen“.
img.Image _photo(List<(int, int)> polygon, {bool text = false, int width = 900, int height = 1200}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(70, 60, 55));
  img.fillPolygon(image, vertices: [for (final (x, y) in polygon) img.Point(x, y)], color: img.ColorRgb8(235, 232, 225));
  if (text) {
    for (var y = 320; y < 900; y += 40) {
      img.fillRect(image, x1: 260, y1: y, x2: 620, y2: y + 10, color: img.ColorRgb8(40, 40, 40));
    }
  }
  return image;
}

void main() {
  test('Homographie bildet die vier Ecken aufeinander ab', () {
    const from = [(x: 0.0, y: 0.0), (x: 100.0, y: 0.0), (x: 100.0, y: 140.0), (x: 0.0, y: 140.0)];
    const to = [(x: 12.0, y: 30.0), (x: 380.0, y: 8.0), (x: 410.0, y: 560.0), (x: 30.0, y: 590.0)];
    final m = homography(from, to);
    for (var i = 0; i < 4; i++) {
      final (x, y) = (from[i].x, from[i].y);
      final d = m[6] * x + m[7] * y + 1;
      expect((m[0] * x + m[1] * y + m[2]) / d, closeTo(to[i].x, 1e-6));
      expect((m[3] * x + m[4] * y + m[5]) / d, closeTo(to[i].y, 1e-6));
    }
  });

  test('Konvexität', () {
    expect(isConvex(defaultCorners), isTrue);
    expect(isConvex(const [(x: 0.0, y: 0.0), (x: 1.0, y: 1.0), (x: 1.0, y: 0.0), (x: 0.0, y: 1.0)]), isFalse);
  });

  group('Eckenerkennung', () {
    test('findet ein schräg fotografiertes Blatt mit Schrift', () {
      const sheet = [(180, 160), (760, 220), (720, 1080), (120, 1010)];
      final corners = detectCorners(_photo(sheet, text: true));
      expect(corners, isNotNull);
      for (var i = 0; i < 4; i++) {
        expect(corners![i].x * 900, closeTo(sheet[i].$1.toDouble(), 20));
        expect(corners[i].y * 1200, closeTo(sheet[i].$2.toDouble(), 20));
      }
    });

    test('nimmt ein an einer Seite angeschnittenes Blatt hin', () {
      expect(detectCorners(_photo(const [(150, 0), (750, 0), (780, 1000), (120, 1050)])), isNotNull);
    });

    test('verwirft eine helle Fläche, die an mehreren Bildrändern endet (kein Blatt, z. B. Himmel)', () {
      expect(detectCorners(_photo(const [(0, 0), (900, 0), (350, 1200), (0, 1200)])), isNull);
    });

    test('verwirft eine unregelmäßige helle Fläche', () {
      const l = [(200, 200), (420, 200), (420, 650), (700, 650), (700, 950), (200, 950)];
      expect(detectCorners(_photo(l)), isNull);
    });

    test('verwirft ein Viereck mit sehr spitzer Ecke', () {
      expect(detectCorners(_photo(const [(150, 300), (800, 260), (780, 330), (160, 900)])), isNull);
    });
  });
}
