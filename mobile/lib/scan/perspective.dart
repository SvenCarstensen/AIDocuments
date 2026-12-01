// Bildverarbeitung für den Scan – läuft in einem Hintergrund-Isolate (compute), ohne Flutter-Abhängigkeiten:
// Foto ausrichten, Dokumentecken schätzen, Trapezkorrektur (echte Perspektiv-Entzerrung über eine Homographie)
// und Aufbereitung (Farbe, Graustufen, kontrastreiches Dokument).

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Ein Punkt in Bildkoordinaten, relativ (0..1) zur Breite und Höhe.
typedef Pt = ({double x, double y});

/// Aufbereitung der entzerrten Seite.
enum ScanFilter { color, gray, document }

/// Ergebnis der Vorbereitung eines Fotos: ausgerichtete Kopie, Größe und geschätzte Ecken.
typedef Prepared = ({String path, int width, int height, List<Pt> corners, bool detected});

/// Ecken, wenn nichts erkannt wurde: ein Rahmen knapp innerhalb des Bildes.
const List<Pt> defaultCorners = [(x: 0.06, y: 0.06), (x: 0.94, y: 0.06), (x: 0.94, y: 0.94), (x: 0.06, y: 0.94)];

/// Liest das Foto, dreht es nach der EXIF-Angabe richtig herum, verkleinert sehr große Aufnahmen und schätzt die
/// Ecken des Dokuments. [args]: (Quelle, Ziel).
Future<Prepared> prepareImage((String, String) args) async {
  final (source, target) = args;
  var image = img.decodeImage(await File(source).readAsBytes());
  if (image == null) throw const FormatException('unreadable image');
  image = img.bakeOrientation(image);
  const maxSide = 3200;
  if (math.max(image.width, image.height) > maxSide) {
    image = image.width >= image.height
        ? img.copyResize(image, width: maxSide, interpolation: img.Interpolation.average)
        : img.copyResize(image, height: maxSide, interpolation: img.Interpolation.average);
  }
  await File(target).writeAsBytes(img.encodeJpg(image, quality: 92));
  final found = detectCorners(image);
  return (path: target, width: image.width, height: image.height, corners: found ?? defaultCorners, detected: found != null);
}

