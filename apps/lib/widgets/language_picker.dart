import 'package:flutter/material.dart';

import '../core/i18n.dart';

/// Sprachwahl – schon vor der Anmeldung erreichbar.
Future<void> chooseLanguage(BuildContext context) async {
  final current = I18n.instance.language;
  final chosen = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (context, controller) => ListView(
        controller: controller,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(t('common.language'), style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final language in availableLanguages)
            ListTile(
              title: Text(language.value),
              trailing: language.key == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(context, language.key),
            ),
        ],
      ),
    ),
  );
  if (chosen != null && chosen != current) await I18n.instance.setLanguage(chosen);
}

class LanguageButton extends StatelessWidget {
  const LanguageButton({super.key});
  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: () => chooseLanguage(context),
        icon: const Icon(Icons.translate, size: 18),
        label: Text(nativeLanguageNames[I18n.instance.language] ?? I18n.instance.language),
      );
}
