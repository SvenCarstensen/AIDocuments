// Vor der Anwendung: Server wählen, anmelden (mit Code aus der Authenticator-App), Pflicht-Einrichtung des
// zweiten Faktors für Administratoren.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../widgets/language_picker.dart';
import '../widgets/two_factor.dart';

class AuthLayout extends StatelessWidget {
  const AuthLayout({super.key, required this.title, required this.subtitle, required this.child, this.footer});
  final String title;
  final String subtitle;
  final Widget child;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Container(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -1.1),
              radius: 1.1,
              colors: [context.tones.brandSoft, Theme.of(context).scaffoldBackgroundColor],
            ),
          ),
          child: SafeArea(
            child: Stack(children: [
              Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 56, 20, 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(children: [
                      const Logo(size: 52),
                      const SizedBox(height: 16),
                      Text(title,
                          textAlign: TextAlign.center,
                          style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Text(subtitle,
                          textAlign: TextAlign.center, style: TextStyle(color: context.colors.onSurfaceVariant)),
                      const SizedBox(height: 24),
                      Card(child: Padding(padding: const EdgeInsets.all(20), child: child)),
                      ?footer,
                    ]),
                  ),
                ),
              ),
              const Positioned(top: 4, right: 8, child: LanguageButton()),
            ]),
          ),
        ),
      );
}

class _BusyButton extends StatelessWidget {
  const _BusyButton({required this.label, required this.busy, required this.onPressed});
  final String label;
  final bool busy;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        height: 46,
        child: FilledButton(
          onPressed: busy ? null : onPressed,
          child: busy
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(label),
        ),
      );
}

/// Die Adresse des eigenen AIDocuments-Servers.
class ServerScreen extends StatefulWidget {
  const ServerScreen({super.key});
  @override
  State<ServerScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends State<ServerScreen> {
  late final _url = TextEditingController(text: session.serverUrl ?? '');
  String? _error;
  bool _busy = false;

  Future<void> _connect() async {
    if (_url.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await session.connect(_url.text);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is ApiError && e.status == 0 ? e.message : t('app.server.notFound', {'reason': errorMessage(e)});
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AuthLayout(
        title: t('app.server.title'),
        subtitle: t('app.server.subtitle'),
        child: AutofillGroup(
          child: Column(children: [
            if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 14)],
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              textInputAction: TextInputAction.go,
              autofillHints: const [AutofillHints.url],
              decoration: InputDecoration(
                labelText: t('app.server.url'),
                hintText: 'https://docs.example.com',
                helperText: t('app.server.urlHint'),
                helperMaxLines: 4,
                prefixIcon: const Icon(Icons.dns_outlined),
              ),
              onSubmitted: (_) => _connect(),
            ),
            const SizedBox(height: 18),
            _BusyButton(label: t('app.server.connect'), busy: _busy, onPressed: _connect),
          ]),
        ),
      );
}

class UnreachableScreen extends StatelessWidget {
  const UnreachableScreen({super.key});
  @override
  Widget build(BuildContext context) => AuthLayout(
        title: t('errors.noConnection'),
        subtitle: session.serverUrl ?? '',
        child: Column(children: [
          Notice(errorMessage(session.lastError), tone: Tone.danger),
          const SizedBox(height: 16),
          _BusyButton(label: t('common.retry'), busy: false, onPressed: session.loadStatus),
          const SizedBox(height: 8),
          TextButton(onPressed: session.changeServer, child: Text(t('app.server.change'))),
        ]),
      );
}

/// Die Ersteinrichtung (Administratorkonto, Nutzungsart) gehört in die Web-Oberfläche.
class SetupRequiredScreen extends StatelessWidget {
  const SetupRequiredScreen({super.key});
  @override
  Widget build(BuildContext context) => AuthLayout(
        title: t('auth.setup.title'),
        subtitle: t('app.setup.text'),
        child: Column(children: [
          Notice(session.serverUrl ?? '', icon: Icons.language),
          const SizedBox(height: 16),
          _BusyButton(label: t('app.setup.done'), busy: false, onPressed: session.loadStatus),
          const SizedBox(height: 8),
          TextButton(onPressed: session.changeServer, child: Text(t('app.server.change'))),
        ]),
      );
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;

  /// Passwort geprüft, es fehlt noch der Code aus der Authenticator-App.
  bool _needsCode = false;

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

  void _login() {
    if (_username.text.trim().isEmpty || _password.text.isEmpty) return;
    _run(() async {
      final user = await api.login(_username.text.trim(), _password.text);
      if (user == null) {
        setState(() {
          _needsCode = true;
          _password.clear();
        });
      } else {
        TextInput.finishAutofillContext();
        session.signedIn(user);
      }
    });
  }

  void _submitCode() {
    if (_code.text.trim().isEmpty) return;
    _run(() async {
      try {
        session.signedIn(await api.loginTwoFactor(_code.text.trim()));
      } catch (_) {
        _code.clear();
        rethrow;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_needsCode) {
      return AuthLayout(
        title: t('auth.twoFactor.title'),
        subtitle: t('auth.twoFactor.subtitle'),
        child: Column(children: [
          if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 14)],
          TextField(
            controller: _code,
            autofocus: true,
            autocorrect: false,
            autofillHints: const [AutofillHints.oneTimeCode],
            style: const TextStyle(fontFamily: 'monospace', letterSpacing: 2),
            decoration: InputDecoration(
              labelText: t('auth.twoFactor.code'),
              hintText: '123456',
              helperText: t('auth.twoFactor.codeHint'),
              helperMaxLines: 3,
            ),
            onSubmitted: (_) => _submitCode(),
          ),
          const SizedBox(height: 18),
          _BusyButton(label: t('auth.twoFactor.submit'), busy: _busy, onPressed: _submitCode),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => setState(() {
              _needsCode = false;
              _error = null;
            }),
            child: Text(t('auth.twoFactor.back')),
          ),
        ]),
      );
    }
    return AuthLayout(
      title: t('auth.login.title'),
      subtitle: t('auth.login.subtitle'),
      footer: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: TextButton.icon(
          onPressed: session.changeServer,
          icon: const Icon(Icons.dns_outlined, size: 18),
          label: Text(session.serverUrl ?? t('app.server.change'), overflow: TextOverflow.ellipsis),
        ),
      ),
      child: AutofillGroup(
        child: Column(children: [
          if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 14)],
          TextField(
            controller: _username,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            decoration: InputDecoration(labelText: t('common.username'), prefixIcon: const Icon(Icons.person_outline)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            textInputAction: TextInputAction.go,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(labelText: t('common.password'), prefixIcon: const Icon(Icons.lock_outline)),
            onSubmitted: (_) => _login(),
          ),
          const SizedBox(height: 18),
          _BusyButton(label: t('auth.login.submit'), busy: _busy, onPressed: _login),
        ]),
      ),
    );
  }
}

/// Für Administratoren ist die Zwei-Faktor-Anmeldung Pflicht: Ohne sie lässt der Server nichts anderes zu.
class TwoFactorRequiredScreen extends StatelessWidget {
  const TwoFactorRequiredScreen({super.key});
  @override
  Widget build(BuildContext context) => AuthLayout(
        title: t('auth.twoFactorRequired.title'),
        subtitle: t('auth.twoFactorRequired.subtitle'),
        child: TwoFactorSetupFlow(
          intro: t('auth.twoFactorRequired.intro'),
          cancelLabel: t('shell.userMenu.logout'),
          onCancel: session.logout,
          onFinished: session.loadStatus,
        ),
      );
}