/// Schätzt die vier Ecken des Blattes (oben links, oben rechts, unten rechts, unten links) – für den üblichen Fall
/// „helles Papier auf dunklerem Untergrund“: Schwellwert nach Otsu auf einer verkleinerten Graustufenfassung,
/// größte helle zusammenhängende Fläche, deren äußerste Punkte in den Diagonalrichtungen. null, wenn nichts
/// Plausibles gefunden wurde (dann legt der Benutzer die Ecken selbst fest).
List<Pt>? detectCorners(img.Image image) {
  const side = 320;
  final small = image.width >= image.height
      ? img.copyResize(image, width: side, interpolation: img.Interpolation.average)
      : img.copyResize(image, height: side, interpolation: img.Interpolation.average);
  final w = small.width, h = small.height;
  final rgb = small.getBytes(order: img.ChannelOrder.rgb);
  final gray = Uint8List(w * h);
  for (var i = 0, p = 0; i < gray.length; i++, p += 3) {
    gray[i] = (rgb[p] * 299 + rgb[p + 1] * 587 + rgb[p + 2] * 114) ~/ 1000;
  }
  // etwas weichzeichnen (3×3), damit Schrift auf dem Blatt die Fläche nicht zerreißt
  final blurred = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0, n = 0;
      for (var dy = -1; dy <= 1; dy++) {
        final yy = y + dy;
        if (yy < 0 || yy >= h) continue;
        for (var dx = -1; dx <= 1; dx++) {
          final xx = x + dx;
          if (xx < 0 || xx >= w) continue;
          sum += gray[yy * w + xx];
          n++;
        }
      }
      blurred[y * w + x] = sum ~/ n;
    }
  }
  final threshold = _otsu(blurred);
  final mask = Uint8List(w * h);
  for (var i = 0; i < mask.length; i++) {
    mask[i] = blurred[i] > threshold ? 1 : 0;
  }
  _close(mask, w, h);

  // größte zusammenhängende helle Fläche (Flood-Fill mit eigenem Stapel)
  final label = Int32List(w * h);
  var best = 0, bestSize = 0, current = 0;
  final stack = Int32List(w * h);
  for (var start = 0; start < mask.length; start++) {
    if (mask[start] == 0 || label[start] != 0) continue;
    current++;
    var size = 0, top = 0;
    stack[top++] = start;
    label[start] = current;
    while (top > 0) {
      final i = stack[--top];
      size++;
      final x = i % w, y = i ~/ w;
      if (x > 0 && mask[i - 1] == 1 && label[i - 1] == 0) {
        label[i - 1] = current;
        stack[top++] = i - 1;
      }
      if (x < w - 1 && mask[i + 1] == 1 && label[i + 1] == 0) {
        label[i + 1] = current;
        stack[top++] = i + 1;
      }
      if (y > 0 && mask[i - w] == 1 && label[i - w] == 0) {
        label[i - w] = current;
        stack[top++] = i - w;
      }
      if (y < h - 1 && mask[i + w] == 1 && label[i + w] == 0) {
        label[i + w] = current;
        stack[top++] = i + w;
      }
    }
    if (size > bestSize) {
      bestSize = size;
      best = current;
    }
  }
  final share = bestSize / (w * h);
  if (best == 0 || share < 0.12 || share > 0.97) return null;

  // äußerste Punkte: oben links (min x+y), oben rechts (max x−y), unten rechts (max x+y), unten links (min x−y)
  var tl = (0, 0), tr = (0, 0), br = (0, 0), bl = (0, 0);
  var minSum = 1 << 30, maxSum = -(1 << 30), maxDiff = -(1 << 30), minDiff = 1 << 30;
  for (var i = 0; i < label.length; i++) {
    if (label[i] != best) continue;
    final x = i % w, y = i ~/ w;
    final s = x + y, d = x - y;
    if (s < minSum) {
      minSum = s;
      tl = (x, y);
    }
    if (s > maxSum) {
      maxSum = s;
      br = (x, y);
    }
    if (d > maxDiff) {
      maxDiff = d;
      tr = (x, y);
    }
    if (d < minDiff) {
      minDiff = d;
      bl = (x, y);
    }
  }
  final corners = [
    for (final (x, y) in [tl, tr, br, bl]) (x: (x + 0.5) / w, y: (y + 0.5) / h),
  ];
  // das Viereck muss eine nennenswerte, konvexe Fläche haben
  if (_area(corners) < 0.1 || !isConvex(corners)) return null;
  if (!_looksLikeSheet(label, best, w, h, [for (final (x, y) in [tl, tr, br, bl]) (x: x + 0.5, y: y + 0.5)])) return null;
  return corners;
}

