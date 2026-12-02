class Example {
  /// The sentence; the word itself is wrapped in `<b>…</b>`.
  final String text;
  final String source;

  /// A quote from the Bible, the Talmud or another classical source, rather
  /// than an everyday sentence.
  final bool classical;

  const Example(this.text, this.source, {this.classical = false});

  factory Example.fromJson(Map<String, dynamic> j) => Example(
      j['t'] as String, (j['s'] ?? '') as String,
      classical: j['k'] == 's');
}

class Sense {
  final String definition;
  final List<String> tags;
  final List<Example> examples;

  const Sense(this.definition, this.tags, this.examples);

  factory Sense.fromJson(Map<String, dynamic> j) => Sense(
        j['d'] as String,
        (j['t'] as List).cast<String>(),
        (j['x'] as List)
            .map((e) => Example.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// One dictionary entry of a word (homographs have several).
class Entry {
  /// The word with nikud.
  final String head;
  final String partOfSpeech;
  final String gender;
  final List<Sense> senses;
  final List<String> english;

  /// Where the word comes from, one paragraph per item.
  final List<String> origin;

  /// The stages the word went through, oldest first, when they are known.
  final List<String> path;

  /// English Wiktionary's account of the word's origin, in English.
  final String originEn;

  /// The root letters, e.g. 'ב־י־ן'; several roots are joined with ' / '.
  final String root;

  /// Other words from the same root, as (word, short meaning).
  final List<(String, String)> related;

  const Entry(
      this.head, this.partOfSpeech, this.gender, this.senses, this.english,
      {this.origin = const [],
      this.path = const [],
      this.originEn = '',
      this.root = '',
      this.related = const []});

  factory Entry.fromJson(Map<String, dynamic> j) => Entry(
        j['h'] as String,
        (j['p'] ?? '') as String,
        (j['g'] ?? '') as String,
        (j['s'] as List)
            .map((e) => Sense.fromJson(e as Map<String, dynamic>))
            .toList(),
        (j['en'] as List).cast<String>(),
        origin: (j['o'] as List? ?? const []).cast<String>(),
        path: (j['op'] as List? ?? const []).cast<String>(),
        originEn: (j['oe'] ?? '') as String,
        root: (j['rt'] ?? '') as String,
        related: [
          for (final r in (j['rw'] as List? ?? const []))
            (r[0] as String, r[1] as String)
        ],
      );
}

class Word {
  final String word;

  /// The everyday word this one is a surprising name for.
  final String instead;

  /// 1 (common) .. 5 (rare).
  final int rarity;

  /// 1..3 for archaic or elevated language, 0 for a plain word, -1 for a
  /// loanword.
  final int register;
  final List<Entry> entries;
  final String? hebrewWikipedia;
  final String? englishWikipedia;

  const Word(this.word, this.rarity, this.entries,
      {this.instead = '',
      this.register = 0,
      this.hebrewWikipedia,
      this.englishWikipedia});

  factory Word.fromJson(Map<String, dynamic> j) => Word(
        j['w'] as String,
        j['r'] as int,
        (j['e'] as List)
            .map((e) => Entry.fromJson(e as Map<String, dynamic>))
            .toList(),
        instead: (j['i'] ?? '') as String,
        register: (j['hi'] ?? 0) as int,
        hebrewWikipedia: j['he'] as String?,
        englishWikipedia: j['en'] as String?,
      );

  String get head => entries.first.head;
}
