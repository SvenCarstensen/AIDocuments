// Bausteine, die überall vorkommen: Hinweise, Abzeichen, Schlagworte, Bilder vom Server, Lade- und Leerzustände.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import 'theme.dart';

enum Tone { neutral, brand, ok, warn, danger }

(Color, Color) toneColors(BuildContext context, Tone tone) {
  final tones = context.tones;
  return switch (tone) {
    Tone.neutral => (context.colors.surfaceContainerHighest, context.colors.onSurfaceVariant),
    Tone.brand => (tones.brandSoft, tones.brandInk),
    Tone.ok => (tones.okSoft, tones.ok),
    Tone.warn => (tones.warnSoft, tones.warn),
    Tone.danger => (tones.dangerSoft, tones.danger),
  };
}

class Logo extends StatelessWidget {
  const Logo({super.key, this.size = 32});
  final double size;
  @override
  Widget build(BuildContext context) => SvgPicture.asset('assets/images/logo.svg', width: size, height: size);
}

/// Hinweis in einem farbigen Kasten, optional mit Aktion.
class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.tone = Tone.brand, this.icon, this.action});
  final String text;
  final Tone tone;
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = toneColors(context, tone);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[Icon(icon, size: 18, color: fg), const SizedBox(width: 10)],
          Expanded(child: Text(text, style: TextStyle(color: fg, fontSize: 14, height: 1.4))),
          if (action != null) ...[const SizedBox(width: 8), action!],
        ],
      ),
    );
  }
}

class Pill extends StatelessWidget {
  const Pill(this.label, {super.key, this.tone = Tone.neutral, this.icon, this.spinning = false});
  final String label;
  final Tone tone;
  final IconData? icon;
  final bool spinning;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = toneColors(context, tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (spinning)
          Padding(
            padding: const EdgeInsets.only(right: 5),
            child: SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.6, color: fg)),
          )
        else if (icon != null)
          Padding(padding: const EdgeInsets.only(right: 4), child: Icon(icon, size: 12, color: fg)),
        Flexible(
          child: Text(label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.doc, {super.key});
  final Doc doc;
  @override
  Widget build(BuildContext context) => switch (doc.status) {
        DocumentStatus.PENDING => Pill(t('documents.status.pending'), spinning: true),
        DocumentStatus.PROCESSING => Pill(t('documents.status.processing'), tone: Tone.brand, spinning: true),
        DocumentStatus.FAILED => Pill(t('documents.status.failed'), tone: Tone.danger, icon: Icons.error_outline),
        DocumentStatus.TEXT_ONLY => Pill(t('documents.status.textOnly'), tone: Tone.warn),
        DocumentStatus.INDEXED => const SizedBox.shrink(),
      };
}

class TagChip extends StatelessWidget {
  const TagChip(this.tag, {super.key, this.active = false, this.count, this.onTap, this.onRemove});
  final String tag;
  final bool active;
  final int? count;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fg = active ? colors.onPrimary : colors.onSurfaceVariant;
    return Material(
      color: active ? colors.primary : colors.surfaceContainerHighest,
      shape: StadiumBorder(side: BorderSide(color: active ? colors.primary : colors.outlineVariant)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.only(left: 10, right: onRemove != null ? 4 : 10, top: 4, bottom: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: Text(tag,
                  overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: fg, fontWeight: FontWeight.w500)),
            ),
            if (count != null) ...[
              const SizedBox(width: 4),
              Text('$count', style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.7))),
            ],
            if (onRemove != null)
              InkWell(
                onTap: onRemove,
                customBorder: const CircleBorder(),
                child: Padding(padding: const EdgeInsets.all(2), child: Icon(Icons.close, size: 15, color: fg)),
              ),
          ]),
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.text, this.action});
  final IconData icon;
  final String title;
  final String? text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: context.tones.brandSoft, borderRadius: BorderRadius.circular(18)),
            child: Icon(icon, size: 30, color: context.tones.brandInk),
          ),
          const SizedBox(height: 16),
          Text(title, textAlign: TextAlign.center, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          if (text != null) ...[
            const SizedBox(height: 6),
            Text(text!, textAlign: TextAlign.center, style: TextStyle(color: context.colors.onSurfaceVariant)),
          ],
          if (action != null) ...[const SizedBox(height: 16), action!],
        ]),
      );
}

