// Dokumente mit der Kamera erfassen – eine oder viele Seiten, die zusammen ein Dokument werden.
//
// Zwei Wege:
//  • Foto aufnehmen: die App erkennt die Blattecken, der Benutzer kann sie verschieben, dann entzerrt die App das
//    Bild (Trapezkorrektur über eine Homographie) und bereitet es auf (Farbe, Graustufen, Dokument).
//  • Automatischer Scanner des Systems (VisionKit auf iOS, ML Kit auf Android) mit eigener Kantenerkennung.
// Die Seiten lassen sich umsortieren, drehen, neu zuschneiden und löschen. Zurückgegeben werden JPEG-Dateien, deren
// Namen die Reihenfolge tragen – der Server fasst sie in dieser Reihenfolge zu einem PDF zusammen.

import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/i18n.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'crop_screen.dart';
import 'perspective.dart';

class _Page {
  _Page({required this.result, this.photo, this.width = 0, this.height = 0, this.corners = defaultCorners, this.filter = ScanFilter.color, this.detected = false, this.original});

  /// Das ausgerichtete Foto, aus dem die Seite entzerrt wird – null bei Seiten des System-Scanners.
  final String? photo;
  final int width, height;
  List<Pt> corners;
  ScanFilter filter;
  bool detected;

  /// Bild des System-Scanners (schon zugeschnitten), Grundlage fürs Drehen.
  final String? original;
  int turns = 0;

