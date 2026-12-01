// Mehrsprachigkeit: dieselben Übersetzungsdateien wie die Web-Oberfläche (assets/locales, siehe tool/sync_locales.sh),
// ergänzt um die Texte, die es nur in der App gibt (assets/app_locales). Ein kleiner Nachbau von i18next:
// verschachtelte Schlüssel, {{platzhalter}}, {{count, number}} und Pluralformen key_one/key_other/….

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

const fallbackLanguage = 'en';

/// Die Sprachen in ihrer eigenen Schreibweise – wie in der Web-Oberfläche.
const nativeLanguageNames = <String, String>{
  'bg': 'Български', 'cs': 'Čeština', 'da': 'Dansk', 'de': 'Deutsch', 'el': 'Ελληνικά', 'en': 'English',
  'es': 'Español', 'et': 'Eesti', 'fi': 'Suomi', 'fr': 'Français', 'ga': 'Gaeilge', 'hr': 'Hrvatski',
  'hu': 'Magyar', 'it': 'Italiano', 'lt': 'Lietuvių', 'lv': 'Latviešu', 'mt': 'Malti', 'nl': 'Nederlands',
  'pl': 'Polski', 'pt': 'Português', 'ro': 'Română', 'sk': 'Slovenčina', 'sl': 'Slovenščina', 'sv': 'Svenska',
  'nb': 'Norsk bokmål', 'is': 'Íslenska', 'uk': 'Українська', 'ru': 'Русский', 'be': 'Беларуская',
  'sr': 'Српски', 'bs': 'Bosanski', 'mk': 'Македонски', 'sq': 'Shqip', 'tr': 'Türkçe', 'ca': 'Català',
  'lb': 'Lëtzebuergesch',
};

List<MapEntry<String, String>> get availableLanguages {
  final list = nativeLanguageNames.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
  return list;
}

class I18n extends ChangeNotifier {
  I18n._();
  static final I18n instance = I18n._();

  String _language = fallbackLanguage;
  Map<String, dynamic> _messages = {};
  Map<String, dynamic> _fallback = {};

  String get language => _language;

  /// Für Datum und Zahlen: Sprache mit Region des Geräts, wenn sie dazu passt (de_AT), sonst nur die Sprache.
  String get formatLocale {
    final device = PlatformDispatcher.instance.locale;
    if (device.languageCode == _language && device.countryCode != null) {
      final tag = '${device.languageCode}_${device.countryCode}';
      if (DateFormat.localeExists(tag)) return tag;
    }
    return DateFormat.localeExists(_language) ? _language : fallbackLanguage;
  }

  /// Für Accept-Language: so antwortet der Server (Fehlertexte) in derselben Sprache.
  String get acceptLanguage {
    final locale = formatLocale.replaceAll('_', '-');
    return locale.toLowerCase() == _language ? _language : '$locale, $_language;q=0.9';
  }

  Future<void> init() async {
    // Datums- und Zahlformate aller Sprachen (in der App enthalten, kein Nachladen)
    await initializeDateFormatting();
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString('language');
    String? chosen = stored != null && nativeLanguageNames.containsKey(stored) ? stored : null;
    if (chosen == null) {
      for (final locale in PlatformDispatcher.instance.locales) {
        var code = locale.languageCode.toLowerCase();
        if (code == 'no' || code == 'nn') code = 'nb';
        if (nativeLanguageNames.containsKey(code)) {
          chosen = code;
          break;
        }
      }
    }
    _fallback = await _load(fallbackLanguage);
    await _apply(chosen ?? fallbackLanguage);
  }

  Future<void> setLanguage(String code) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('language', code);
    await _apply(code);
    notifyListeners();
  }

  Future<void> _apply(String code) async {
    _language = code;
    _messages = code == fallbackLanguage ? _fallback : await _load(code);
    Intl.defaultLocale = formatLocale;
  }

  Future<Map<String, dynamic>> _load(String code) async {
    final result = <String, dynamic>{};
    try {
      result.addAll(jsonDecode(await rootBundle.loadString('assets/locales/$code.json')) as Map<String, dynamic>);
    } catch (_) {/* keine Datei – dann gilt die Rückfallsprache */}
    try {
      result['app'] = jsonDecode(await rootBundle.loadString('assets/app_locales/$code.json'));
    } catch (_) {/* App-Texte gibt es nicht in jeder Sprache */}
    return result;
  }

  static String? _lookup(Map<String, dynamic> messages, String key) {
    dynamic node = messages;
    for (final part in key.split('.')) {
      if (node is Map<String, dynamic> && node.containsKey(part)) {
        node = node[part];
      } else {
        return null;
      }
    }
    return node is String ? node : null;
  }

  String? _find(String key) => _lookup(_messages, key) ?? _lookup(_fallback, key);

  String _pluralCategory(num count) {
    try {
      return Intl.pluralLogic(count,
          zero: 'zero', one: 'one', two: 'two', few: 'few', many: 'many', other: 'other', locale: _language);
    } catch (_) {
      return count == 1 ? 'one' : 'other';
    }
  }

  /// Übersetzt einen Schlüssel; [params] füllt {{platzhalter}}, `count` wählt die Pluralform.
  String t(String key, [Map<String, Object?> params = const {}]) {
    String? text;
    final count = params['count'];
    if (count is num) {
      final category = _pluralCategory(count);
      text = _find('${key}_$category') ?? _find('${key}_other');
    }
    text ??= _find(key);
    if (text == null) return key;
    return interpolate(text, params);
  }

  String interpolate(String text, Map<String, Object?> params) {
    var result = text.replaceAllMapped(RegExp(r'\{\{\s*([a-zA-Z0-9_]+)\s*(?:,\s*([a-zA-Z]+))?\s*\}\}'), (match) {
      final value = params[match.group(1)];
      if (value == null) return '';
      if (match.group(2) == 'number' && value is num) return NumberFormat.decimalPattern(formatLocale).format(value);
      return value.toString();
    });
    // Auszeichnungen für die Web-Oberfläche (<count>…</count>, <add>…</add>) – hier nur der Text
    result = result.replaceAll(RegExp(r'</?[a-zA-Z0-9]+>'), '');
    return result;
  }
}

/// Kurzform für Übersetzungen überall in der App.
String t(String key, [Map<String, Object?> params = const {}]) => I18n.instance.t(key, params);