/// Plausibilitätsprüfung: Sieht die gefundene helle Fläche wirklich wie ein Blatt aus? Ohne diese Prüfung „erkennt“
/// die Suche auch in Fotos ohne Blatt ein Viereck – etwa um einen hellen Himmel oder eine Wand.
/// [quad]: die Ecken in Pixeln des verkleinerten Bildes.
bool _looksLikeSheet(Int32List label, int region, int w, int h, List<Pt> quad) {
  // 1. Winkel: Ein schräg fotografiertes Rechteck hat keine sehr spitzen oder sehr stumpfen Ecken.
  for (var i = 0; i < 4; i++) {
    final p = quad[i], prev = quad[(i + 3) % 4], next = quad[(i + 1) % 4];
    final ax = prev.x - p.x, ay = prev.y - p.y, bx = next.x - p.x, by = next.y - p.y;
    final cos = (ax * bx + ay * by) / math.sqrt((ax * ax + ay * ay) * (bx * bx + by * by));
    final angle = math.acos(cos.clamp(-1.0, 1.0)) * 180 / math.pi;
    if (angle < 45 || angle > 135) return false;
  }

  // 2. Füllgrad: Ein Blatt füllt sein Viereck fast vollständig aus (Schrift ist durch Weichzeichnen und Schließen
  // schon „zugelaufen“); eine unregelmäßige helle Fläche nicht.
  var minX = w, maxX = 0, minY = h, maxY = 0;
  for (final p in quad) {
    minX = math.min(minX, p.x.floor());
    maxX = math.max(maxX, p.x.ceil());
    minY = math.min(minY, p.y.floor());
    maxY = math.max(maxY, p.y.ceil());
  }
  var inside = 0, filled = 0;
  for (var y = math.max(0, minY); y < math.min(h, maxY + 1); y++) {
    for (var x = math.max(0, minX); x < math.min(w, maxX + 1); x++) {
      if (!_insideQuad(quad, x + 0.5, y + 0.5)) continue;
      inside++;
      if (label[y * w + x] == region) filled++;
    }
  }
  if (inside == 0 || filled / inside < 0.85) return false;

  // 3. Kanten: Entlang jeder Seite muss innen das Blatt und außen etwas anderes liegen. Fällt eine Seite mit dem
  // Bildrand zusammen, ist dort keine Blattkante zu sehen – höchstens eine solche Seite wird hingenommen
  // (Blatt an einer Seite angeschnitten). Eine Seite quer durchs Bild ohne Kante darunter verwirft das Viereck.
  final cx = quad.fold(0.0, (s, p) => s + p.x) / 4, cy = quad.fold(0.0, (s, p) => s + p.y) / 4;
  const offset = 4.0, samples = 24;
  var borderEdges = 0;
  for (var i = 0; i < 4; i++) {
    final a = quad[i], b = quad[(i + 1) % 4];
    final ex = b.x - a.x, ey = b.y - a.y;
    final len = math.sqrt(ex * ex + ey * ey);
    var nx = -ey / len, ny = ex / len;
    // Normale nach innen (zur Mitte des Vierecks) ausrichten
    if ((cx - a.x) * nx + (cy - a.y) * ny < 0) {
      nx = -nx;
      ny = -ny;
    }
    var support = 0, border = 0;
    for (var s = 0; s < samples; s++) {
      final t = 0.1 + 0.8 * s / (samples - 1);
      final px = a.x + ex * t, py = a.y + ey * t;
      final ix = (px + nx * offset).floor(), iy = (py + ny * offset).floor();
      final ox = (px - nx * offset).floor(), oy = (py - ny * offset).floor();
      if (ox < 0 || oy < 0 || ox >= w || oy >= h) {
        border++; // außen liegt schon der Bildrand
        continue;
      }
      if (ix < 0 || iy < 0 || ix >= w || iy >= h) continue;
      if (label[iy * w + ix] == region && label[oy * w + ox] != region) support++;
    }
    if (support >= samples * 0.6) continue;
    if (border < samples * 0.6) return false;
    borderEdges++;
  }
  return borderEdges <= 1;
}

/// Ob der Punkt im (konvexen) Viereck liegt.
bool _insideQuad(List<Pt> q, double x, double y) {
  var sign = 0;
  for (var i = 0; i < 4; i++) {
    final a = q[i], b = q[(i + 1) % 4];
    final cross = (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x);
    if (cross == 0) continue;
    final s = cross > 0 ? 1 : -1;
    if (sign == 0) {
      sign = s;
    } else if (s != sign) {
      return false;
    }
  }
  return true;
}

int _otsu(Uint8List gray) {
  final histogram = List<int>.filled(256, 0);
  for (final v in gray) {
    histogram[v]++;
  }
  final total = gray.length;
  var sum = 0.0;
  for (var i = 0; i < 256; i++) {
    sum += i * histogram[i];
  }
  var sumB = 0.0, weightB = 0, best = 0.0, threshold = 128;
  for (var i = 0; i < 256; i++) {
    weightB += histogram[i];
    if (weightB == 0) continue;
    final weightF = total - weightB;
    if (weightF == 0) break;
    sumB += i * histogram[i];
    final meanB = sumB / weightB, meanF = (sum - sumB) / weightF;
    final between = weightB * weightF * (meanB - meanF) * (meanB - meanF);
    if (between > best) {
      best = between;
      threshold = i;
    }
  }
  return threshold;
}

