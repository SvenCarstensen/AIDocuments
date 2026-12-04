// Dokumente hinzufügen: scannen (Kamera, mit Trapezkorrektur), Fotos oder Dateien wählen, hochladen –
// das Ergebnis in einer Meldung zusammengefasst, wie useUpload in der Web-Oberfläche.
// Am Desktop: Dateien wählen oder in das Fenster ziehen (siehe drop_zone.dart).

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/platform.dart';
import '../core/session.dart';
import '../scan/scan_screen.dart';
import '../ui/widgets.dart';

const _extensions = ['pdf', 'jpg', 'jpeg', 'png', 'heic', 'heif', 'xml'];
bool _isImage(File file) => RegExp(r'\.(jpe?g|png|hei[cf])$', caseSensitive: false).hasMatch(file.path);
bool _isSupported(File file) =>
    RegExp(r'\.(pdf|jpe?g|png|hei[cf]|xml)$', caseSensitive: false).hasMatch(file.path);

/// So viele Fotos und Bytes nimmt der Server in einer Anfrage zum Zusammenfassen an.
const _maxCombinedPhotos = 100;
const _maxCombinedBytes = 240 * 1024 * 1024;

/// Dokumente hinzufügen – am Telefon mit Auswahl der Quelle.
Future<void> showAddMenu(BuildContext context, {String area = ''}) async {
  // Am Desktop gibt es weder Kamera noch Mediathek – dort gleich die Dateiauswahl
  final choice = isDesktop ? 'files' : await _chooseSource(context);
  if (!context.mounted || choice == null) return;
  switch (choice) {
    case 'scan':
      final pages = await Navigator.push<List<File>>(context, MaterialPageRoute(builder: (_) => const ScanScreen()));
      if (pages == null || pages.isEmpty) return;
      try {
        // gescannte Seiten sind immer ein Dokument
        if (context.mounted) await uploadFiles(context, pages, area: area, combine: pages.length > 1);
      } finally {
        // die Seiten liegen nur für das Hochladen im Zwischenspeicher
        await pages.first.parent.delete(recursive: true).catchError((_) => pages.first.parent);
      }
    case 'photos':
      final picked = await ImagePicker().pickMultiImage(imageQuality: 90);
      if (picked.isEmpty || !context.mounted) return;
      final files = picked.map((x) => File(x.path)).toList();
      try {
        await receiveFiles(context, files, area: area);
      } finally {
        // Kopien der Fotoauswahl im Zwischenspeicher der App – die Originale in der Mediathek bleiben
        for (final f in files) {
          await _deleteIfTemporary(f);
        }
      }
    case 'files':
      final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _extensions);
      final files = [for (final f in picked) if (f.path != null) File(f.path!)];
      if (files.isEmpty || !context.mounted) return;
      try {
        await receiveFiles(context, files, area: area);
      } finally {
        // Android legt gewählte Dateien als Kopie im Zwischenspeicher ab
        await FilePicker.clearTemporaryFiles().catchError((_) => null);
      }
  }
}

/// Auswahl im Hochladen-Menü: scannen, Fotos oder Dateien.
Future<String?> _chooseSource(BuildContext context) => showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.document_scanner_outlined),
            title: Text(t('app.scan.title')),
            subtitle: Text(t('app.scan.menuHint')),
            onTap: () => Navigator.pop(context, 'scan'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(t('app.upload.photos')),
            onTap: () => Navigator.pop(context, 'photos'),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_outlined),
            title: Text(t('app.upload.files')),
            subtitle: Text(t('app.upload.filesHint')),
            onTap: () => Navigator.pop(context, 'files'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );

/// Löscht eine Datei nur, wenn sie im Zwischenspeicher der App liegt (Kopie der Fotoauswahl).
Future<void> _deleteIfTemporary(File file) async {
  try {
    final temp = (await getTemporaryDirectory()).resolveSymbolicLinksSync();
    if (await file.exists() && file.resolveSymbolicLinksSync().startsWith(temp)) await file.delete();
  } catch (_) {}
}

