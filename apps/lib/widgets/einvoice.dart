// Angaben einer E-Rechnung (ZUGFeRD/Factur-X, XRechnung) – exakt aus der XML-Datei, ohne KI.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/deliver.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class EInvoiceCard extends StatefulWidget {
  const EInvoiceCard({super.key, required this.doc});
  final Doc doc;
  @override
  State<EInvoiceCard> createState() => _EInvoiceCardState();
}

class _EInvoiceCardState extends State<EInvoiceCard> {
  bool _showLines = false;

  @override
  Widget build(BuildContext context) {
    final inv = widget.doc.eInvoice!;
    String money(double? v) => v == null ? '' : formatMoney(v, inv.currency);
    String percent(double? v) => v == null ? '' : '${formatNumber(v, maxFractionDigits: 2)} %';
    Widget copyRow(String label, String? value) => DetailRow(label, null,
        valueWidget: Row(children: [
          Expanded(child: SelectableText(value ?? '', style: const TextStyle(fontWeight: FontWeight.w600))),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: t('einvoice.copy', {'label': label}),
            icon: const Icon(Icons.copy, size: 16),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: value ?? ''));
              showMessage(context, t('einvoice.copied', {'label': label}));
            },
          ),
        ]));
    String party(EInvoiceParty? p) => p == null
        ? ''
        : [
            p.name,
            p.street,
            [p.postcode, p.city].where((s) => s != null).join(' '),
            p.country,
            if (p.vatId != null) '${t('einvoice.fields.vatId')} ${p.vatId}',
          ].where((s) => s != null && s.trim().isNotEmpty).join('\n');

    return SectionCard(
      title: t('einvoice.title'),
      icon: Icons.receipt_long_outlined,
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      trailing: TextButton(
        onPressed: () async {
          try {
            final name = '${inv.number ?? widget.doc.id}.xml';
            final file = await api.download(api.eInvoiceXmlPath(widget.doc.id), name);
            if (!context.mounted) return;
            await deliverFile(context, file, name: name, mimeType: 'application/xml');
          } catch (e) {
            if (context.mounted) showError(context, e);
          }
        },
        child: Text(t('einvoice.downloadXml')),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (inv.amountDue != null || inv.grossAmount != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(money(inv.amountDue ?? inv.grossAmount),
                  style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (inv.dueDate != null)
                Text(t('einvoice.dueOn', {'date': formatDate(inv.dueDate)}),
                    style: TextStyle(color: context.colors.onSurfaceVariant)),
            ]),
          ),
        if (inv.number != null) copyRow(t('einvoice.fields.number'), inv.number),
        if (inv.issueDate != null) DetailRow(t('einvoice.fields.issueDate'), formatDate(inv.issueDate)),
        if (inv.seller != null) DetailRow(t('einvoice.fields.seller'), party(inv.seller)),
        if (inv.buyer != null) DetailRow(t('einvoice.fields.buyer'), party(inv.buyer)),
        if (inv.buyerReference != null) DetailRow(t('einvoice.fields.buyerReference'), inv.buyerReference),
        if ((inv.allowanceTotal ?? 0) != 0) DetailRow(t('einvoice.fields.allowances'), money(-inv.allowanceTotal!)),
        if ((inv.chargeTotal ?? 0) != 0) DetailRow(t('einvoice.fields.charges'), money(inv.chargeTotal)),
        if (inv.netAmount != null) DetailRow(t('einvoice.fields.net'), money(inv.netAmount)),
        if (inv.taxes.isNotEmpty)
          for (final tax in inv.taxes) DetailRow(t('einvoice.fields.tax', {'rate': percent(tax.rate)}).trim(), money(tax.amount))
        else if (inv.taxAmount != null)
          DetailRow(t('einvoice.fields.tax', {'rate': ''}).trim(), money(inv.taxAmount)),
        if (inv.grossAmount != null) DetailRow(t('einvoice.fields.gross'), money(inv.grossAmount)),
        if ((inv.prepaidAmount ?? 0) != 0) DetailRow(t('einvoice.fields.prepaid'), money(-inv.prepaidAmount!)),
        if (inv.iban != null) copyRow('IBAN', inv.iban),
        if (inv.bic != null) DetailRow('BIC', inv.bic),
        if (inv.paymentReference != null) copyRow(t('einvoice.fields.reference'), inv.paymentReference),
        if (inv.paymentTerms != null) DetailRow(t('einvoice.fields.terms'), inv.paymentTerms),
        if (inv.lines.isNotEmpty) ...[
          TextButton(
            onPressed: () => setState(() => _showLines = !_showLines),
            child: Text(_showLines ? t('einvoice.lines.hide') : t('einvoice.lines.show', {'count': inv.lines.length})),
          ),
          if (_showLines)
            for (final line in inv.lines)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(line.name ?? ''),
                subtitle: Text([
                  if (line.quantity != null) '${formatNumber(line.quantity!, maxFractionDigits: 3)} ${line.unit ?? ''}'.trim(),
                  if (line.netPrice != null) money(line.netPrice),
                ].join(' × ')),
                trailing: Text(money(line.netAmount), style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
        ],
      ]),
    );
  }
}