/// Schließt kleine Lücken in der Maske (Dilatation, dann Erosion, je 2 Pixel).
void _close(Uint8List mask, int w, int h) {
  Uint8List step(Uint8List src, bool dilate) {
    final out = Uint8List(src.length);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var hit = !dilate;
        for (var dy = -2; dy <= 2 && hit != dilate; dy++) {
          final yy = (y + dy).clamp(0, h - 1);
          for (var dx = -2; dx <= 2; dx++) {
            final xx = (x + dx).clamp(0, w - 1);
            final on = src[yy * w + xx] == 1;
            if (dilate && on) {
              hit = true;
              break;
            }
            if (!dilate && !on) {
              hit = false;
              break;
            }
          }
        }
        out[y * w + x] = hit ? 1 : 0;
      }
    }
    return out;
  }

  final closed = step(step(mask, true), false);
  mask.setAll(0, closed);
}

double _area(List<Pt> q) {
  var a = 0.0;
  for (var i = 0; i < 4; i++) {
    final p = q[i], n = q[(i + 1) % 4];
    a += p.x * n.y - n.x * p.y;
  }
  return a.abs() / 2;
}

/// Ob die vier Punkte (in dieser Reihenfolge) ein konvexes Viereck bilden.
bool isConvex(List<Pt> q) {
  var sign = 0;
  for (var i = 0; i < 4; i++) {
    final a = q[i], b = q[(i + 1) % 4], c = q[(i + 2) % 4];
    final cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
    if (cross.abs() < 1e-9) return false;
    final s = cross > 0 ? 1 : -1;
    if (sign == 0) {
      sign = s;
    } else if (s != sign) {
      return false;
    }
  }
  return true;
}

/// Auftrag an [warpImage].
typedef WarpJob = ({String source, String target, List<Pt> corners, ScanFilter filter, int quarterTurns});

/// Entzerrt das Viereck [WarpJob.corners] des Fotos zu einem Rechteck (Trapezkorrektur), bereitet es auf,
/// dreht es und speichert es als JPEG. Ohne Ecken wird nur aufbereitet und gedreht.
Future<String> warpImage(WarpJob job) async {
  var image = img.decodeImage(await File(job.source).readAsBytes());
  if (image == null) throw const FormatException('unreadable image');
  image = img.bakeOrientation(image);
  final W = image.width, H = image.height;
  final quad = [for (final p in job.corners) (x: p.x * W, y: p.y * H)];

  double dist(Pt a, Pt b) => math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));
  var outW = math.max(dist(quad[0], quad[1]), dist(quad[3], quad[2]));
  var outH = math.max(dist(quad[0], quad[3]), dist(quad[1], quad[2]));
  const maxSide = 2600.0;
  final scale = math.min(1.0, maxSide / math.max(outW, outH));
  final ow = math.max(1, (outW * scale).round()), oh = math.max(1, (outH * scale).round());

  // Homographie vom Ziel-Rechteck auf das Viereck im Foto: jedes Zielpixel holt sich seine Farbe von dort.
  final m = homography([(x: 0, y: 0), (x: ow.toDouble(), y: 0), (x: ow.toDouble(), y: oh.toDouble()), (x: 0, y: oh.toDouble())], quad);
  final src = image.getBytes(order: img.ChannelOrder.rgb);
  final out = Uint8List(ow * oh * 3);
  final maxX = W - 1, maxY = H - 1;
  for (var y = 0; y < oh; y++) {
    final fy = y + 0.5;
    for (var x = 0; x < ow; x++) {
      final fx = x + 0.5;
      final d = m[6] * fx + m[7] * fy + 1;
      var sx = (m[0] * fx + m[1] * fy + m[2]) / d - 0.5;
      var sy = (m[3] * fx + m[4] * fy + m[5]) / d - 0.5;
      if (sx < 0) sx = 0;
      if (sy < 0) sy = 0;
      if (sx > maxX) sx = maxX.toDouble();
      if (sy > maxY) sy = maxY.toDouble();
      final x0 = sx.floor(), y0 = sy.floor();
      final x1 = x0 < maxX ? x0 + 1 : x0, y1 = y0 < maxY ? y0 + 1 : y0;
      final ax = sx - x0, ay = sy - y0;
      final i00 = (y0 * W + x0) * 3, i10 = (y0 * W + x1) * 3, i01 = (y1 * W + x0) * 3, i11 = (y1 * W + x1) * 3;
      final o = (y * ow + x) * 3;
      for (var c = 0; c < 3; c++) {
        final top = src[i00 + c] + (src[i10 + c] - src[i00 + c]) * ax;
        final bottom = src[i01 + c] + (src[i11 + c] - src[i01 + c]) * ax;
        out[o + c] = (top + (bottom - top) * ay).round();
      }
    }
  }
  var result = img.Image.fromBytes(width: ow, height: oh, bytes: out.buffer, numChannels: 3);
  result = applyFilter(result, job.filter);
  final turns = job.quarterTurns % 4;
  if (turns != 0) result = img.copyRotate(result, angle: turns * 90);
  await File(job.target).writeAsBytes(img.encodeJpg(result, quality: 88));
  return job.target;
}

