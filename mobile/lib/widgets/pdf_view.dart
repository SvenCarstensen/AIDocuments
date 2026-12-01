// PDF-Ansicht: die Datei wird mit der Sitzung geladen, zwischengespeichert und mit pdfrx angezeigt –
// eingebettet in der Dokumentansicht und als Vollbild.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/widgets.dart';

final _files = <String, Future<File>>{};

/// Lädt eine PDF-Datei des Servers einmal je Fassung ([stamp]) in den Zwischenspeicher.
Future<File> cachedPdf(String path, String stamp, String name) {
  final key = '$path|$stamp';
  return _files.putIfAbsent(key, () async {
    try {
      return await api.download(path, name);
    } catch (e) {
      _files.remove(key);
      rethrow;
    }
  });
}

class PdfPreview extends StatelessWidget {
  const PdfPreview({super.key, required this.doc, this.height});
  final Doc doc;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final stamp = doc.modifiedAt ?? doc.processedAt ?? doc.createdAt;
    final h = height ?? MediaQuery.sizeOf(context).height * 0.55;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: h,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Stack(children: [
          PdfFileView(path: api.filePath(doc.id), stamp: stamp, name: '${doc.id}.pdf'),
          Positioned(
            right: 8,
            bottom: 8,
            child: FloatingActionButton.small(
              heroTag: 'pdf-${doc.id}',
              tooltip: t('app.pdf.fullscreen'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PdfScreen(title: doc.title, path: api.filePath(doc.id), stamp: stamp, name: '${doc.title}.pdf'),
                ),
              ),
              child: const Icon(Icons.fullscreen),
            ),
          ),
        ]),
      ),
    );
  }
}

class PdfFileView extends StatelessWidget {
  const PdfFileView({super.key, required this.path, required this.stamp, required this.name});
  final String path;
  final String stamp;
  final String name;

  @override
  Widget build(BuildContext context) => FutureBuilder<File>(
        key: ValueKey('$path|$stamp'),
        future: cachedPdf(path, stamp, name),
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: ErrorView(snapshot.error));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          return PdfViewer.file(
            snapshot.data!.path,
            params: PdfViewerParams(
              backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
              margin: 8,
              loadingBannerBuilder: (context, bytesDownloaded, totalBytes) =>
                  const Center(child: CircularProgressIndicator()),
            ),
          );
        },
      );
}

class PdfScreen extends StatelessWidget {
  const PdfScreen({super.key, required this.title, required this.path, required this.stamp, required this.name});
  final String title;
  final String path;
  final String stamp;
  final String name;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              tooltip: t('document.download'),
              icon: const Icon(Icons.ios_share),
              onPressed: () async {
                try {
                  final file = await cachedPdf(path, stamp, name);
                  await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'application/pdf')]));
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
            ),
          ],
        ),
        body: PdfFileView(path: path, stamp: stamp, name: name),
      );
}
