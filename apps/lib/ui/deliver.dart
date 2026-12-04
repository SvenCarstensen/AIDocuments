// Eine Datei oder einen Text aus der App herausgeben: am Telefon über das Teilen-Menü des Systems,
// am Desktop mit „Speichern unter“.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../core/i18n.dart';
import '../core/platform.dart';
import 'widgets.dart';

/// Das Symbol zur Aktion: Teilen am Telefon, Herunterladen am Desktop.
IconData get deliverIcon => isDesktop ? Icons.download_outlined : Icons.ios_share;

String _safeName(String name) => name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();

Future<void> _saveAs(BuildContext context, String name, List<int> bytes, String mimeType) async {
  final saved = await FilePicker.saveFile(
    fileName: _safeName(name),
    bytes: bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
    mimeType: mimeType,
  );
  if (saved == null || !context.mounted) return; // abgebrochen
  showMessage(context, t('app.desktop.saved'), description: saved.scheme == 'file' ? saved.toFilePath() : null);
}

/// Gibt eine heruntergeladene Datei weiter; [name] ist der Dateiname, den „Speichern unter“ vorschlägt.
Future<void> deliverFile(
  BuildContext context,
  File file, {
  required String name,
  required String mimeType,
  String? subject,
}) async {
  if (isDesktop) {
    final bytes = await file.readAsBytes();
    if (context.mounted) await _saveAs(context, name, bytes, mimeType);
  } else {
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: mimeType)], subject: subject));
  }
}

/// Gibt einen Text weiter – am Desktop als Textdatei [name].
Future<void> deliverText(BuildContext context, String text, {required String name, String? subject}) async {
  if (isDesktop) {
    await _saveAs(context, name, utf8.encode(text), 'text/plain');
  } else {
    await SharePlus.instance.share(ShareParams(text: text, subject: subject));
  }
}