  /// Die fertige Seite.
  String result;
  final key = UniqueKey();
}

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});
  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _pages = <_Page>[];
  Directory? _dir;
  int _counter = 0;
  String? _busy;
  ScanFilter _filter = ScanFilter.document;

  @override
  void initState() {
    super.initState();
    _setup();
  }

  @override
  void dispose() {
    // Fotos und Zwischenstufen nicht liegen lassen – die fertigen Seiten liegen in einem eigenen Ordner
    // (siehe _finish), den der Aufrufer nach dem Hochladen löscht.
    _dir?.delete(recursive: true).ignore();
    super.dispose();
  }

  /// Löscht eine Datei, die die Kamera, die Fotoauswahl oder der System-Scanner im Zwischenspeicher der App
  /// abgelegt hat, sobald sie übernommen ist. Dateien außerhalb des Zwischenspeichers bleiben unberührt.
  Future<void> _dropTemporary(String path) async {
    try {
      final temp = (await getTemporaryDirectory()).resolveSymbolicLinksSync();
      final file = File(path);
      if (await file.exists() && file.resolveSymbolicLinksSync().startsWith(temp)) await file.delete();
    } catch (_) {}
  }

  Future<void> _setup() async {
    final temp = await getTemporaryDirectory();
    final root = Directory('${temp.path}/scans');
    // Reste früherer Scans (älter als einen Tag) wegräumen
    if (await root.exists()) {
      final limit = DateTime.now().subtract(const Duration(days: 1));
      await for (final entry in root.list()) {
        try {
          if ((await entry.stat()).modified.isBefore(limit)) await entry.delete(recursive: true);
        } catch (_) {}
      }
    }
    final dir = await Directory('${root.path}/${DateTime.now().millisecondsSinceEpoch}').create(recursive: true);
    final saved = (await SharedPreferences.getInstance()).getString('scan.filter');
    if (!mounted) return;
    setState(() {
      _dir = dir;
      if (saved != null) _filter = ScanFilter.values.firstWhere((f) => f.name == saved, orElse: () => _filter);
    });
  }

  String _file(String prefix) => '${_dir!.path}/$prefix-${_counter++}.jpg';

  Future<T?> _working<T>(String label, Future<T> Function() task) async {
    setState(() => _busy = label);
    try {
      return await task();
    } catch (e) {
      if (mounted) showError(context, e);
      return null;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // ---------- Aufnehmen ----------

  Future<void> _capture() async {
    while (mounted) {
      final XFile? shot;
      try {
        shot = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 95, requestFullMetadata: false);
      } on PlatformException catch (e) {
        // kein Zugriff erlaubt oder keine Kamera (Simulator)
        if (mounted) {
          showMessage(context, e.code == 'camera_access_denied' ? t('app.scan.noCamera') : t('app.scan.cameraUnavailable'),
              error: true);
        }
        return;
      }
      if (shot == null || !mounted) return;
      final next = await _addPhoto(shot.path, allowNext: true);
      if (next != true) return;
    }
  }

  Future<void> _fromGallery() async {
    final List<XFile> picked;
    try {
      picked = await ImagePicker().pickMultiImage(imageQuality: 95, requestFullMetadata: false);
    } on PlatformException catch (e) {
      if (mounted) showMessage(context, e.message ?? e.code, error: true);
      return;
    }
    for (final shot in picked) {
      if (!mounted) return;
      final added = await _addPhoto(shot.path, allowNext: false);
      if (added == null) return;
    }
  }

  /// Bereitet ein Foto vor, lässt die Ecken festlegen und entzerrt es. Rückgabe: ob gleich die nächste Seite
  /// folgen soll; null, wenn abgebrochen.
  Future<bool?> _addPhoto(String path, {required bool allowNext}) async {
    final prepared = await _working(t('app.scan.preparing'), () => compute(prepareImage, (path, _file('photo'))));
    await _dropTemporary(path);
    if (prepared == null || !mounted) return null;
    final crop = await Navigator.push<CropResult>(
      context,
      MaterialPageRoute(
        builder: (_) => CropScreen(
          path: prepared.path,
          width: prepared.width,
          height: prepared.height,
          corners: prepared.corners,
          detected: prepared.detected,
          filter: _filter,
          allowNext: allowNext,
        ),
      ),
    );
    if (crop == null || !mounted) return null;
    _rememberFilter(crop.filter);
    final page = _Page(
      result: '',
      photo: prepared.path,
      width: prepared.width,
      height: prepared.height,
      corners: crop.corners,
      filter: crop.filter,
      detected: prepared.detected,
    );
    final ok = await _render(page);
    if (!ok || !mounted) return null;
    setState(() => _pages.add(page));
    return crop.next;
  }

  void _rememberFilter(ScanFilter filter) {
    _filter = filter;
    SharedPreferences.getInstance().then((p) => p.setString('scan.filter', filter.name));
  }

  /// Rechnet die Seite (neu): Trapezkorrektur, Aufbereitung, Drehung.
  Future<bool> _render(_Page page) async {
    final target = _file('page');
    final done = await _working(t('app.scan.straightening'), () async {
      if (page.photo != null) {
        return compute(warpImage,
            (source: page.photo!, target: target, corners: page.corners, filter: page.filter, quarterTurns: page.turns));
      }
      return compute(rotateImage, (page.original!, target, page.turns));
    });
    if (done == null) return false;
    page.result = done;
    return true;
  }

  Future<void> _systemScanner() async {
    try {
      final result = await CunningDocumentScanner.scanDocuments(
        noOfPages: 100,
        output: ScanOutput.images,
        androidScannerMode: AndroidScannerMode.full,
        iosScannerOptions: IosScannerOptions(imageFormat: IosImageFormat.jpg, jpgCompressionQuality: 0.85),
      );
      if (result == null || result.images.isEmpty || !mounted) return;
      final pages = <_Page>[];
      for (final image in result.images) {
        final copy = await File(image).copy(_file('scanned'));
        await _dropTemporary(image);
        pages.add(_Page(result: copy.path, original: copy.path));
      }
      setState(() => _pages.addAll(pages));
    } on CunningDocumentScannerException catch (e) {
      if (mounted) showMessage(context, e.code == 'permission_denied' ? t('app.scan.noCamera') : e.message, error: true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  // ---------- Seiten bearbeiten ----------

  Future<void> _recrop(_Page page) async {
    final crop = await Navigator.push<CropResult>(
      context,
      MaterialPageRoute(
        builder: (_) => CropScreen(
          path: page.photo!,
          width: page.width,
          height: page.height,
          corners: page.corners,
          detected: page.detected,
          filter: page.filter,
          allowNext: false,
        ),
      ),
    );
    if (crop == null || !mounted) return;
    _rememberFilter(crop.filter);
    page
      ..corners = crop.corners
      ..filter = crop.filter;
    if (await _render(page) && mounted) setState(() {});
  }

  Future<void> _rotate(_Page page) async {
    page.turns = (page.turns + 1) % 4;
    if (await _render(page) && mounted) setState(() {});
  }

  Future<void> _remove(_Page page) async {
    final ok = await confirm(context,
        title: t('app.scan.removeTitle'), text: t('app.scan.removeText'), confirmLabel: t('common.delete'), danger: true);
    if (ok && mounted) setState(() => _pages.remove(page));
  }

  /// Die fertigen Seiten in der gewählten Reihenfolge, mit fortlaufenden Namen.
  Future<void> _finish() async {
    final files = await _working(t('app.scan.finishing'), () async {
      final out = await Directory('${_dir!.parent.path}/upload-${DateTime.now().millisecondsSinceEpoch}').create();
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final stamp = '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}';
      return [
        for (var i = 0; i < _pages.length; i++)
          await File(_pages[i].result).copy('${out.path}/scan_${stamp}_p${(i + 1).toString().padLeft(3, '0')}.jpg'),
      ];
    });
    if (files != null && mounted) Navigator.pop(context, files);
  }

  Future<bool> _confirmLeave() async {
    if (_pages.isEmpty) return true;
    return confirm(context,
        title: t('app.scan.discardTitle'),
        text: t('app.scan.discardText', {'count': _pages.length}),
        confirmLabel: t('app.scan.discard'),
        danger: true);
  }

  // ---------- Oberfläche ----------

  @override
  Widget build(BuildContext context) {
    final busy = _busy != null || _dir == null;
    return PopScope(
      canPop: _pages.isEmpty && _busy == null,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy != null) return;
        if (await _confirmLeave() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_pages.isEmpty ? t('app.scan.title') : t('app.scan.pages', {'count': _pages.length})),
          actions: [
            if (_pages.isNotEmpty)
              PopupMenuButton<String>(
                enabled: !busy,
                onSelected: (v) => v == 'gallery' ? _fromGallery() : _systemScanner(),
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'gallery', child: Text(t('app.scan.fromGallery'))),
                  PopupMenuItem(value: 'system', child: Text(t('app.scan.systemScanner'))),
                ],
              ),
          ],
        ),
        body: Stack(children: [
          _pages.isEmpty ? _start(busy) : _list(busy),
          if (_busy != null)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black38,
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
                        const SizedBox(width: 16),
                        Text(_busy!),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ]),
        bottomNavigationBar: _pages.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: Row(children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: busy ? null : _capture,
                        icon: const Icon(Icons.add_a_photo_outlined),
                        label: Text(t('app.scan.addPage')),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy ? null : _finish,
                        icon: const Icon(Icons.cloud_upload_outlined),
                        label: Text(t('app.scan.upload')),
                      ),
                    ),
                  ]),
                ),
              ),
      ),
    );
  }

  Widget _start(bool busy) => ListView(padding: const EdgeInsets.all(20), children: [
        const SizedBox(height: 12),
        Icon(Icons.document_scanner_outlined, size: 56, color: context.colors.primary),
        const SizedBox(height: 16),
        Text(t('app.scan.intro'), textAlign: TextAlign.center, style: TextStyle(color: context.colors.onSurfaceVariant)),
        const SizedBox(height: 28),
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: busy ? null : _capture,
          icon: const Icon(Icons.photo_camera_outlined),
          label: Text(t('app.scan.takePhoto')),
        ),
        const SizedBox(height: 6),
        Text(t('app.scan.takePhotoHint'),
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant)),
        const SizedBox(height: 18),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: busy ? null : _systemScanner,
          icon: const Icon(Icons.auto_awesome_outlined),
          label: Text(t('app.scan.systemScanner')),
        ),
        const SizedBox(height: 6),
        Text(t('app.scan.systemScannerHint'),
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant)),
        const SizedBox(height: 18),
        TextButton.icon(
          onPressed: busy ? null : _fromGallery,
          icon: const Icon(Icons.photo_library_outlined),
          label: Text(t('app.scan.fromGallery')),
        ),
      ]);

  Widget _list(bool busy) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Text(t('app.scan.listHint'), style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant)),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
            itemCount: _pages.length,
            onReorderItem: (from, to) => setState(() {
              _pages.insert(to, _pages.removeAt(from));
            }),
            itemBuilder: (context, index) {
              final page = _pages[index];
              return Card(
                key: page.key,
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(children: [
                    GestureDetector(
                      onTap: () => _preview(page),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          width: 84,
                          height: 112,
                          color: context.colors.surfaceContainerHighest,
                          child: Image.file(File(page.result), fit: BoxFit.contain, cacheHeight: 340, gaplessPlayback: true),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t('pages.page', {'number': index + 1}), style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Wrap(spacing: 0, children: [
                          if (page.photo != null)
                            IconButton(
                              tooltip: t('app.scan.recrop'),
                              icon: const Icon(Icons.crop),
                              onPressed: busy ? null : () => _recrop(page),
                            ),
                          IconButton(
                            tooltip: t('pages.rotate'),
                            icon: const Icon(Icons.rotate_right),
                            onPressed: busy ? null : () => _rotate(page),
                          ),
                          IconButton(
                            tooltip: t('pages.remove'),
                            icon: Icon(Icons.delete_outline, color: context.tones.danger),
                            onPressed: busy ? null : () => _remove(page),
                          ),
                        ]),
                      ]),
                    ),
                    ReorderableDragStartListener(
                      index: index,
                      child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle)),
                    ),
                  ]),
                ),
              );
            },
          ),
        ),
      ]);

  void _preview(_Page page) => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
            body: InteractiveViewer(
              maxScale: 6,
              child: Center(child: Image.file(File(page.result))),
            ),
          ),
        ),
      );
}
