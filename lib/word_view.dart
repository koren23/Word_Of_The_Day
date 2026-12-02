import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'models.dart';

Future<void> _open(String host, String title) => launchUrl(
      Uri.https(host, '/wiki/${title.replaceAll(' ', '_')}'),
      mode: LaunchMode.externalApplication,
    );

/// Turns `a <b>word</b> b` into spans with the word in bold.
List<TextSpan> _boldSpans(String text, Color highlight) {
  final spans = <TextSpan>[];
  final parts = text.split(RegExp(r'</?b>'));
  for (var i = 0; i < parts.length; i++) {
    if (parts[i].isEmpty) continue;
    spans.add(TextSpan(
      text: parts[i],
      style: i.isOdd
          ? TextStyle(fontWeight: FontWeight.bold, color: highlight)
          : null,
    ));
  }
  return spans;
}

/// Everything the app knows about one word.
class WordView extends StatelessWidget {
  final Word word;

  const WordView(this.word, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final e in word.entries) _EntryCard(e, word.instead),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            if (word.hebrewWikipedia != null)
              OutlinedButton.icon(
                icon: const Icon(Icons.public, size: 18),
                label: const Text('ויקיפדיה בעברית'),
                onPressed: () =>
                    _open('he.wikipedia.org', word.hebrewWikipedia!),
              ),
            if (word.englishWikipedia != null)
              OutlinedButton.icon(
                icon: const Icon(Icons.public, size: 18),
                label: const Text('ויקיפדיה באנגלית'),
                onPressed: () =>
                    _open('en.wikipedia.org', word.englishWikipedia!),
              ),
          ],
        ),
        TextButton(
          onPressed: () => _open('he.wiktionary.org', word.word),
          child: Text('חיפוש בוויקימילון',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.outline)),
        ),
      ],
    );
  }
}

class _EntryCard extends StatelessWidget {
  final Entry entry;
  final String instead;

  const _EntryCard(this.entry, this.instead);

  /// The everyday sentences, or the quotes from the sources.
  List<Widget> _examples(BuildContext context, {required bool classical}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final numbered = entry.senses.length > 1;
    return [
      for (final (i, s) in entry.senses.indexed)
        for (final x in s.examples.where((x) => x.classical == classical))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text.rich(
              TextSpan(children: [
                if (numbered) TextSpan(text: '${i + 1}. '),
                ..._boldSpans(x.text, scheme.primary),
                if (x.source.isNotEmpty)
                  TextSpan(
                    text: '  (${x.source})',
                    style: TextStyle(fontSize: 13, color: scheme.outline),
                  ),
              ]),
              style: theme.textTheme.bodyLarge
                  ?.copyWith(fontStyle: FontStyle.italic),
            ),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final numbered = entry.senses.length > 1;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: SelectableText(
                entry.head,
                textAlign: TextAlign.center,
                style: theme.textTheme.displaySmall
                    ?.copyWith(color: scheme.primary, height: 1.5),
              ),
            ),
            if (instead.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Center(
                  child: Text('במקום: $instead',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge),
                ),
              ),
            Center(
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                alignment: WrapAlignment.center,
                children: [
                  if (entry.partOfSpeech.isNotEmpty) _Tag(entry.partOfSpeech),
                  if (entry.gender.isNotEmpty) _Tag(entry.gender),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const _Label('פירוש'),
            for (final (i, s) in entry.senses.indexed) ...[
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text.rich(
                  TextSpan(children: [
                    if (numbered) TextSpan(text: '${i + 1}. '),
                    for (final t in s.tags)
                      TextSpan(
                        text: '($t) ',
                        style: TextStyle(color: scheme.outline),
                      ),
                    TextSpan(text: s.definition),
                  ]),
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            ],
            if (entry.senses.any((s) => s.examples.any((x) => !x.classical))) ...[
              const SizedBox(height: 16),
              const _Label('שימוש במשפט'),
              ..._examples(context, classical: false),
            ],
            if (entry.senses.any((s) => s.examples.any((x) => x.classical)))
              Theme(
                data: theme.copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: const _Label('מהמקורות'),
                  children: _examples(context, classical: true),
                ),
              )
            else
              const SizedBox(height: 16),
            if (entry.english.isNotEmpty) ...[
              const _Label('תרגום לאנגלית'),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: Text(
                  entry.english.join(', '),
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
            if (entry.origin.isNotEmpty ||
                entry.path.isNotEmpty ||
                entry.originEn.isNotEmpty) ...[
              const SizedBox(height: 16),
              const _Label('מקור המילה'),
              for (final (i, step) in entry.path.indexed) ...[
                if (i > 0)
                  Center(
                    child: Icon(Icons.arrow_downward,
                        size: 18, color: scheme.outline),
                  ),
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(step,
                      textDirection: _direction(step),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSecondaryContainer)),
                ),
              ],
              for (final o in entry.origin)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(o, style: theme.textTheme.bodyMedium),
                ),
              if (entry.originEn.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('מוויקימילון האנגלי',
                    style: theme.textTheme.labelMedium
                        ?.copyWith(color: scheme.outline)),
                const SizedBox(height: 4),
                SizedBox(
                  width: double.infinity,
                  child: Text(entry.originEn,
                      textDirection: TextDirection.ltr,
                      style: theme.textTheme.bodyMedium),
                ),
              ],
            ],
            if (entry.root.isNotEmpty) ...[
              const SizedBox(height: 16),
              const _Label('שורש'),
              const SizedBox(height: 6),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(entry.root,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(color: scheme.onSecondaryContainer)),
                ),
              ),
            ],
            if (entry.related.isNotEmpty) ...[
              const SizedBox(height: 16),
              const _Label('מילים מאותו שורש'),
              for (final (word, meaning) in entry.related)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(
                        text: word,
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    if (meaning.isNotEmpty) TextSpan(text: ' — $meaning'),
                  ]), style: theme.textTheme.bodyMedium),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Steps of a word's path may be written in English (from English Wiktionary).
TextDirection _direction(String s) =>
    RegExp(r'^[^֐-׿]*[A-Za-z*]').hasMatch(s)
        ? TextDirection.ltr
        : TextDirection.rtl;

class _Label extends StatelessWidget {
  final String text;

  const _Label(this.text);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(text,
        style: theme.textTheme.labelLarge
            ?.copyWith(color: theme.colorScheme.secondary));
  }
}

class _Tag extends StatelessWidget {
  final String text;

  const _Tag(this.text);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(text,
          style: TextStyle(fontSize: 12, color: scheme.onSecondaryContainer)),
    );
  }
}
