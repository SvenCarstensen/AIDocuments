// Die Dokumentarten, aus denen die KI wählt. Gespeichert wird der deutsche Name, angezeigt die Übersetzung
// (wie frontend/src/lib/documentTypes.ts).

import 'i18n.dart';

const _keys = {
  'Rechnung': 'invoice',
  'Angebot': 'quote',
  'Bestellung': 'order',
  'Lieferschein': 'deliveryNote',
  'Mahnung': 'paymentReminder',
  'Vertrag': 'contract',
  'Kündigung': 'cancellation',
  'Kontoauszug': 'bankStatement',
  'Versicherung': 'insurance',
  'Steuer': 'tax',
  'Gehaltsabrechnung': 'payslip',
  'Behördenschreiben': 'officialLetter',
  'Bescheinigung': 'certificate',
  'Zeugnis': 'reference',
  'Arztbrief': 'medicalLetter',
  'Brief': 'letter',
  'Bericht': 'report',
  'Anleitung': 'manual',
  'Formular': 'form',
  'Sonstiges': 'other',
};

String documentTypeLabel(String value) => _keys.containsKey(value) ? t('documentTypes.${_keys[value]}') : value;

/// Eine Eingabe – übersetzt oder gespeichert – als zu speichernder Name.
String documentTypeValue(String input) {
  final wanted = input.trim().toLowerCase();
  for (final stored in _keys.keys) {
    if (stored.toLowerCase() == wanted || documentTypeLabel(stored).toLowerCase() == wanted) return stored;
  }
  return input.trim();
}

List<String> documentTypeOptions(Iterable<String> inUse) {
  final labels = {..._keys.keys, ...inUse}.map(documentTypeLabel).toSet().toList()..sort();
  return labels;
}
