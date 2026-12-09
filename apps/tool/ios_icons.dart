// Erzeugt App-Symbol und Startbild der iOS-Fassung aus assets/images/logo.svg:
//   ios/Runner/Assets.xcassets/AppIcon.appiconset     – vollflächig und ohne Transparenz (die Ecken rundet iOS selbst)
//   ios/Runner/Assets.xcassets/LaunchImage.imageset   – das Logo, wie es die App beim Start in der Bildmitte zeigt
// Aufruf auf einem Mac (das Rastern übernimmt das Bordwerkzeug sips):  dart run tool/ios_icons.dart

import 'dart:convert';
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

Future<void> main() async {
  final logo = File('assets/images/logo.svg');
  if (!logo.existsSync()) throw StateError('Bitte im Ordner der App aufrufen (assets/images/logo.svg fehlt).');
  final temp = await Directory.systemTemp.createTemp('aidocuments-icons');
  try {
    // App-Symbol: Hintergrund bis in die Ecken; der App Store lehnt Symbole mit Alphakanal ab, daher nur RGB
    final square = File('${temp.path}/square.svg')..writeAsStringSync(logo.readAsStringSync().replaceFirst(' rx="8"', ''));
    const icons = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
    final contents = jsonDecode(File('$icons/Contents.json').readAsStringSync()) as Map<String, dynamic>;
    final sizes = <String, int>{};
    for (final entry in (contents['images'] as List).cast<Map<String, dynamic>>()) {
      final points = double.parse((entry['size'] as String).split('x').first);
      final scale = int.parse((entry['scale'] as String).replaceAll('x', ''));
      sizes[entry['filename'] as String] = (points * scale).round();
    }
    for (final MapEntry(key: name, value: size) in sizes.entries) {
      final opaque = img.decodePng(await _render(square, size, temp))!.convert(numChannels: 3);
      File('$icons/$name').writeAsBytesSync(img.encodePng(opaque));
    }

    // Startbild: 56 Punkte wie das Logo, das die App danach selbst zeigt (Root, Phase.starting)
    const launch = 'ios/Runner/Assets.xcassets/LaunchImage.imageset';
    for (final (name, size) in [('LaunchImage.png', 56), ('LaunchImage@2x.png', 112), ('LaunchImage@3x.png', 168)]) {
      File('$launch/$name').writeAsBytesSync(await _render(logo, size, temp));
    }
    stdout.writeln('App-Symbol (${sizes.length} Größen) und Startbild für iOS erzeugt.');
  } finally {
    await temp.delete(recursive: true);
  }
}
