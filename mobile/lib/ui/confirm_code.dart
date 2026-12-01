// Fragt den Code aus der Authenticator-App ab, wenn der Server für eine Aktion (etwa den Export vieler Dokumente)
// eine frische Bestätigung verlangt. Die Anfrage wird danach wiederholt (siehe Api._request).

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/session.dart';
import 'widgets.dart';

void installConfirmHandler(GlobalKey<NavigatorState> navigator) {
  Future<bool>? pending;
  api.confirmHandler = () {
    final context = navigator.currentContext;
    if (context == null) return Future.value(false);
    // mehrere Anfragen gleichzeitig: nur einmal fragen
    return pending ??= showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ConfirmCodeDialog(),
    ).then((ok) {
      pending = null;
      return ok ?? false;
    });
  };
}

class _ConfirmCodeDialog extends StatefulWidget {
  const _ConfirmCodeDialog();
  @override
  State<_ConfirmCodeDialog> createState() => _ConfirmCodeDialogState();
}

class _ConfirmCodeDialogState extends State<_ConfirmCodeDialog> {
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;

  Future<void> _submit() async {
    if (_code.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.confirmCode(_code.text.trim());
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (e.status == 401) {
        // nach fünf falschen Codes beendet der Server die Sitzung – zurück zur Anmeldung
        if (mounted) Navigator.pop(context, false);
        await session.loadStatus();
        return;
      }
      setState(() {
        _error = e.message;
        _busy = false;
      });
    } catch (e) {
      setState(() {
        _error = errorMessage(e);
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(t('confirmCode.title')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 12)],
          Text(t('confirmCode.text')),
          const SizedBox(height: 14),
          TextField(
            controller: _code,
            autofocus: true,
            autofillHints: const [AutofillHints.oneTimeCode],
            autocorrect: false,
            style: const TextStyle(fontFamily: 'monospace', letterSpacing: 2),
            decoration: InputDecoration(
              labelText: t('auth.twoFactor.code'),
              helperText: t('auth.twoFactor.codeHint'),
              helperMaxLines: 3,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ]),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: Text(t('common.cancel'))),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(t('confirmCode.submit')),
          ),
        ],
      );
}