/// Mehrere Fotos auf einmal: fragen, ob sie die Seiten eines Dokuments sind.
Future<void> receiveFiles(BuildContext context, List<File> files, {String area = ''}) async {
  final photos = files.where((f) => _isSupported(f) && _isImage(f)).toList();
  var combine = false;
  if (photos.length > 1) {
    final total = photos.fold<int>(0, (sum, f) => sum + f.lengthSync());
    final possible = photos.length <= _maxCombinedPhotos && total <= _maxCombinedBytes;
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('upload.combine.title')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(t('upload.combine.text')),
          if (!possible) ...[const SizedBox(height: 12), Notice(t('upload.combine.tooMuch'), tone: Tone.warn)],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t('upload.combine.separate'))),
          FilledButton(
            onPressed: possible ? () => Navigator.pop(context, true) : null,
            child: Text(t('upload.combine.one')),
          ),
        ],
      ),
    );
    if (answer == null) return;
    combine = answer;
  }
  if (context.mounted) await uploadFiles(context, files, area: area, combine: combine);
}

/// Genau ein PDF und genau eine XML-Datei: meist dieselbe Rechnung – beide in dieselbe Anfrage.
List<File> _invoicePairFirst(List<File> files) {
  final pdfs = files.where((f) => f.path.toLowerCase().endsWith('.pdf')).toList();
  final xmls = files.where((f) => f.path.toLowerCase().endsWith('.xml')).toList();
  if (pdfs.length != 1 || xmls.length != 1) return files;
  return [pdfs.first, xmls.first, ...files.where((f) => f != pdfs.first && f != xmls.first)];
}

Future<void> uploadFiles(BuildContext context, List<File> files, {String area = '', bool combine = false}) async {
  final messenger = ScaffoldMessenger.of(context);
  final accepted = files.where(_isSupported).toList();
  final skipped = files.length - accepted.length;
  if (accepted.isEmpty) {
    showMessage(context, t('upload.onlyPdf'), error: true);
    return;
  }
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    duration: const Duration(minutes: 10),
    content: Row(children: [
      const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
      const SizedBox(width: 12),
      Expanded(
        child: Text(accepted.length == 1
            ? t('upload.uploadingFile', {'name': accepted.first.uri.pathSegments.last})
            : t('upload.uploadingFiles', {'count': accepted.length})),
      ),
    ]),
  ));
  try {
    final results = <UploadResult>[];
    final photos = combine ? (accepted.where(_isImage).toList()..sort((a, b) => a.path.compareTo(b.path))) : <File>[];
    final single = _invoicePairFirst(photos.length > 1 ? accepted.where((f) => !photos.contains(f)).toList() : accepted);
    if (photos.length > 1) results.addAll(await api.upload(photos, area: area, combine: true));
    // In Paketen senden, damit auch viele Dateien auf einmal das Anfragelimit nicht sprengen.
    for (var i = 0; i < single.length; i += 5) {
      results.addAll(await api.upload(single.sublist(i, (i + 5).clamp(0, single.length)), area: area));
    }
    final created = results.where((r) => r.outcome == 'CREATED').length;
    final duplicates = results.where((r) => r.outcome == 'DUPLICATE').length;
    final rejected = results.where((r) => r.outcome == 'REJECTED').length + skipped;
    final rejectedNote = rejected > 0 ? t('upload.rejected', {'count': rejected}) : null;
    final details = [if (duplicates > 0) t('upload.duplicates', {'count': duplicates}), ?rejectedNote];
    final areaNote = session.areas.length > 1
        ? t('upload.intoArea', {'area': session.areaNameById(area.isEmpty ? 'general' : area)})
        : null;
    messenger.hideCurrentSnackBar();
    if (!context.mounted) return;
    if (created > 0) {
      showMessage(context, t('upload.created', {'count': created}),
          description: [details.isEmpty ? t('upload.processingInBackground') : details.join(' · '), ?areaNote].join(' · '));
    } else if (duplicates > 0) {
      showMessage(context, t('upload.onlyDuplicates', {'count': duplicates}), description: rejectedNote);
    } else {
      final reason = results.length == 1 && skipped == 0 ? results.first.message : null;
      showMessage(context, t('upload.noneValid'), error: true, description: reason);
    }
    session.changed({Topic.documents, Topic.system, Topic.areas, Topic.history});
  } catch (e) {
    messenger.hideCurrentSnackBar();
    if (context.mounted) showMessage(context, t('upload.failed'), error: true, description: errorMessage(e));
  }
}