/// Dreht ein schon fertiges Bild (etwa vom System-Scanner) und speichert es als JPEG.
Future<String> rotateImage((String, String, int) args) async {
  final (source, target, quarterTurns) = args;
  var image = img.decodeImage(await File(source).readAsBytes());
  if (image == null) throw const FormatException('unreadable image');
  image = img.bakeOrientation(image);
  if (quarterTurns % 4 != 0) image = img.copyRotate(image, angle: (quarterTurns % 4) * 90);
  await File(target).writeAsBytes(img.encodeJpg(image, quality: 88));
  return target;
}

img.Image applyFilter(img.Image image, ScanFilter filter) {
  switch (filter) {
    case ScanFilter.color:
      return _stretch(image, gray: false);
    case ScanFilter.gray:
      return _stretch(img.grayscale(image), gray: true);
    case ScanFilter.document:
      return _whiten(img.grayscale(image));
  }
}

/// Tonwertkorrektur: dunkelste 1 % auf Schwarz, hellste 1 % auf Weiß – gegen flaue, graue Fotos.
img.Image _stretch(img.Image image, {required bool gray}) {
  final bytes = image.getBytes(order: img.ChannelOrder.rgb);
  final histogram = List<int>.filled(256, 0);
  for (var i = 0; i < bytes.length; i += 3) {
    histogram[(bytes[i] * 299 + bytes[i + 1] * 587 + bytes[i + 2] * 114) ~/ 1000]++;
  }
  final total = bytes.length ~/ 3;
  var low = 0, high = 255, acc = 0;
  for (var i = 0; i < 256; i++) {
    acc += histogram[i];
    if (acc > total * 0.01) {
      low = i;
      break;
    }
  }
  acc = 0;
  for (var i = 255; i >= 0; i--) {
    acc += histogram[i];
    if (acc > total * 0.01) {
      high = i;
      break;
    }
  }
  if (high - low < 30) return image;
  final lut = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    lut[i] = (((i - low) * 255) / (high - low)).round().clamp(0, 255);
  }
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = lut[bytes[i]];
  }
  return img.Image.fromBytes(width: image.width, height: image.height, bytes: bytes.buffer, numChannels: 3);
}

