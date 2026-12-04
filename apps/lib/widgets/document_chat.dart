// Fragen an das Dokument. Das Gespräch lebt nur in der App; jede Frage schickt den bisherigen Verlauf mit,
// damit die KI Rückfragen versteht.

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class DocumentChat extends StatefulWidget {
  const DocumentChat({super.key, required this.doc});
  final Doc doc;
  @override
  State<DocumentChat> createState() => _DocumentChatState();
}

class _DocumentChatState extends State<DocumentChat> {
  final List<ChatMessage> _messages = [];
  final _draft = TextEditingController();
  bool _busy = false;

  Future<void> _send(String question) async {
    final text = question.trim();
    if (text.isEmpty || _busy) return;
    final conversation = [..._messages, ChatMessage(true, text)];
    setState(() {
      _messages
        ..clear()
        ..addAll(conversation);
      _draft.clear();
      _busy = true;
    });
    try {
      final answer = await api.chat(widget.doc.id, conversation);
      if (mounted) setState(() => _messages.add(ChatMessage(false, answer)));
    } catch (e) {
      if (!mounted) return;
      showError(context, e);
      // die unbeantwortete Frage zurück ins Eingabefeld, damit sie nicht verloren geht
      setState(() {
        _messages.removeLast();
        _draft.text = text;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Schlichter Text, nur **Fettes** wird dargestellt.
  Widget _answer(String text, Color color) {
    final parts = text.split(RegExp(r'(\*\*[^*]+\*\*)'));
    final spans = <TextSpan>[];
    for (final match in RegExp(r'\*\*([^*]+)\*\*|[^*]+|\*').allMatches(text)) {
      final bold = match.group(1);
      spans.add(bold != null
          ? TextSpan(text: bold, style: const TextStyle(fontWeight: FontWeight.w700))
          : TextSpan(text: match.group(0)));
    }
    return SelectableText.rich(TextSpan(children: parts.isEmpty ? [] : spans, style: TextStyle(color: color, height: 1.45)));
  }

  @override
  Widget build(BuildContext context) {
    if (!session.aiEnabled) {
      return SectionCard(child: Text(t('document.chat.notConfigured')));
    }
    final suggestions = [
      t('document.chat.suggestions.summary'),
      t('document.chat.suggestions.deadlines'),
      t('document.chat.suggestions.amounts'),
    ];
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_messages.isEmpty) ...[
          Text(t('document.chat.intro'), style: TextStyle(color: context.colors.onSurfaceVariant)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in suggestions) ActionChip(label: Text(s), onPressed: () => _send(s)),
          ]),
          const SizedBox(height: 8),
        ],
        for (final m in _messages)
          Align(
            alignment: m.fromUser ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: m.fromUser ? context.colors.primary : context.colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: m.fromUser
                  ? Text(m.text, style: TextStyle(color: context.colors.onPrimary))
                  : _answer(m.text, context.colors.onSurface),
            ),
          ),
        if (_busy)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 8),
              Text(t('document.chat.thinking'), style: TextStyle(color: context.colors.onSurfaceVariant)),
            ]),
          ),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: TextField(
              controller: _draft,
              minLines: 1,
              maxLines: 5,
              maxLength: 4000,
              textInputAction: TextInputAction.send,
              onSubmitted: _send,
              decoration: InputDecoration(hintText: t('document.chat.placeholder'), counterText: ''),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            tooltip: t('document.chat.send'),
            onPressed: _busy ? null : () => _send(_draft.text),
            icon: const Icon(Icons.send),
          ),
        ]),
        if (_messages.isNotEmpty && !_busy)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: () => setState(_messages.clear), child: Text(t('document.chat.restart'))),
          ),
      ]),
    );
  }
}
