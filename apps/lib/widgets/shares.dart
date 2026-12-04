// Dokumente per Link weitergeben – an Personen ohne Konto, nur ansehen oder auch bearbeiten, befristet.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/platform.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _validityDays = [7, 30, 90, 365];

Future<void> _copy(BuildContext context, String link) async {
  await Clipboard.setData(ClipboardData(text: link));
  if (context.mounted) showMessage(context, t('share.copied'));
}

Future<void> showCreateShare(BuildContext context, Doc doc) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CreateShareSheet(doc: doc),
    );

class _CreateShareSheet extends StatefulWidget {
  const _CreateShareSheet({required this.doc});
  final Doc doc;
  @override
  State<_CreateShareSheet> createState() => _CreateShareSheetState();
}

class _CreateShareSheetState extends State<_CreateShareSheet> {
  final _recipient = TextEditingController();
  bool _canEdit = false;
  int? _validity = 30;
  DocShare? _created;
  bool _busy = false;
  String? _error;

  String _validityLabel(int? days) => days == null
      ? t('share.unlimited')
      : days == 365
          ? t('app.validity.year')
          : t('app.validity.days', {'count': days});

  Future<void> _create() async {
    if (_recipient.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final share = await api.createShare(widget.doc.id,
          recipient: _recipient.text.trim(), canEdit: _canEdit, expiresInDays: _validity);
      session.changed({Topic.shares});
      if (mounted) setState(() => _created = share);
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final created = _created;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(t('share.title'), style: context.text.titleLarge),
          const SizedBox(height: 8),
          if (created != null) ...[
            Notice(t('share.linkHint', {'name': created.recipient})),
            const SizedBox(height: 12),
            SelectableText(api.shareLink(created.token), style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text(t('share.copy')),
                  onPressed: () => _copy(context, api.shareLink(created.token)),
                ),
              ),
              // am Desktop gibt es kein Teilen-Menü – dort genügt die Zwischenablage
              if (!isDesktop) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.ios_share, size: 18),
                    label: Text(t('app.share.send')),
                    onPressed: () => SharePlus.instance
                        .share(ShareParams(text: api.shareLink(created.token), subject: widget.doc.title)),
                  ),
                ),
              ],
            ]),
          ] else ...[
            Text(t('share.intro'), style: TextStyle(color: context.colors.onSurfaceVariant)),
            const SizedBox(height: 12),
            if (_error != null) ...[Notice(_error!, tone: Tone.danger), const SizedBox(height: 12)],
            TextField(
              controller: _recipient,
              autofocus: true,
              maxLength: 100,
              decoration: InputDecoration(labelText: t('share.recipient'), helperText: t('share.recipientHint'), helperMaxLines: 3),
            ),
            const SizedBox(height: 8),
            Text(t('share.permission'), style: context.text.labelLarge),
            const SizedBox(height: 6),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(t('share.viewOnly'))),
                ButtonSegment(value: true, label: Text(t('share.canEdit'))),
              ],
              selected: {_canEdit},
              onSelectionChanged: (v) => setState(() => _canEdit = v.first),
            ),
            const SizedBox(height: 4),
            Text(_canEdit ? t('share.editHint') : t('share.viewHint'),
                style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant)),
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              initialValue: _validity,
              decoration: InputDecoration(labelText: t('share.validity')),
              items: [
                for (final d in [..._validityDays, null]) DropdownMenuItem(value: d, child: Text(_validityLabel(d))),
              ],
              onChanged: (v) => setState(() => _validity = v),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _create,
              icon: const Icon(Icons.link),
              label: Text(t('share.create')),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Mit wem das Dokument geteilt ist – mit Link kopieren und entziehen. Nichts, wenn mit niemandem.
class SharesCard extends StatelessWidget {
  const SharesCard({super.key, required this.doc});
  final Doc doc;

  @override
  Widget build(BuildContext context) => Loaded<List<DocShare>>(
        load: () => api.shares(doc.id),
        topics: const {Topic.shares},
        loading: const SizedBox.shrink(),
        error: (_, _) => const SizedBox.shrink(),
        builder: (context, shares, _) {
          if (shares.isEmpty) return const SizedBox.shrink();
          final active = shares.where((s) => !s.expired).length;
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SectionCard(
              title: t('share.listTitle'),
              icon: Icons.share_outlined,
              trailing: Pill('$active', tone: Tone.brand),
              padding: const EdgeInsets.fromLTRB(16, 12, 4, 8),
              child: Column(children: [
                for (final share in shares)
                  Opacity(
                    opacity: share.expired ? 0.6 : 1,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                        Text(share.recipient, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Pill(share.canEdit ? t('share.canEdit') : t('share.viewOnly'),
                            tone: share.canEdit ? Tone.brand : Tone.neutral),
                        if (share.expired) Pill(t('share.expired'), tone: Tone.warn),
                      ]),
                      subtitle: Text([
                        if (!share.expired)
                          share.expiresAt != null
                              ? t('share.validUntil', {'date': formatDate(share.expiresAt)})
                              : t('share.noExpiry'),
                        share.lastAccessAt != null
                            ? t('share.lastOpened', {'when': formatRelative(share.lastAccessAt), 'views': share.accessCount})
                            : t('share.neverOpened'),
                      ].join(' · ')),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (!share.expired)
                          IconButton(
                            tooltip: t('share.copy'),
                            icon: const Icon(Icons.copy, size: 18),
                            onPressed: () => _copy(context, api.shareLink(share.token)),
                          ),
                        IconButton(
                          tooltip: t('share.revoke'),
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: () async {
                            final ok = await confirm(context,
                                title: t('share.revokeTitle', {'name': share.recipient}),
                                text: t('share.revokeText'),
                                confirmLabel: t('share.revoke'),
                                danger: true);
                            if (!ok) return;
                            try {
                              await api.revokeShare(doc.id, share.id);
                              session.changed({Topic.shares});
                              if (context.mounted) showMessage(context, t('share.revoked'));
                            } catch (e) {
                              if (context.mounted) showError(context, e);
                            }
                          },
                        ),
                      ]),
                    ),
                  ),
              ]),
            ),
          );
        },
      );
}