/// „Dokument“: Hintergrund (Papier mit Schatten und Farbstich) wird gleichmäßig weiß, Schrift bleibt dunkel und
/// kräftig. Der Hintergrund wird je Bildbereich aus einer stark verkleinerten, weichgezeichneten Fassung geschätzt.
img.Image _whiten(img.Image image) {
  final w = image.width, h = image.height;
  final bytes = image.getBytes(order: img.ChannelOrder.rgb);
  const cell = 24;
  final bw = math.max(1, w ~/ cell), bh = math.max(1, h ~/ cell);
  // Hintergrundhelligkeit: das Maximum in jedem Block (Papier ist das Hellste), dann geglättet
  var background = Float64List(bw * bh);
  for (var by = 0; by < bh; by++) {
    for (var bx = 0; bx < bw; bx++) {
      var maxV = 0;
      final x0 = bx * w ~/ bw, x1 = (bx + 1) * w ~/ bw, y0 = by * h ~/ bh, y1 = (by + 1) * h ~/ bh;
      for (var y = y0; y < y1; y += 2) {
        for (var x = x0; x < x1; x += 2) {
          final v = bytes[(y * w + x) * 3];
          if (v > maxV) maxV = v;
        }
      }
      background[by * bw + bx] = maxV.toDouble();
    }
  }
  for (var pass = 0; pass < 2; pass++) {
    final next = Float64List(bw * bh);
    for (var by = 0; by < bh; by++) {
      for (var bx = 0; bx < bw; bx++) {
        var sum = 0.0, n = 0;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            final x = bx + dx, y = by + dy;
            if (x < 0 || y < 0 || x >= bw || y >= bh) continue;
            sum += background[y * bw + x];
            n++;
          }
        }
        next[by * bw + bx] = sum / n;
      }
    }
    background = next;
  }
  for (var y = 0; y < h; y++) {
    final fy = ((y + 0.5) / h * bh - 0.5).clamp(0.0, bh - 1.0);
    final y0 = fy.floor(), y1 = math.min(y0 + 1, bh - 1);
    final ay = fy - y0;
    for (var x = 0; x < w; x++) {
      final fx = ((x + 0.5) / w * bw - 0.5).clamp(0.0, bw - 1.0);
      final x0 = fx.floor(), x1 = math.min(x0 + 1, bw - 1);
      final ax = fx - x0;
      final top = background[y0 * bw + x0] + (background[y0 * bw + x1] - background[y0 * bw + x0]) * ax;
      final bottom = background[y1 * bw + x0] + (background[y1 * bw + x1] - background[y1 * bw + x0]) * ax;
      final bg = math.max(40.0, top + (bottom - top) * ay);
      final i = (y * w + x) * 3;
      // relativ zum Hintergrund, dann Kontrast anheben: Papier → weiß, Schrift → dunkel
      var v = bytes[i] / bg;
      v = ((v - 0.25) / 0.65).clamp(0.0, 1.0);
      v = math.pow(v, 1.6).toDouble();
      final out = (v * 255).round();
      bytes[i] = out;
      bytes[i + 1] = out;
      bytes[i + 2] = out;
    }
  }
  return img.Image.fromBytes(width: w, height: h, bytes: bytes.buffer, numChannels: 3);
}

/// Die 3×3-Homographie (als 8 Werte, h33 = 1), die die vier Punkte [from] auf [to] abbildet.
List<double> homography(List<Pt> from, List<Pt> to) {
  // Gleichungssystem A·h = b mit 8 Unbekannten
  final a = List.generate(8, (_) => List<double>.filled(9, 0));
  for (var i = 0; i < 4; i++) {
    final (x, y) = (from[i].x, from[i].y);
    final (u, v) = (to[i].x, to[i].y);
    a[2 * i]
      ..[0] = x
      ..[1] = y
      ..[2] = 1
      ..[6] = -u * x
      ..[7] = -u * y
      ..[8] = u;
    a[2 * i + 1]
      ..[3] = x
      ..[4] = y
      ..[5] = 1
      ..[6] = -v * x
      ..[7] = -v * y
      ..[8] = v;
  }
  // Gauß-Elimination mit Spaltenpivotsuche
  for (var col = 0; col < 8; col++) {
    var pivot = col;
    for (var r = col + 1; r < 8; r++) {
      if (a[r][col].abs() > a[pivot][col].abs()) pivot = r;
    }
    final tmp = a[col];
    a[col] = a[pivot];
    a[pivot] = tmp;
    final p = a[col][col];
    if (p.abs() < 1e-12) throw StateError('degenerate quad');
    for (var c = col; c < 9; c++) {
      a[col][c] /= p;
    }
    for (var r = 0; r < 8; r++) {
      if (r == col) continue;
      final f = a[r][col];
      if (f == 0) continue;
      for (var c = col; c < 9; c++) {
        a[r][c] -= f * a[col][c];
      }
    }
  }
  return [for (var r = 0; r < 8; r++) a[r][8]];
}