/// Karte mit Überschrift – für die Abschnitte der Dokumentansicht.
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, this.title, this.icon, this.trailing, required this.child, this.padding});
  final String? title;
  final IconData? icon;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: padding ?? const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(children: [
                  if (icon != null) ...[Icon(icon, size: 18, color: context.colors.primary), const SizedBox(width: 8)],
                  Expanded(
                    child: Text(title!, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                  ),
                  ?trailing,
                ]),
              ),
            child,
          ]),
        ),
      );
}

class DetailRow extends StatelessWidget {
  const DetailRow(this.label, this.value, {super.key, this.valueWidget});
  final String label;
  final String? value;
  final Widget? valueWidget;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 120,
            child: Text(label, style: TextStyle(color: context.colors.onSurfaceVariant, fontSize: 14)),
          ),
          Expanded(child: valueWidget ?? SelectableText(value ?? '', style: const TextStyle(fontSize: 14))),
        ]),
      );
}

class ErrorView extends StatelessWidget {
  const ErrorView(this.error, {super.key, this.onRetry});
  final Object? error;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Notice(errorMessage(error), tone: Tone.danger, icon: Icons.error_outline),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: Text(t('common.retry'))),
          ],
        ]),
      );
}

// ---------- Bilder vom Server (mit Sitzung) ----------

final Map<String, Uint8List> _imageCache = {};
final _imageLoads = <String, Future<Uint8List>>{};

Future<Uint8List> loadServerImage(String path) {
  final cached = _imageCache.remove(path);
  if (cached != null) {
    _imageCache[path] = cached;
    return Future.value(cached);
  }
  return _imageLoads.putIfAbsent(path, () async {
    try {
      final data = await api.bytes(path);
      _imageCache[path] = data;
      while (_imageCache.length > 300) {
        _imageCache.remove(_imageCache.keys.first);
      }
      return data;
    } finally {
      unawaited(_imageLoads.remove(path));
    }
  });
}

class ServerImage extends StatefulWidget {
  const ServerImage(this.path, {super.key, this.fit = BoxFit.cover, this.alignment = Alignment.topCenter, this.placeholder});
  final String path;
  final BoxFit fit;
  final Alignment alignment;
  final Widget? placeholder;
  @override
  State<ServerImage> createState() => _ServerImageState();
}

class _ServerImageState extends State<ServerImage> {
  late Future<Uint8List> _future = loadServerImage(widget.path);

  @override
  void didUpdateWidget(ServerImage old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _future = loadServerImage(widget.path);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            return Image.memory(snapshot.data!,
                fit: widget.fit, alignment: widget.alignment, gaplessPlayback: true, width: double.infinity);
          }
          return widget.placeholder ?? const SizedBox.expand();
        },
      );
}

class DocThumbnail extends StatelessWidget {
  const DocThumbnail(this.doc, {super.key});
  final Doc doc;
  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      color: context.colors.surfaceContainerHighest,
      alignment: Alignment.center,
      child: doc.busy
          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
          : Icon(Icons.description_outlined, color: context.colors.outline),
    );
    if (!doc.hasThumbnail) return fallback;
    return Container(color: Colors.white, child: ServerImage(api.thumbnailPath(doc), placeholder: fallback));
  }
}

