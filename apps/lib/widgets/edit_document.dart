// Metadaten bearbeiten: Titel, Dokumentart, Datum, Absender, Schlagworte, Zusammenfassung, Bereich.

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/document_types.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

Future<Doc?> showEditDocument(BuildContext context, Doc doc) =>
    Navigator.push<Doc>(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => _EditDocumentScreen(doc: doc)));

class _EditDocumentScreen extends StatefulWidget {
  const _EditDocumentScreen({required this.doc});
  final Doc doc;
  @override
  State<_EditDocumentScreen> createState() => _EditDocumentScreenState();
}

class _EditDocumentScreenState extends State<_EditDocumentScreen> {
  late final _title = TextEditingController(text: widget.doc.title);
  late final _summary = TextEditingController(text: widget.doc.summary ?? '');
  late final _category =
      TextEditingController(text: widget.doc.category == null ? '' : documentTypeLabel(widget.doc.category!));
  late final _correspondent = TextEditingController(text: widget.doc.correspondent ?? '');
  late String? _date = widget.doc.documentDate;
  late final List<String> _tags = [...widget.doc.tags];
  late String _areaId = widget.doc.areaId;
  final _tagInput = TextEditingController();
  Facets? _facets;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    api.facets().then((f) {
      if (mounted) setState(() => _facets = f);
    }).catchError((_) {});
  }

  void _addTag(String raw) {
    for (final part in raw.split(',')) {
      final tag = part.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      if (tag.isNotEmpty && !_tags.contains(tag) && _tags.length < 12) _tags.add(tag);
    }
    _tagInput.clear();
    setState(() {});
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) return;
    if (_tagInput.text.trim().isNotEmpty) _addTag(_tagInput.text);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final category = documentTypeValue(_category.text);
      final updated = await api.updateDocument(
        widget.doc.id,
        DocumentUpdate(
          title: _title.text.trim(),
          summary: _summary.text.trim().isEmpty ? null : _summary.text.trim(),
          category: category.isEmpty ? null : category,
          correspondent: _correspondent.text.trim().isEmpty ? null : _correspondent.text.trim(),
          documentDate: _date,
          tags: _tags,
          areaId: _areaId == widget.doc.areaId ? null : _areaId,
        ),
      );
      session.changed({Topic.documents, Topic.areas, Topic.history});
      if (!mounted) return;
      showMessage(context, t('document.edit.saved'));
      Navigator.pop(context, updated);
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _autocomplete(TextEditingController controller, String label, List<String> options, {int maxLength = 255}) =>
      RawAutocomplete<String>(
        textEditingController: controller,
        focusNode: FocusNode(),
        optionsBuilder: (value) {
          final needle = value.text.toLowerCase();
          return options.where((o) => o.toLowerCase().contains(needle) && o != value.text).take(8);
        },
        fieldViewBuilder: (context, controller, focusNode, onSubmit) => TextField(
          controller: controller,
          focusNode: focusNode,
          maxLength: maxLength,
          decoration: InputDecoration(labelText: label, counterText: ''),
        ),
        optionsViewBuilder: (context, onSelected, options) => Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240, maxWidth: 360),
              child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
                for (final option in options) ListTile(dense: true, title: Text(option), onTap: () => onSelected(option)),
              ]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final areas = session.areas.where((a) => a.id == widget.doc.areaId || a.myAccess != Permission.READ).toList();
    Area? target;
    for (final a in areas) {
      if (a.id == _areaId) target = a;
    }
    final needle = _tagInput.text.trim().toLowerCase();
    final tagSuggestions = (_facets?.tags.map((f) => f.name) ?? const <String>[])
        .where((s) => !_tags.contains(s) && (needle.isEmpty || s.contains(needle)))
        .take(8)
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(t('document.edit.title')),
        actions: [
          TextButton(onPressed: _busy ? null : _save, child: Text(t('common.save'))),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 12)],
        TextField(controller: _title, maxLength: 500, decoration: InputDecoration(labelText: t('document.fields.title'), counterText: '')),
        const SizedBox(height: 14),
        _autocomplete(_category, t('document.fields.category'),
            documentTypeOptions(_facets?.categories.map((f) => f.name) ?? const []), maxLength: 100),
        const SizedBox(height: 14),
        DateField(label: t('document.fields.documentDate'), value: _date, onChanged: (v) => setState(() => _date = v)),
        const SizedBox(height: 14),
        _autocomplete(_correspondent, t('document.fields.correspondent'),
            _facets?.correspondents.map((f) => f.name).toList() ?? const []),
        const SizedBox(height: 14),
        Text(t('document.fields.tags'), style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final tag in _tags) TagChip(tag, onRemove: () => setState(() => _tags.remove(tag))),
        ]),
        const SizedBox(height: 6),
        TextField(
          controller: _tagInput,
          onChanged: (v) => v.contains(',') ? _addTag(v) : setState(() {}),
          onSubmitted: _addTag,
          decoration: InputDecoration(
            hintText: t('document.tags.inputPlaceholder'),
            helperText: t('document.tags.inputHint'),
            helperMaxLines: 3,
          ),
        ),
        if (tagSuggestions.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in tagSuggestions)
              ActionChip(avatar: const Icon(Icons.add, size: 14), label: Text(s), onPressed: () => _addTag(s)),
          ]),
        ],
        const SizedBox(height: 14),
        TextField(
          controller: _summary,
          minLines: 3,
          maxLines: 8,
          maxLength: 4000,
          decoration: InputDecoration(labelText: t('document.fields.summary'), alignLabelWithHint: true),
        ),
        if (areas.length > 1) ...[
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            initialValue: _areaId,
            decoration: InputDecoration(
              labelText: t('areas.label'),
              helperMaxLines: 3,
              helperText: _areaId != widget.doc.areaId && target != null && !target.everyone
                  ? t('document.edit.areaMoveHint', {'area': session.areaName(target)})
                  : t('document.edit.areaHint'),
            ),
            items: [for (final a in areas) DropdownMenuItem(value: a.id, child: Text(session.areaName(a)))],
            onChanged: (v) => setState(() => _areaId = v ?? _areaId),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(t('common.save')),
        ),
      ]),
    );
  }
}
