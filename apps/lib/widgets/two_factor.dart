// Zwei-Faktor-Anmeldung für das eigene Konto: einrichten (Schlüssel in die Authenticator-App übernehmen, Code
// bestätigen, Wiederherstellungscodes sichern) oder abschalten – wie TwoFactorDialog in der Web-Oberfläche.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/platform.dart';
import '../core/session.dart';
import '../ui/deliver.dart';
import '../ui/widgets.dart';

class TwoFactorSetupFlow extends StatefulWidget {
  const TwoFactorSetupFlow({
    super.key,
    required this.intro,
    required this.cancelLabel,
    required this.onCancel,
    required this.onFinished,
  });
  final String intro;
  final String cancelLabel;
  final VoidCallback onCancel;
  final VoidCallback onFinished;
  @override
  State<TwoFactorSetupFlow> createState() => _TwoFactorSetupFlowState();
}

class _TwoFactorSetupFlowState extends State<TwoFactorSetupFlow> {
  TwoFactorSetup? _setup;
  List<String>? _recoveryCodes;
  final _code = TextEditingController();
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buttons(String primary, VoidCallback onPrimary, {String? secondary, VoidCallback? onSecondary}) => Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        children: [
          if (secondary != null) TextButton(onPressed: _busy ? null : onSecondary, child: Text(secondary)),
          FilledButton(
            onPressed: _busy ? null : onPrimary,
            child: _busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(primary),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final error = _error == null ? null : Padding(padding: const EdgeInsets.only(bottom: 12), child: Notice(_error!, tone: Tone.danger));
    if (_recoveryCodes != null) {
      final text = 'AIDocuments – ${t('twoFactor.recoveryTitle')}\n\n${_recoveryCodes!.join('\n')}\n';
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Notice(t('twoFactor.recoveryText')),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(10),
          ),
          child: SelectableText(_recoveryCodes!.join('\n'), style: const TextStyle(fontFamily: 'monospace', height: 1.6)),
        ),
        const SizedBox(height: 12),
        Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
          OutlinedButton.icon(
            icon: Icon(deliverIcon, size: 18),
            label: Text(t('twoFactor.download')),
            onPressed: () => deliverText(context, text,
                name: 'aidocuments-recovery-codes.txt', subject: t('twoFactor.recoveryTitle')),
          ),
          FilledButton(onPressed: widget.onFinished, child: Text(t('twoFactor.done'))),
        ]),
      ]);
    }
    if (_setup != null) {
      final setup = _setup!;
      Widget? qr;
      try {
        final comma = setup.qrCode.indexOf(',');
        final raw = setup.qrCode.substring(comma + 1);
        final svg = setup.qrCode.contains(';base64,') ? utf8.decode(base64Decode(raw)) : Uri.decodeComponent(raw);
        qr = Container(color: Colors.white, padding: const EdgeInsets.all(6), child: SvgPicture.string(svg, width: 170, height: 170));
      } catch (_) {/* ohne QR-Code genügt der Schlüssel */}
      final grouped = RegExp('.{1,4}').allMatches(setup.secret).map((m) => m.group(0)).join(' ');
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ?error,
        // Am Desktop liegt die Authenticator-App auf dem Handy: QR-Code scannen statt den Schlüssel hier zu öffnen
        Text(isDesktop ? t('twoFactor.scan') : t('app.twoFactor.scanMobile')),
        if (!isDesktop) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.open_in_new, size: 18),
            label: Text(t('app.twoFactor.openApp')),
            onPressed: () => launchUrl(Uri.parse(setup.uri), mode: LaunchMode.externalApplication),
          ),
        ],
        const SizedBox(height: 12),
        if (qr != null) Center(child: qr),
        const SizedBox(height: 10),
        Text(t('twoFactor.secret'), style: const TextStyle(fontWeight: FontWeight.w600)),
        Row(children: [
          Expanded(child: SelectableText(grouped, style: const TextStyle(fontFamily: 'monospace'))),
          IconButton(
            tooltip: t('share.copy'),
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: setup.secret));
              showMessage(context, t('share.copied'));
            },
          ),
        ]),
        const SizedBox(height: 10),
        TextField(
          controller: _code,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          decoration: InputDecoration(labelText: t('twoFactor.confirmCode'), hintText: '123456'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          obscureText: true,
          autofillHints: const [AutofillHints.password],
          decoration: InputDecoration(labelText: t('shell.passwordDialog.current')),
        ),
        const SizedBox(height: 16),
        _buttons(
          t('twoFactor.activate'),
          () => _run(() async {
            final codes = await api.twoFactorEnable(_password.text, _code.text.trim());
            if (!context.mounted) return;
            showMessage(context, t('twoFactor.enabled'));
            setState(() => _recoveryCodes = codes);
          }),
          secondary: widget.cancelLabel,
          onSecondary: widget.onCancel,
        ),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ?error,
      Align(alignment: Alignment.centerLeft, child: Pill(t('twoFactor.off'))),
      const SizedBox(height: 10),
      Text(widget.intro),
      const SizedBox(height: 16),
      _buttons(
        t('twoFactor.enable'),
        () => _run(() async {
          final setup = await api.twoFactorSetup();
          if (mounted) setState(() => _setup = setup);
        }),
        secondary: widget.cancelLabel,
        onSecondary: widget.onCancel,
      ),
    ]);
  }
}

