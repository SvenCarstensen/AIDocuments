// Am Desktop: Dateien aus dem Dateimanager in das Fenster ziehen und damit hochladen –
// wie die Ablagefläche der Web-Oberfläche.

import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../ui/theme.dart';
import 'upload.dart';

class FileDropZone extends StatefulWidget {
  const FileDropZone({super.key, required this.area, required this.child});

  /// Der Bereich, in den hochgeladen wird (leer = der allgemeine) – erst beim Ablegen gefragt.
  final String Function() area;
  final Widget child;

  @override
  State<FileDropZone> createState() => _FileDropZoneState();
}

class _FileDropZoneState extends State<FileDropZone> {
  bool _dragging = false;

  /// Nur annehmen, solange die Seite vorn liegt – nicht hinter einem Dokument oder einem Dialog.
  bool get _active => ModalRoute.of(context)?.isCurrent ?? true;

  /// Ordner aufgelöst in die Dateien darin.
  Iterable<DropItem> _flatten(Iterable<DropItem> items) sync* {
    for (final item in items) {
      if (item is DropItemDirectory) {
        yield* _flatten(item.children);
      } else {
        yield item;
      }
    }
  }

  Future<void> _dropped(DropDoneDetails details) async {
    setState(() => _dragging = false);
    if (!_active) return;
    final items = _flatten(details.files).toList();
    if (items.isEmpty) return;
    // macOS (Sandbox): Dateien von außerhalb sind nur lesbar, solange der Zugriff geöffnet ist
    final bookmarks = [for (final item in items) if (item.extraAppleBookmark?.isNotEmpty ?? false) item.extraAppleBookmark!];
    for (final bookmark in bookmarks) {
      await DesktopDrop.instance.startAccessingSecurityScopedResource(bookmark: bookmark).catchError((_) => false);
    }
    try {
      if (mounted) await receiveFiles(context, [for (final item in items) File(item.path)], area: widget.area());
    } finally {
      for (final bookmark in bookmarks) {
        await DesktopDrop.instance.stopAccessingSecurityScopedResource(bookmark: bookmark).catchError((_) => false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => DropTarget(
        onDragEntered: (_) {
          if (_active) setState(() => _dragging = true);
        },
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: _dropped,
        child: Stack(children: [
          widget.child,
          if (_dragging) const Positioned.fill(child: IgnorePointer(child: _DropHint())),
        ]),
      );
}

class _DropHint extends StatelessWidget {
  const _DropHint();

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.88),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: context.tones.brandSoft.withValues(alpha: 0.7),
              border: Border.all(color: context.colors.primary, width: 2),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.upload_file_outlined, size: 48, color: context.colors.primary),
                    const SizedBox(height: 14),
                    Text(t('shell.dropzone.title'),
                        textAlign: TextAlign.center,
                        style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text(t('shell.dropzone.hint'),
                        textAlign: TextAlign.center, style: TextStyle(color: context.colors.onSurfaceVariant, height: 1.4)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}
