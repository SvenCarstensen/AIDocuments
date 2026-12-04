// Datum, Zahlen und Größen in der Schreibweise der gewählten Sprache – wie frontend/src/lib/format.ts.

import 'package:intl/intl.dart';

import 'i18n.dart';

String get _locale => I18n.instance.formatLocale;

/// "2025-03-14" (reines Datum) ohne Zeitzonenverschiebung lesen.
DateTime? parseDate(String? value) {
  if (value == null || value.isEmpty) return null;
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return DateTime.parse('${value}T12:00:00');
  return DateTime.tryParse(value)?.toLocal();
}

String formatDate(String? value) {
  final date = parseDate(value);
  return date == null ? '' : DateFormat.yMd(_locale).format(date);
}

String formatLongDate(String? value) {
  final date = parseDate(value);
  return date == null ? '' : DateFormat.yMMMMd(_locale).format(date);
}

String formatDateTime(String? value) {
  final date = parseDate(value);
  return date == null ? '' : DateFormat.yMd(_locale).add_Hm().format(date);
}

String formatNumber(num value, {int maxFractionDigits = 0}) {
  final format = NumberFormat.decimalPattern(_locale)..maximumFractionDigits = maxFractionDigits;
  return format.format(value);
}

String formatBytes(int bytes) {
  if (bytes < 1024) return t('common.fileSize.bytes', {'value': bytes.toString()});
  if (bytes < 1024 * 1024) return t('common.fileSize.kilobytes', {'value': (bytes / 1024).round().toString()});
  return t('common.fileSize.megabytes', {'value': formatNumber(bytes / 1024 / 1024, maxFractionDigits: 1)});
}

/// Heutiges Datum als JJJJ-MM-TT in der Ortszeit.
String todayIso() => isoDate(DateTime.now());

String isoDate(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

/// Tage von heute bis zu einem reinen Datum; negativ = vorbei.
int daysFromToday(String date) {
  final d = parseDate(date)!;
  final today = parseDate(todayIso())!;
  return (d.difference(today).inHours / 24).round();
}

String _relative(int value, String unit) {
  // Kein RelativeTimeFormat in Dart – kurze Formen genügen, die Sprache folgt den Übersetzungen der App.
  if (unit == 'day') {
    if (value == 0) return t('app.relative.today');
    if (value == 1) return t('app.relative.tomorrow');
    if (value == -1) return t('app.relative.yesterday');
  }
  final key = value < 0 ? 'app.relative.ago.$unit' : 'app.relative.in.$unit';
  return t(key, {'count': value.abs()});
}

/// "heute", "morgen", "vor 3 Tagen", "in 2 Wochen".
String formatDue(String date) {
  final days = daysFromToday(date);
  if (days.abs() < 14) return _relative(days, 'day');
  if (days.abs() < 60) return _relative((days / 7).round(), 'week');
  return formatDate(date);
}

String formatRelative(String? value) {
  final date = parseDate(value);
  if (date == null) return '';
  final seconds = date.difference(DateTime.now()).inSeconds;
  final abs = seconds.abs();
  if (abs < 45) return t('common.justNow');
  if (abs < 3600) return _relative((seconds / 60).round(), 'minute');
  if (abs < 86400) return _relative((seconds / 3600).round(), 'hour');
  if (abs < 86400 * 7) return _relative((seconds / 86400).round(), 'day');
  return formatDate(value);
}

/// Restdauer als grobe Angabe – "noch ca. 2 Std. 30 Min.".
String formatRemaining(int seconds) {
  final minutes = (seconds / 60).round();
  if (minutes < 1) return t('documents.progress.remainingLessThan', {'duration': t('app.duration.minutes', {'count': 1})});
  String duration;
  if (minutes < 60) {
    duration = t('app.duration.minutes', {'count': minutes});
  } else if (minutes < 48 * 60) {
    final rounded = (minutes / 5).round() * 5;
    final hours = rounded ~/ 60;
    final rest = rounded % 60;
    duration = t('app.duration.hours', {'count': hours});
    if (rest > 0) duration += ' ${t('app.duration.minutes', {'count': rest})}';
  } else {
    duration = t('app.duration.days', {'count': (seconds / 86400).round()});
  }
  return t('documents.progress.remaining', {'duration': duration});
}

String formatMoney(double value, String? currency) {
  try {
    return NumberFormat.currency(locale: _locale, name: currency ?? 'EUR', symbol: currency == null ? '' : null)
        .format(value);
  } catch (_) {
    return '${formatNumber(value, maxFractionDigits: 2)} ${currency ?? ''}'.trim();
  }
}