/// Seite im Konto: Status, einrichten oder (nur Benutzer) abschalten.
class TwoFactorScreen extends StatefulWidget {
  const TwoFactorScreen({super.key});
  @override
  State<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

class _TwoFactorScreenState extends State<TwoFactorScreen> {
  bool _settingUp = false;
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(t('twoFactor.title'))),
        body: Loaded<TwoFactorStatus>(
          load: api.twoFactorStatus,
          builder: (context, status, reload) {
            Widget content;
            if (_settingUp || !status.enabled) {
              content = TwoFactorSetupFlow(
                intro: t('twoFactor.intro'),
                cancelLabel: t('common.cancel'),
                onCancel: () => Navigator.pop(context),
                onFinished: () async {
                  await session.refreshUser();
                  if (context.mounted) Navigator.pop(context);
                },
              );
              // die Einrichtung bleibt sichtbar, auch wenn der Status schon „aktiv“ meldet
              _settingUp = true;
            } else {
              content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 12)],
                Row(children: [
                  Pill(t('twoFactor.on'), tone: Tone.brand),
                  const SizedBox(width: 8),
                  Flexible(child: Text(t('twoFactor.recoveryLeft', {'count': status.recoveryCodesLeft}))),
                ]),
                const SizedBox(height: 12),
                if (session.isAdmin)
                  Text(t('twoFactor.adminCannotDisable'))
                else ...[
                  Text(t('twoFactor.disableHint')),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _code,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: t('auth.twoFactor.code'),
                      helperText: t('auth.twoFactor.codeHint'),
                      helperMaxLines: 3,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    decoration: InputDecoration(labelText: t('shell.passwordDialog.current')),
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
                      onPressed: _busy
                          ? null
                          : () async {
                              setState(() {
                                _busy = true;
                                _error = null;
                              });
                              try {
                                await api.twoFactorDisable(_password.text, _code.text.trim());
                                await session.refreshUser();
                                if (!context.mounted) return;
                                showMessage(context, t('twoFactor.disabled'));
                                Navigator.pop(context);
                              } catch (e) {
                                setState(() => _error = errorMessage(e));
                              } finally {
                                if (mounted) setState(() => _busy = false);
                              }
                            },
                      child: Text(t('twoFactor.disable')),
                    ),
                  ),
                ],
              ]);
            }
            return ListView(padding: const EdgeInsets.all(16), children: [
              Card(child: Padding(padding: const EdgeInsets.all(16), child: content)),
            ]);
          },
        ),
      );
}
