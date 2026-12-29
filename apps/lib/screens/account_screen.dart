// Das eigene Konto: Benachrichtigungen, Passwort, Zwei-Faktor-Anmeldung, Sprache, Design, Server, Abmelden.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/session.dart';
import '../main.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../widgets/language_picker.dart';
import '../widgets/two_factor.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  bool _openingSettings = false;

  Future<void> _openSettings(Session activeSession) async {
    if (_openingSettings) return;
    setState(() => _openingSettings = true);
    try {
      await activeSession.openAdminSettings();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _openingSettings = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final user = s.user!;
    final theme = context.watch<ThemeSetting>();
    final system = s.system;
    return Scaffold(
      appBar: AppBar(title: Text(t('app.nav.account'))),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        ListTile(
          leading: CircleAvatar(
            backgroundColor: context.tones.brandSoft,
            child: Text(user.username.substring(0, 1).toUpperCase(),
                style: TextStyle(color: context.tones.brandInk, fontWeight: FontWeight.w600)),
          ),
          title: Row(children: [
            Flexible(child: Text(user.username, overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 8),
            Pill(t('common.role.${user.role.name}'), tone: user.isAdmin ? Tone.brand : Tone.neutral),
          ]),
          subtitle: system == null
              ? null
              : Text('${t('common.documentCount', {'count': system.documents})} · '
                  '${system.aiEnabled ? t('shell.userMenu.aiActive') : t('shell.userMenu.aiNotConfigured')}'),
        ),
        const Divider(),
        if (s.canOpenAdminSettings)
          ListTile(
            key: const ValueKey('admin-settings'),
            leading: const Icon(Icons.settings_outlined),
            title: Text(t('settings.title')),
            trailing: _openingSettings
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.chevron_right),
            onTap: _openingSettings ? null : () => _openSettings(s),
          ),
        ListTile(
          leading: const Icon(Icons.alternate_email),
          title: Text(t('shell.notifications.title')),
          subtitle: user.email == null ? null : Text(user.email!),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.key_outlined),
          title: Text(t('shell.userMenu.changePassword')),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ChangePasswordScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.verified_user_outlined),
          title: Text(t('twoFactor.title')),
          trailing: Pill(user.twoFactorEnabled ? t('twoFactor.on') : t('twoFactor.off'),
              tone: user.twoFactorEnabled ? Tone.brand : Tone.neutral),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TwoFactorScreen())),
        ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.translate),
          title: Text(t('common.language')),
          subtitle: Text(nativeLanguageNames[I18n.instance.language] ?? I18n.instance.language),
          onTap: () => chooseLanguage(context),
        ),
        ListTile(
          leading: const Icon(Icons.dark_mode_outlined),
          title: Text(t('app.theme.title')),
          trailing: DropdownButton<ThemeMode>(
            value: theme.mode,
            underline: const SizedBox.shrink(),
            onChanged: (mode) => mode == null ? null : theme.set(mode),
            items: [
              DropdownMenuItem(value: ThemeMode.system, child: Text(t('app.theme.system'))),
              DropdownMenuItem(value: ThemeMode.light, child: Text(t('shell.theme.light'))),
              DropdownMenuItem(value: ThemeMode.dark, child: Text(t('shell.theme.dark'))),
            ],
          ),
        ),
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: Text(t('app.server.current')),
          subtitle: Text(s.serverUrl ?? ''),
        ),
        if (system != null && (system.license.state == 'FREE' || system.license.state == 'LICENSED'))
          ListTile(
            leading: const Icon(Icons.workspace_premium_outlined),
            title: Text(system.license.state == 'FREE'
                ? t('license.sidebarFree', {'usage': t('license.usage.${system.license.usage ?? 'PRIVATE'}')})
                : t('license.licensedTo', {'name': system.license.licensee})),
          ),
        const Divider(),
        ListTile(
          leading: Icon(Icons.logout, color: context.tones.danger),
          title: Text(t('shell.userMenu.logout'), style: TextStyle(color: context.tones.danger)),
          onTap: () async {
            try {
              await session.logout();
            } catch (e) {
              if (context.mounted) showError(context, e);
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.swap_horiz),
          title: Text(t('app.server.change')),
          onTap: () async {
            await session.logout();
            await session.changeServer();
          },
        ),
      ]),
    );
  }
}

/// Eigene Adresse für E-Mails und welche Benachrichtigungen dorthin gehen.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final user = session.user!;
  late final _email = TextEditingController(text: user.email ?? '');
  late bool _digest = user.notifyNewDocuments;
  late bool _admin = user.notifyAdmin;
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final noAddress = _email.text.trim().isEmpty && (_digest || (user.isAdmin && _admin));
    return Scaffold(
      appBar: AppBar(title: Text(t('shell.notifications.title'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 12)],
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: t('shell.profile.email'),
            helperText: t('shell.notifications.emailHint'),
            helperMaxLines: 4,
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _digest,
          onChanged: (v) => setState(() => _digest = v),
          title: Text(t('shell.notifications.digest')),
          subtitle: Text(t('shell.notifications.digestHint')),
        ),
        if (user.isAdmin)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _admin,
            onChanged: (v) => setState(() => _admin = v),
            title: Text(t('shell.notifications.admin')),
            subtitle: Text(t('shell.notifications.adminHint')),
          ),
        if (noAddress) ...[const SizedBox(height: 8), Notice(t('shell.notifications.needsEmail'), tone: Tone.warn)],
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  setState(() {
                    _busy = true;
                    _error = null;
                  });
                  try {
                    await api.updateProfile(
                      email: _email.text.trim().isEmpty ? null : _email.text.trim(),
                      notifyNewDocuments: _digest,
                      notifyAdmin: _admin,
                    );
                    await session.refreshUser();
                    if (!context.mounted) return;
                    showMessage(context, t('shell.profile.saved'));
                    Navigator.pop(context);
                  } catch (e) {
                    setState(() => _error = errorMessage(e));
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          child: Text(t('common.save')),
        ),
      ]),
    );
  }
}

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});
  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _repeat = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final mismatch = _repeat.text.isNotEmpty && _next.text != _repeat.text;
    return Scaffold(
      appBar: AppBar(title: Text(t('shell.userMenu.changePassword'))),
      body: AutofillGroup(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 12)],
          TextField(
            controller: _current,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(labelText: t('shell.passwordDialog.current')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _next,
            obscureText: true,
            autofillHints: const [AutofillHints.newPassword],
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: t('common.newPassword'), helperText: t('common.passwordHint')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _repeat,
            obscureText: true,
            autofillHints: const [AutofillHints.newPassword],
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: t('shell.passwordDialog.repeat'),
              errorText: mismatch ? t('common.passwordMismatch') : null,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy || mismatch || _next.text.length < 8 || _current.text.isEmpty
                ? null
                : () async {
                    setState(() {
                      _busy = true;
                      _error = null;
                    });
                    try {
                      await api.changePassword(_current.text, _next.text);
                      if (!context.mounted) return;
                      showMessage(context, t('shell.passwordDialog.changed'));
                      Navigator.pop(context);
                    } catch (e) {
                      setState(() => _error = errorMessage(e));
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
            child: Text(t('common.save')),
          ),
        ]),
      ),
    );
  }
}