/// Der Server markiert Treffer im Ausschnitt mit zwei Private-Use-Zeichen.
class Snippet extends StatelessWidget {
  const Snippet(this.text, {super.key, this.maxLines = 3, this.style});
  final String text;
  final int maxLines;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) {
    final parts = text.split(RegExp('[]'));
    final mark = context.tones.mark;
    return Text.rich(
      TextSpan(children: [
        for (var i = 0; i < parts.length; i++)
          TextSpan(text: parts[i], style: i.isOdd ? TextStyle(backgroundColor: mark) : null),
      ]),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}

/// "Stadtwerke · 28.02.2025" – was davon bekannt ist.
String metaLine(Doc doc, {required SortOrder sort}) {
  final date = switch (sort) {
    SortOrder.newest => doc.createdAt,
    SortOrder.date => doc.documentDate,
    SortOrder.relevance => doc.documentDate ?? doc.createdAt,
  };
  return [doc.correspondent, formatDate(date)].where((s) => s != null && s.isNotEmpty).join(' · ');
}

IconData sourceIcon(DocumentSource source) => switch (source) {
      DocumentSource.MAIL => Icons.mail_outline,
      DocumentSource.FOLDER => Icons.drive_folder_upload_outlined,
      DocumentSource.UPLOAD => Icons.upload_outlined,
    };

// ---------- Meldungen und Rückfragen ----------

void showMessage(BuildContext context, String message, {bool error = false, String? description, SnackBarAction? action}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(message, style: const TextStyle(fontWeight: FontWeight.w600)),
      if (description != null) Text(description),
    ]),
    backgroundColor: error ? context.tones.danger : null,
    action: action,
    duration: Duration(seconds: description != null ? 6 : 4),
  ));
}

void showError(BuildContext context, Object error) => showMessage(context, errorMessage(error), error: true);

Future<bool> confirm(
  BuildContext context, {
  required String title,
  String? text,
  required String confirmLabel,
  bool danger = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: text == null ? null : Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t('common.cancel'))),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: context.tones.danger) : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Datum wählen; liefert JJJJ-MM-TT oder null bei Abbruch.
Future<String?> pickDate(BuildContext context, String? initial, {String? first, String? last}) async {
  final picked = await showDatePicker(
    context: context,
    initialDate: parseDate(initial) ?? DateTime.now(),
    firstDate: parseDate(first) ?? DateTime(1900),
    lastDate: parseDate(last) ?? DateTime(2200),
  );
  return picked == null ? null : isoDate(picked);
}

/// Datumsfeld wie ein Eingabefeld, mit Löschen-Knopf.
class DateField extends StatelessWidget {
  const DateField({super.key, required this.label, required this.value, required this.onChanged, this.hint});
  final String label;
  final String? value;
  final String? hint;
  final ValueChanged<String?> onChanged;
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () async {
          final date = await pickDate(context, value);
          if (date != null) onChanged(date);
        },
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            helperText: hint,
            helperMaxLines: 3,
            suffixIcon: (value?.isNotEmpty ?? false)
                ? IconButton(icon: const Icon(Icons.clear, size: 18), onPressed: () => onChanged(null))
                : const Icon(Icons.calendar_today_outlined, size: 18),
          ),
          child: Text((value?.isNotEmpty ?? false) ? formatDate(value) : '—'),
        ),
      );
}

/// Lädt Daten und lädt neu, sobald sich eines der [topics] ändert (siehe Session.changed).
class Loaded<T> extends StatefulWidget {
  const Loaded({super.key, required this.load, required this.builder, this.topics = const {}, this.loading, this.error});
  final Future<T> Function() load;
  final Set<Topic> topics;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;
  final Widget? loading;
  final Widget Function(Object error, Future<void> Function() reload)? error;
  @override
  State<Loaded<T>> createState() => _LoadedState<T>();
}

class _LoadedState<T> extends State<Loaded<T>> {
  T? _data;
  Object? _error;
  bool _loading = true;
  StreamSubscription<Set<Topic>>? _sub;

  @override
  void initState() {
    super.initState();
    _reload();
    _sub = session.changes.listen((topics) {
      if (topics.any(widget.topics.contains)) _reload();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final data = await widget.load();
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _data == null) {
      return widget.loading ?? const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()));
    }
    if (_error != null && _data == null) {
      return widget.error?.call(_error!, _reload) ?? ErrorView(_error, onRetry: _reload);
    }
    return widget.builder(context, _data as T, _reload);
  }
}
