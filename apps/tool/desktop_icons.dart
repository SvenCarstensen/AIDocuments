// Erzeugt die App-Symbole der Desktop-Fassungen aus assets/images/logo.svg:
//   macOS   – macos/Runner/Assets.xcassets/AppIcon.appiconset (mit dem dort üblichen Rand um das Symbol)
//   Windows – windows/runner/resources/app_icon.ico
//   Linux   – linux/runner/resources/app_icon.png
// Aufruf auf einem Mac (das Rastern übernimmt das Bordwerkzeug sips):  dart run tool/desktop_icons.dart

import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

Future<Uint8List> _render(File svg, int size, Directory temp) async {
  final out = File('${temp.path}/${svg.uri.pathSegments.last}-$size.png');
  final result = await Process.run('sips', ['-s', 'format', 'png', '-z', '$size', '$size', svg.path, '--out', out.path]);
  if (result.exitCode != 0 || !out.existsSync()) {
    throw StateError('sips konnte ${svg.path} nicht in $size px rastern: ${result.stderr}');
  }
  return out.readAsBytes();
}

/// Ein Bild als Eintrag einer ICO-Datei: unkomprimiert (32 Bit BGRA, von unten nach oben) mit Transparenzmaske.
Uint8List _icoBitmap(Uint8List png) {
  final image = img.decodePng(png)!.convert(numChannels: 4);
  final w = image.width, h = image.height;
  final maskStride = ((w + 31) ~/ 32) * 4;
  final data = ByteData(40 + w * h * 4 + maskStride * h);
  data.setUint32(0, 40, Endian.little); // Größe des Kopfes
  data.setInt32(4, w, Endian.little);
  data.setInt32(8, h * 2, Endian.little); // Bild und Maske übereinander
  data.setUint16(12, 1, Endian.little);
  data.setUint16(14, 32, Endian.little);
  data.setUint32(20, w * h * 4 + maskStride * h, Endian.little);
  for (var y = 0; y < h; y++) {
    final row = h - 1 - y;
    for (var x = 0; x < w; x++) {
      final p = image.getPixel(x, y);
      final offset = 40 + (row * w + x) * 4;
      data.setUint8(offset, p.b.toInt());
      data.setUint8(offset + 1, p.g.toInt());
      data.setUint8(offset + 2, p.r.toInt());
      data.setUint8(offset + 3, p.a.toInt());
      if (p.a == 0) {
        final mask = 40 + w * h * 4 + row * maskStride + x ~/ 8;
        data.setUint8(mask, data.getUint8(mask) | (0x80 >> (x % 8)));
      }
    }
  }
  return data.buffer.asUint8List();
}

/// ICO-Datei: kleine Größen als Bitmap, 256 px als PNG – so erwartet es der Ressourcen-Compiler von Windows.
Uint8List _ico(Map<int, Uint8List> pngs) {
  final entries = [for (final e in pngs.entries) (size: e.key, bytes: e.key >= 256 ? e.value : _icoBitmap(e.value))];
  final out = BytesBuilder();
  final header = ByteData(6 + 16 * entries.length);
  header.setUint16(2, 1, Endian.little); // Art: Symbol
  header.setUint16(4, entries.length, Endian.little);
  var offset = header.lengthInBytes;
  for (var i = 0; i < entries.length; i++) {
    final e = entries[i], at = 6 + 16 * i;
    header.setUint8(at, e.size >= 256 ? 0 : e.size);
    header.setUint8(at + 1, e.size >= 256 ? 0 : e.size);
    header.setUint16(at + 4, 1, Endian.little);
    header.setUint16(at + 6, 32, Endian.little);
    header.setUint32(at + 8, e.bytes.length, Endian.little);
    header.setUint32(at + 12, offset, Endian.little);
    offset += e.bytes.length;
  }
  out.add(header.buffer.asUint8List());
  for (final e in entries) {
    out.add(e.bytes);
  }
  return out.toBytes();
}

Future<void> main() async {
  final logo = File('assets/images/logo.svg');
  if (!logo.existsSync()) throw StateError('Bitte im Ordner der App aufrufen (assets/images/logo.svg fehlt).');
  final temp = await Directory.systemTemp.createTemp('aidocuments-icons');
  try {
    // macOS: das abgerundete Quadrat füllt 824 von 1024 Punkten, der Rest bleibt frei
    final inner = logo.readAsStringSync().replaceAll(RegExp(r'<\/?svg[^>]*>'), '').replaceFirst('rx="8"', 'rx="7.2"');
    final padded = File('${temp.path}/macos.svg')
      ..writeAsStringSync('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">'
          '<g transform="translate(100 100) scale(25.75)">$inner</g></svg>');
    for (final size in [16, 32, 64, 128, 256, 512, 1024]) {
      File('macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_$size.png')
          .writeAsBytesSync(await _render(padded, size, temp));
    }

    File('windows/runner/resources/app_icon.ico').writeAsBytesSync(_ico({
      for (final size in [256, 64, 48, 32, 24, 16]) size: await _render(logo, size, temp),
    }));

    File('linux/runner/resources/app_icon.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(await _render(logo, 256, temp));
    stdout.writeln('App-Symbole für macOS, Windows und Linux erzeugt.');
  } finally {
    await temp.delete(recursive: true);
  }
}
