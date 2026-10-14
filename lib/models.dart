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

  const Entry(
      this.head, this.partOfSpeech, this.gender, this.senses, this.english);

  factory Entry.fromJson(Map<String, dynamic> j) => Entry(
        j['h'] as String,
        (j['p'] ?? '') as String,
        (j['g'] ?? '') as String,
        (j['s'] as List)
            .map((e) => Sense.fromJson(e as Map<String, dynamic>))
            .toList(),
        (j['en'] as List).cast<String>(),
      );
}

class Word {
  final String word;

  /// 1 (common) .. 5 (rare).
  final int rarity;
  final List<Entry> entries;
  final String? hebrewWikipedia;
  final String? englishWikipedia;

  const Word(this.word, this.rarity, this.entries,
      {this.hebrewWikipedia, this.englishWikipedia});

  factory Word.fromJson(Map<String, dynamic> j) => Word(
        j['w'] as String,
        j['r'] as int,
        (j['e'] as List)
            .map((e) => Entry.fromJson(e as Map<String, dynamic>))
            .toList(),
        hebrewWikipedia: j['he'] as String?,
        englishWikipedia: j['en'] as String?,
      );

  String get head => entries.first.head;
}
