"""Builds assets/words.json from a Hebrew Wiktionary dump.

Usage:
  python -I tool/build_words.py <hewiktionary-pages-articles.xml.bz2> <he_full.txt> <wiki_cache.json>
      <kaikki.org-dictionary-Hebrew.jsonl> <out.json>

Sources:
  dump: https://dumps.wikimedia.org/hewiktionary/latest/hewiktionary-latest-pages-articles.xml.bz2
  frequency list: https://github.com/hermitdave/FrequencyWords (content/2018/he/he_full.txt)
  English Wiktionary: https://kaikki.org/dictionary/Hebrew/kaikki.org-dictionary-Hebrew.jsonl

Only single words that have an English translation and at least one meaning
with a real definition and an everyday example sentence are kept. Examples are
marked 'k': 'm' (everyday) or 's' (quotes from the Bible, Talmud and other
classical sources). Every word gets a rarity 1..5 (5 = rarest) from the
frequency list, 'hi' (see register(): 1..3 for archaic or elevated language,
-1 for loanwords, left out for 0), and the Hebrew/English Wikipedia titles when
such pages exist.
Entries may also have 'o' (origin paragraphs from the גיזרון section), 'op'
(the stages of the word, oldest first, from {{גלגול}} or else from English
Wiktionary), 'oe' (English Wiktionary's etymology, in English), 'rt' (the root,
e.g. 'ב־י־ן') and 'rw' (up to MAX_RELATED [word, short meaning] pairs from the
same root, most common first). A word of the same root is listed only when its
meaning is still connected (see add_related), which needs
`pip install sentence-transformers`.
"""
import bz2
import collections
import io
import json
import os
import re
import sys
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8')

EQ = '\u0002'  # stands for {{=}} until templates are resolved
SRC = '\u0001'  # separates a quote from its source
MAX_SECTIONS = 3
MAX_SENSES = 4
MAX_EXAMPLES = 2
MAX_EXAMPLE_LEN = 320
MAX_ORIGIN = 6
MAX_ORIGIN_LEN = 1200
MAX_EN_ORIGIN_LEN = 1200
MAX_RELATED = 8
MAX_GLOSS = 45
SIM_MODEL = 'sentence-transformers/paraphrase-multilingual-mpnet-base-v2'
SIM_KEEP = 0.42  # likeness of meaning enough on its own
SIM_WITH_LINK = 0.3  # enough when one word links to or mentions the other
SIM_WITH_USE = 0.1  # enough when one word is used to define the other
EN_PATH_TEMPLATES = {'inh', 'inh+', 'der', 'der+', 'bor', 'bor+', 'lbor', 'slbor', 'ubor',
                     'learned borrowing', 'calque', 'clq'}
# English words that say nothing about a meaning
EN_STOP = set('''the and for with from into onto that this which who whom what one ones someone
something somebody anything thing things person people act action state quality being make
made making get give take put have has having not non all any some other another its his her
their they them used use using also very more most much many way part kind type form sort
place time manner process result condition being become cause caused relating related pertaining
especially usually often certain specific general particular something someone etc see also
literally figuratively plural singular verb noun adjective adverb abbreviation alternative
spelling form of to be is are was were by on in at as or an a up out off over under about
young old new good bad great small large big little long short high low self himself herself
itself oneself themselves'''.split())

NIKUD = re.compile(r'[֑-ׇ]')
HEB_WORD = re.compile(r'^[א-ת]{2,}$')
SKIP_POS = ('פרטי', 'תחילית', 'סופית', 'צרף', 'צירוף', 'ביטוי', 'היגד', 'אות')
TAG_TEMPLATES = {
    'מקרא': 'לשון המקרא', 'חזל': 'לשון חז"ל', 'סלנג': 'סלנג', 'עממי': 'עממי',
    'בהשאלה': 'בהשאלה', 'חידוש': 'חידוש',
}
TAG_ARG_TEMPLATES = ('רובד', 'משלב', 'הקשר')
LAYERS = {'חזל': 'לשון חז"ל', 'מקרא': 'לשון המקרא', 'תנך': 'לשון המקרא'}
AUTHOR_FIRST = ('צטבי', 'צטשיר', 'צטזמר', 'צטספר', 'צט/שיר')
QUOTE_PREFIX = {
    'צט/משנה': 'משנה', 'צט/בבלי': 'תלמוד בבלי', 'צט/ירושלמי': 'תלמוד ירושלמי',
    'צט/ירושלמי הלכה': 'תלמוד ירושלמי', 'צט/תוספתא': 'תוספתא', 'צט/רבה': 'מדרש רבה',
    'צט/הכוזרי': 'ספר הכוזרי', 'צט/אונקלוס': 'תרגום אונקלוס', 'צט/תנחומא': 'מדרש תנחומא',
    'צטפדיה': 'ויקיפדיה',
}
QUOTE_OTHER = ('הדגשה', 'עיתונות', 'מאגרים', 'ציטוטון', 'ציטוט')
# Quotes from the classical sources (Bible, Mishna, Talmud...); other examples count as everyday.
CLASSICAL_QUOTES = ('צט', 'צטספר', 'הדגשה', 'מאגרים', 'פסוק')
ARAMAIC = {'ליה', 'להו', 'ביה', 'מיניה', 'דלא', 'הכי', 'היכי', 'תנא', 'תניא', 'איתא', 'קא',
           'ניהו', 'הוה', 'איכא', 'ליכא', 'אית', 'לית', 'מאי', 'נמי', 'בעי'}
# Pages in these categories are not everyday Hebrew words (Aramaic, names, places).
SKIP_CATEGORIES = ('ארמית', 'דמויות', 'שמות פרטיים', 'שמות משפחה', 'ערים', 'יישובים')
# Register of a word (see register()): tags of archaic or elevated language, of the
# older layers of Hebrew, and of modern everyday language.
HIGH_TAGS = {'ארכאי', 'מליצה', 'מיושן', 'לא בשימוש', 'ספרותי', 'גבוהה', 'לשון גבוהה', 'שירה', 'פיוט'}
LAYER_TAGS = {'לשון חז"ל', 'לשון המקרא', 'המקרא', 'חז"ל', 'הביניים', 'לשון ימי הביניים'}
MODERN_TAGS = {'עברית חדשה', 'חדשה', 'סלנג', 'עממי'}
EN_HIGH_TAGS = {'archaic', 'dated', 'literary', 'obsolete', 'formal', 'poetic'}
LOAN_LANGS = ('אנגלית|יוונית|לטינית|צרפתית|גרמנית|רוסית|יידיש|איטלקית|ספרדית|ערבית|טורקית|פרסית'
              '|הולנדית|פולנית|יפנית|סינית|פורטוגזית|סנסקריט|הונגרית|לועזית|בינלאומי')
EN_LOAN = re.compile(r'(?:Borrowed|borrowing|[Ff]rom) (?:from )?(?:English|French|German|Latin|Ancient Greek'
                     r'|Greek|Russian|Yiddish|Italian|Spanish|Arabic|Turkish|Persian|New Latin|Medieval Latin'
                     r'|Polish|Dutch|Japanese|Portuguese|Sanskrit)')
TEXT_ARG_TEMPLATES = ('שם מדעי', 'יוונית', 'ערבית', 'ארמית', 'אכדית', 'לטינית', 'אנגלית')


def is_url_like(s):
    return bool(re.search(r'https?:|www\.|\.(asp|html?|php)|[?/]|' + EQ, s)) or not re.search(r'[א-ת]', s)


def split_args(body):
    parts = body.split('|')
    name = parts[0].strip().replace('‏', '')
    pos, named = [], {}
    for p in parts[1:]:
        m = re.match(r'^\s*([\wא-ת" ]{1,25}?)\s*=(.*)$', p, re.S)
        if m:
            named[m.group(1).strip()] = m.group(2).strip()
        else:
            pos.append(p.strip())
    return name, pos, named


class Line:
    """Cleans one wikitext line, collecting tags and English translations."""

    def __init__(self):
        self.tags = []
        self.english = []
        self.quotes = []

    def template(self, body):
        if body.strip() == '=':
            return EQ
        name, pos, named = split_args(body)
        if name == 'ת':
            if pos and pos[0] == 'אנגלית':
                self.english += [p for p in pos[1:] if p]
            return ''
        if name in TAG_TEMPLATES:
            self.tags.append(TAG_TEMPLATES[name])
            return ''
        if name in TAG_ARG_TEMPLATES:
            self.tags += [LAYERS.get(p, p) for p in pos if p]
            return ''
        if name == 'ש':
            return ' '
        if name == 'פסוק':
            self.quotes.append(name)
            return ''
        if name in TEXT_ARG_TEMPLATES:
            return pos[0] if pos else ''
        if name.startswith('צט') or name in QUOTE_OTHER:
            return self.quote(name, pos, named)
        return ''

    def quote(self, name, pos, named):
        self.quotes.append(name)
        text = pos[0] if pos else named.get('תוכן', '')
        rest = [p for p in pos[1:] if p]
        if name == 'צט/תנ"ך':
            src = ' '.join(rest[:2]) + (', ' + rest[2] if len(rest) > 2 else '')
        elif name in QUOTE_PREFIX:
            ref = ' '.join(rest[:2]) + (', ' + rest[2] if len(rest) > 2 else '')
            src = QUOTE_PREFIX[name] + (', ' + ref if ref else '')
        else:
            rest = [p for p in rest if not is_url_like(p)]
            if name in AUTHOR_FIRST:
                rest.reverse()
            src = ', '.join(rest[:2]) or named.get('מקור', '')
        return text + SRC + src

    def clean(self, s):
        s = re.sub(r'<!--.*?-->', '', s, flags=re.S)
        s = re.sub(r'<ref[^>]*/>|<ref[^>]*>.*?</ref>', '', s, flags=re.S)
        s = re.sub(r'\[\[(?:תמונה|קובץ|File|Image):[^\]]*\]\]', '', s)
        s = re.sub(r'\[\[(?:[^\]|]*\|)?([^\]]*)\]\]', r'\1', s)
        s = re.sub(r'\[https?:[^\s\]]*\s*([^\]]*)\]', r'\1', s)
        while True:
            new = re.sub(r'\{\{([^{}]*)\}\}', lambda m: self.template(m.group(1)), s)
            if new == s:
                break
            s = new
        s = re.sub(r"'''(.+?)'''", r'<b>\1</b>', s)
        s = s.replace("''", '').replace(EQ, '=')
        s = re.sub(r'<br\s*/?>', ' ', s)
        s = re.sub(r'<(?!/?b>)[^>]*>', '', s)
        s = re.sub(r'[{}\[\]]', '', s)
        s = s.replace('&nbsp;', ' ').replace('‏', '').replace('‎', '')
        s = re.sub(r'\(\s*\)', '', s)
        s = re.sub(r'\s+([.,;:])', r'\1', s)
        return re.sub(r'\s+', ' ', s).strip()


class OriginLine(Line):
    """Cleans a line of the etymology (גיזרון) section."""

    def __init__(self):
        super().__init__()
        self.path = []

    def template(self, body):
        name, pos, named = split_args(body)
        if name == 'גלגול':
            # the stages a word went through, oldest first: א=..., ב=..., ...
            self.path += [named[k] for k in sorted(named) if re.match(r'^[א-י]$', k) and named[k]]
            return ''
        if name in ('יוונית', 'ערבית'):
            return pos[0] + (' (%s)' % pos[1] if len(pos) > 1 and pos[1] else '') if pos else ''
        if name in ('אכדית', 'סורית'):
            return pos[-1] if pos else ''
        if name in ('יוניקוד', 'תעתיק', 'משמאל לימין', 'שורש'):
            return pos[0] if pos else ''
        if name.startswith('שרש'):
            return '־'.join(p for p in pos if p)
        if name == 'לועזית':
            return 'מ%s:' % pos[0] if pos else ''
        if name == 'תרגום שאילה':
            return 'תרגום שאילה מ%s:' % pos[0] if pos else 'תרגום שאילה'
        if name == 'חידוש':
            return 'חידוש של %s.' % pos[0] if pos else ''
        if name == 'משקל':
            return 'במשקל %s' % pos[0] if pos else ''
        if name == 'תנ"ך' and len(pos) >= 3:
            return '(%s %s, %s)' % tuple(pos[:3])
        return super().template(body)


def parse_origin(body):
    """The etymology as up to MAX_ORIGIN paragraphs, plus the word's path when it is given."""
    items, path = [], []
    for raw in re.split(r'\n(?=[#*:])', body.strip()):
        line = OriginLine()
        s = line.clean(raw.lstrip('#*: ').replace('<---', '←'))
        s = re.sub(r'\s*' + SRC + r'\s*([^' + SRC + r']*)', lambda m: ' (%s)' % m.group(1) if m.group(1) else '', s)
        s = re.sub(r'</?b>', '', s).strip(' ,;')
        # sentences that point at other parts of the page ("בפסוק לעיל") or list terminology dictionaries
        s = ' '.join(x for x in re.split(r'(?<=[.!?])\s+', s)
                     if not re.search(r'לעיל|להלן|קישור|עיינו|ראו |מונחי ', x))
        path += [line.clean(p) for p in line.path]
        if line.tags and s:
            s = '(%s) %s' % (', '.join(dict.fromkeys(line.tags)), s)
        if not s:
            continue
        if re.match(r'^[#*:]{2}', raw) and items:
            items[-1].append(s)  # a sub-item belongs to the item above it
        else:
            items.append([s])
    paragraphs = []
    for first, *subs in items:
        if len(first) > MAX_ORIGIN_LEN:
            continue  # a long linguistic discussion
        text = first
        for sub in subs:
            if len(text) + len(sub) > MAX_ORIGIN_LEN:
                break
            text += '\n• ' + sub
        # "מיוונית." alone tells nothing, nor does a list header without its list
        if len(re.findall(r'\w+', text)) >= 3 and not text.endswith(':'):
            paragraphs.append(text)
    return paragraphs[:MAX_ORIGIN], path


def clean_source(s):
    s = re.sub(r'</?b>', '', s).strip(' ()–-,')
    return s if 1 < len(s) <= 90 else ''


def parse_example(raw):
    line = Line()
    s = line.clean(raw.lstrip('*: '))
    text, _, src = s.partition(SRC)
    src = src.replace(SRC, ' ')
    if not src:
        # "quote" (source) written out by hand
        m = re.match(r'^(.*\S)\s*\(([^()]{3,80})\)\s*\.?$', text)
        if m and '<b>' not in m.group(2):
            text, src = m.group(1), m.group(2)
    text = text.strip(' "”“')
    if len(re.sub(r'</?b>', '', text)) < 8 or not re.search(r'[א-ת]', text):
        return None
    if '|' in text:  # leftovers of a template that was not parsed
        return None
    if text.count('<b>') != text.count('</b>'):
        text = re.sub(r'</?b>', '', text)
    # fully vocalised text is classical; a modern sentence may point a word or two
    vocalised = len(NIKUD.findall(text)) >= 0.4 * len(re.findall(r'[א-ת]', text))
    classical = (vocalised or is_aramaic(text)
                 or any(q.startswith('צט/') or q in CLASSICAL_QUOTES for q in line.quotes))
    return {'t': text, 's': clean_source(src), 'k': 's' if classical else 'm'}


def is_aramaic(text):
    return len(ARAMAIC.intersection(re.findall(r'[א-ת]+', text))) >= 2


def explains(d):
    """False for definitions that only point elsewhere or are a single word (e.g. a translation)."""
    plain = NIKUD.sub('', re.sub(r'\([^()]*\)', '', d)).strip(' .,;:')
    if re.match(r'^(ראו|ר\'|צורת|כתיב|נטיית|קיצור של|שם פרטי|שם משפחה)', plain):
        return False
    return len(re.findall(r'[א-ת"\']+', plain)) >= 2


def example_rank(ex):
    """Plain sentences before quotes, shorter first."""
    return (1 if ex['s'] else 0, len(ex['t']))


def param(text, key):
    m = re.search(r'\|\s*' + key + r'\s*=\s*([^\n|}]*)', text)
    return m.group(1).strip() if m else ''


FINALS = str.maketrans('ךםןףץ', 'כמנפצ')


def parse_roots(body):
    """The roots in the grammar box, as (shown as, key) pairs: ('ל־ח־ם', 'לחמ/ג').

    The key holds the homonym letter of roots that have several meanings (שרש3|ל|ח|ם|ג)."""
    m = re.search(r'\|\s*שורש(?:\s+וגזרה)?\s*=([^\n]*)', body)  # verbs: שורש וגזרה
    if not m:
        return []
    v = re.sub(r'<!--.*?-->', '', NIKUD.sub('', m.group(1)))
    found = []  # (letters, homonym)
    for t in re.finditer(r'\{\{\s*שרש(\d?)\s*\|([^{}]*)\}\}', v):
        args = [a.strip() for a in t.group(2).split('|') if '=' not in a]
        if t.group(1) in ('3', '4'):
            n = int(t.group(1))
            letters = args[:n]
            if letters and ' ' in letters[-1]:  # שרש3|ר|ו|ח ב
                letters[-1], _, extra = letters[-1].partition(' ')
                args = letters + [extra.strip()]
            found.append((letters, args[n] if len(args) > n else ''))
        elif args:
            root, _, homonym = args[0].partition(' ')
            found.append((list(root), homonym.strip()))
    if not found:
        for t in re.finditer(r'([א-ת](?:\s*[־\-]\s*[א-ת]){2,3})(?:\s*<small>\s*([א-ת])\s*</small>)?', v):
            found.append((re.findall(r'[א-ת]', t.group(1)), t.group(2) or ''))
    roots = []
    for letters, homonym in found:
        if 3 <= len(letters) <= 4 and all(re.fullmatch(r'[א-ת]', l) for l in letters):
            key = ''.join(letters).translate(FINALS)
            if re.fullmatch(r'[א-י]', homonym):
                key += '/' + homonym
            if key not in [k for _, k in roots]:
                roots.append(('־'.join(letters), key))
    return roots


def gloss(body):
    """The first definition of a section, to explain a related word."""
    for raw in body.split('\n'):
        if re.match(r'^#(?![:*#])', raw):
            d = re.sub(r'</?b>', '', Line().clean(raw[1:]).partition(SRC)[0]).strip(' ;,.')
            return d if explains(d) else ''
    return ''


def shorten(d):
    return d if len(d) <= MAX_GLOSS else d[:d.rfind(' ', 0, MAX_GLOSS)].rstrip(' ,;') + '…'


def sections(text):
    parts = re.split(r'^==\s*([^=\n][^\n]*?)\s*==\s*$', text, flags=re.M)
    return [(parts[i], parts[i + 1]) for i in range(1, len(parts) - 1, 2)]


def skipped(text):
    cats = re.findall(r'\[\[\s*קטגוריה\s*:([^\]|]*)', text)
    return any(k in c for c in cats for k in SKIP_CATEGORIES)


def parse_section(heading, body):
    head = Line().clean(heading)
    head = re.sub(r'</?b>', '', head)
    if not HEB_WORD.match(NIKUD.sub('', head).replace('־', '')):
        return None
    pos = re.sub(r'[־\-]', ' ', param(body, 'חלק דיבר'))
    if not pos and 'ניתוח דקדוקי לפועל' in body:
        pos = 'פועל'
    if any(k in pos for k in SKIP_POS):
        return None
    gender = param(body, 'מין')
    if not re.match(r'^[א-ת ,/]{0,20}$', gender):
        gender = ''
    parts = re.split(r'^===\s*(.*?)\s*===\s*$', body, flags=re.M)
    english, senses, origin, path = [], [], [], []
    for i in range(1, len(parts) - 1, 2):
        if parts[i].startswith('תרגום'):
            line = Line()
            line.clean(parts[i + 1])
            english += line.english
        elif parts[i] == 'גיזרון':
            origin, path = parse_origin(parts[i + 1])
    cur = None
    for raw in parts[0].split('\n'):
        raw = raw.strip()
        if re.match(r'^#[:*]', raw):
            if cur is not None and 'משפט מדגים' not in raw:
                ex = parse_example(raw[1:])
                if ex:
                    cur['x'].append(ex)
        elif raw.startswith('#') and not raw.startswith('##'):
            line = Line()
            d = line.clean(raw[1:]).partition(SRC)[0]
            d = re.sub(r'</?b>', '', d).strip(' ;,')
            d = re.sub(r'([,;])(?=[א-ת])', r'\1 ', d)
            english = line.english + english if not senses else english + line.english
            cur = {'d': d, 't': [t for t in dict.fromkeys(line.tags) if len(t) > 1][:3], 'x': []}
            if explains(d):
                senses.append(cur)
            else:
                cur = None
    for s in senses:
        short = sorted((e for e in s['x'] if len(e['t']) <= MAX_EXAMPLE_LEN), key=example_rank)
        s['x'] = ([e for e in short if e['k'] == 'm'][:MAX_EXAMPLES]
                  + [e for e in short if e['k'] == 's'][:MAX_EXAMPLES])
    # every meaning shown must come with an everyday sentence
    senses = [s for s in senses
              if any(e['k'] == 'm' and len(re.findall(r'[א-ת]+', e['t'])) >= 3 for e in s['x'])]
    if not senses:
        return None
    en = []
    for e in english:
        e = re.sub(r'\s+', ' ', re.sub(r'</?b>|[\[\]]', '', e)).strip()
        if e and re.match(r"^[A-Za-z][A-Za-z '\-().,/]*$", e) and e.lower() not in [x.lower() for x in en]:
            en.append(e)
    entry = {'h': head, 'p': pos, 'g': gender, 's': senses[:MAX_SENSES], 'en': en[:6]}
    if origin:
        entry['o'] = origin
    if len(path) > 1:
        entry['op'] = path
    roots = parse_roots(body)
    if roots:
        entry['rt'] = ' / '.join(r for r, _ in roots)
        entry['_rk'] = [k for _, k in roots]
    return entry


def en_stems(texts):
    """Rough stems of the meaningful English words in some glosses, to compare meanings."""
    stems = set()
    for t in texts:
        for w in re.findall(r'[a-z]{3,}', t.lower()):
            if w in EN_STOP:
                continue
            w = re.sub(r'(?:ings?|ed|es|s|ions?|ness|ly|ity|ment|ance|ence|er|ive|ful|al)$', '', w)
            if len(w) >= 3:
                stems.add(w[:6])
    return stems - EN_STOP


def links(body):
    """The words a section links to, without nikud."""
    return {NIKUD.sub('', x).strip() for x in re.findall(r'\[\[([^\]|#]+)', body) if ':' not in x}


class Meaning:
    """What tells whether two words of a root still share their meaning."""

    def __init__(self, links=(), en=(), roots=()):
        self.links = set(links)  # Hebrew words the entry links to or mentions
        self.en = set(en)  # stems of its English translations
        self.roots = set(roots)  # roots English Wiktionary gives it, as letter keys

    def add(self, other):
        self.links |= other.links
        self.en |= other.en
        self.roots |= other.roots


def root_index(pages, enwikt):
    """root key -> [(title, head, gloss)] for every word in the dictionary, and the
    Meaning of every (title, head)."""
    index, meanings = collections.defaultdict(list), {}
    for title, text in pages:
        if not HEB_WORD.match(title) or skipped(text):
            continue
        for heading, body in sections(text):
            head = re.sub(r'</?b>', '', Line().clean(heading))
            roots = parse_roots(body)
            g = gloss(body) if roots else ''
            if not g or not HEB_WORD.match(NIKUD.sub('', head).replace('־', '')):
                continue
            line = Line()
            line.clean(body)
            m = Meaning(links(body), en_stems(line.english))
            for info in enwikt.lookup(head, title):
                m.add(info.meaning)
            meanings[title, head] = m
            for _, key in roots:
                index[key].append((title, head, g))
    return index, meanings


def is_loan(w):
    """Whether the word was borrowed from a foreign language."""
    for e in w['e']:
        if (re.search(LOAN_LANGS, ' '.join(e.get('o', [])[:1])[:200])
                or EN_LOAN.search(e.get('oe', '')[:200])
                or (e.get('op') and not re.search(r'[א-ת]', e['op'][0]))):
            return True
    return False


def register(w, enwikt):
    """How elevated or old-fashioned the word is: 1..3 for high or archaic language,
    0 for a plain word, -1 for a loanword. Needs the rarity w['r'], since many
    words of the Bible or the Mishna are everyday words now."""
    senses = [s for e in w['e'] for s in e['s']]
    first = set(senses[0]['t'])
    tagged = lambda tags: sum(bool(tags & set(s['t'])) for s in senses)
    score = 0
    if HIGH_TAGS & first or tagged(HIGH_TAGS) * 2 > len(senses) or w['w'] in enwikt.high:
        score += 2
    elif tagged(HIGH_TAGS):
        score += 1
    if LAYER_TAGS & first or tagged(LAYER_TAGS) * 2 > len(senses):
        score += 2 if w['r'] >= 3 else 1
    examples = [x for s in senses for x in s['x']]
    if w['r'] >= 3 and sum(x.get('k') == 's' for x in examples) * 2 > len(examples):
        score += 1
    if MODERN_TAGS & first:
        score -= 2
    score = max(0, min(3, score))
    return score or (-1 if is_loan(w) else 0)


def add_related(words, index, meanings, freq):
    """Gives every entry the other words of its root whose meaning is still connected,
    the more common first.

    A multilingual sentence model compares the entry's definitions with the other word's
    first definition; a weaker likeness is enough when one word links to or mentions the
    other, and less still when one is used to define the other."""
    from sentence_transformers import SentenceTransformer  # pip install sentence-transformers

    todo = []  # (entry, text, [(title, head, definition, evidence)])
    for w in words:
        title = w['w']
        for entry in w['e']:
            me = meanings.get((title, entry['h']), Meaning())
            found = {}
            for key in entry.pop('_rk', []):
                # a root without a homonym letter matches all its homonyms, and the other way round
                letters = key.split('/')[0]
                for k in (key, letters) if '/' in key else [k for k in index if k.split('/')[0] == letters]:
                    for t, h, d in index.get(k, []):
                        if t == title or t in found:
                            continue
                        other = meanings[t, h]
                        if other.roots and letters not in other.roots:
                            continue  # English Wiktionary puts it under another root
                        found[t] = (t, h, d, t in me.links or title in other.links)
            if found:
                defs = ' ; '.join(s['d'] for s in entry['s'])
                found = {t: (t, h, d, 2 if uses(defs, t) or uses(d, title) else ev)
                         for t, (_, h, d, ev) in found.items()}
                text = entry['h'] + ': ' + defs
                todo.append((entry, text, list(found.values())))
    texts = sorted({x[1] for x in todo} | {h + ': ' + d for x in todo for _, h, d, _ in x[2]})
    print('comparing meanings of', len(texts), 'definitions')
    model = SentenceTransformer(SIM_MODEL)
    vectors = dict(zip(texts, model.encode(texts, batch_size=64, normalize_embeddings=True)))
    for entry, text, found in todo:
        keep = []
        for t, h, d, evidence in found:
            sim = float(vectors[text] @ vectors[h + ': ' + d])
            if sim >= (SIM_KEEP, SIM_WITH_LINK, SIM_WITH_USE)[evidence]:
                keep.append((t, h, d))
        keep.sort(key=lambda x: -freq.get(x[0], 0))
        if keep:
            entry['rw'] = [[h, shorten(d)] for _, h, d in keep[:MAX_RELATED]]


def uses(text, word):
    """Whether a definition uses a word, maybe after a prefix like ה, ב, ל, ו or ש."""
    return any(re.sub('^[הבלומשכ]{1,2}', '', w) == word or w == word
               for w in re.findall('[א-ת]+', NIKUD.sub('', text)))


def vowel_key(s):
    """A vocalized word without cantillation and meteg, its marks in a fixed order."""
    return unicodedata.normalize('NFC', re.sub(r'[֑-ֽ֯׀׃]', '', s)).strip()


class EnInfo:
    def __init__(self, ety, path, meaning):
        self.ety = ety
        self.path = path
        self.meaning = meaning


class EnWiktionary:
    """The Hebrew entries of English Wiktionary, as extracted by kaikki.org."""

    def __init__(self, path):
        self.voc = collections.defaultdict(list)
        self.plain = collections.defaultdict(list)
        self.high = set()  # spellings marked archaic, literary... in some sense
        with open(path, encoding='utf-8') as f:
            for raw in f:
                d = json.loads(raw)
                if d.get('lang_code') != 'he':
                    continue
                canon = next((x['form'] for x in d.get('forms', []) if 'canonical' in x.get('tags', [])),
                             d['word'])
                info = self.parse(d)
                self.voc[vowel_key(canon)].append(info)
                self.plain[NIKUD.sub('', d['word'])].append(info)
                if any(EN_HIGH_TAGS & set(x.get('tags', []) + x.get('raw_tags', []))
                       for x in d.get('senses', [])):
                    self.high.add(NIKUD.sub('', d['word']))

    @staticmethod
    def parse(d):
        templates = d.get('etymology_templates', [])
        roots, path = set(), []
        for t in templates:
            if t['name'] in ('he-rootbox', 'he-root'):
                letters = re.findall(r'[א-ת]', ' '.join(v for k, v in t['args'].items() if k.isdigit()))
                if 3 <= len(letters) <= 4:
                    roots.add(''.join(letters).translate(FINALS))
            elif t['name'] in EN_PATH_TEMPLATES and t.get('expansion'):
                step = re.sub(r'^(?:\w+ )*?(?:borrowed|inherited|derived|calque of|from)\s+(?:from\s+)?', '',
                              t['expansion'].strip()).strip()
                if step and step not in path:
                    path.append(step)
        glosses = [g for s in d.get('senses', []) for g in s.get('glosses', [])]
        mentioned = ' '.join([d.get('etymology_text', '')] + glosses
                             + [x.get('word', '') for k in ('derived', 'related') for x in d.get(k, [])]
                             + [v for t in templates for v in t['args'].values()])
        ety = re.sub(r'\s+', ' ', d.get('etymology_text', '')).strip()
        if len(ety) > MAX_EN_ORIGIN_LEN:
            ety = ety[:ety.rfind('. ', 0, MAX_EN_ORIGIN_LEN) + 1]
        meaning = Meaning({NIKUD.sub('', w) for w in re.findall(r'[א-ת֑-ׇ]{2,}', mentioned)},
                          en_stems(glosses), roots)
        return EnInfo(ety, path[::-1], meaning)

    def lookup(self, head, title):
        """The entries for a word, by its vocalized form, or by its spelling when all agree."""
        found = self.voc.get(vowel_key(head))
        if found:
            return found
        found = self.plain.get(title, [])
        return found if len({(i.ety, frozenset(i.meaning.roots)) for i in found}) == 1 else []


def add_en_origin(entry, title, enwikt):
    infos = enwikt.lookup(entry['h'], title)
    ety = next((i.ety for i in infos if i.ety), '')
    if ety:
        entry['oe'] = ety
    path = next((i.path for i in infos if i.path), [])
    if path and 'op' not in entry:
        entry['op'] = path + [entry['h']]


def parse_page(title, text):
    if not HEB_WORD.match(title) or skipped(text):
        return None
    entries = []
    for heading, body in sections(text):
        e = parse_section(heading, body)
        if e:
            entries.append(e)
    entries = entries[:MAX_SECTIONS]
    if not entries or not any(e['en'] for e in entries):
        return None
    if not any(s['x'] for e in entries for s in e['s']):
        return None
    m = re.search(r'ויקיפדיה\s*=\s*([^|}\n]+)', text)
    return {'w': title, 'e': entries, '_wp': m.group(1).strip() if m else ''}


def read_pages(path):
    with bz2.open(path, 'rb') as f:
        for _, el in ET.iterparse(f):
            if el.tag.rsplit('}', 1)[-1] != 'page':
                continue
            ns = el.find('{*}ns').text
            redirect = el.find('{*}redirect') is not None
            title = el.find('{*}title').text
            text = el.find('{*}revision/{*}text').text or ''
            el.clear()
            if ns == '0' and not redirect:
                yield title, text


def wiki_lookup(lang, titles, cache, cache_path, langlink=None):
    """Fills cache[lang][title] = {'t': real title, 'll': langlink, 'dis': bool} or None."""
    store = cache.setdefault(lang, {})
    todo = [t for t in dict.fromkeys(titles) if t and t not in store]
    for i in range(0, len(todo), 50):
        chunk = todo[i:i + 50]
        q = {'action': 'query', 'format': 'json', 'formatversion': '2', 'redirects': '1',
             'prop': 'pageprops' + ('|langlinks' if langlink else ''), 'ppprop': 'disambiguation',
             'titles': '|'.join(chunk)}
        if langlink:
            q.update({'lllang': langlink, 'lllimit': '500'})
        url = 'https://%s.wikipedia.org/w/api.php?%s' % (lang, urllib.parse.urlencode(q))
        req = urllib.request.Request(url, headers={'User-Agent': 'WordOfTheDayBuilder/1.0 (personal app)'})
        for attempt in range(8):
            try:
                data = json.load(urllib.request.urlopen(req, timeout=60))['query']
                break
            except urllib.error.HTTPError as e:
                if e.code != 429 or attempt == 7:
                    raise
                time.sleep(int(e.headers.get('Retry-After') or 0) or 5 * (attempt + 1))
        alias = {}
        for kind in ('normalized', 'redirects'):
            for r in data.get(kind, []):
                alias[r['from']] = r['to']
        pages = {p['title']: p for p in data.get('pages', [])}
        for t in chunk:
            real = alias.get(t, t)
            real = alias.get(real, real)
            p = pages.get(real)
            if not p or p.get('missing') or p.get('invalid'):
                store[t] = None
            else:
                ll = p.get('langlinks') or []
                store[t] = {'t': p['title'], 'll': ll[0]['title'] if ll else '',
                            'dis': 'pageprops' in p}
        if (i // 50) % 20 == 0:
            print('  %s.wikipedia %d/%d' % (lang, i + len(chunk), len(todo)))
            with open(cache_path, 'w', encoding='utf-8') as f:
                json.dump(cache, f, ensure_ascii=False)
        time.sleep(1)
    with open(cache_path, 'w', encoding='utf-8') as f:
        json.dump(cache, f, ensure_ascii=False)
    return store


def main():
    dump, freq_path, cache_path, kaikki, out = sys.argv[1:6]
    freq = {}
    with open(freq_path, encoding='utf-8') as f:
        for line in f:
            w, _, c = line.rstrip('\n').rpartition(' ')
            freq[w] = int(c)

    pages = list(read_pages(dump))
    words = [w for w in (parse_page(t, x) for t, x in pages) if w]
    print('words:', len(words))
    enwikt = EnWiktionary(kaikki)
    index, meanings = root_index(pages, enwikt)
    add_related(words, index, meanings, freq)
    for w in words:
        for e in w['e']:
            add_en_origin(e, w['w'], enwikt)
    print('with root:', sum(any('rt' in e for e in w['e']) for w in words),
          'with related words:', sum(any('rw' in e for e in w['e']) for w in words))
    print('with origin:', sum(any('o' in e or 'oe' in e for e in w['e']) for w in words),
          'with English origin:', sum(any('oe' in e for e in w['e']) for w in words),
          'with path:', sum(any('op' in e for e in w['e']) for w in words))

    cache = {}
    if os.path.exists(cache_path):
        with open(cache_path, encoding='utf-8') as f:
            cache = json.load(f)
    he_titles = [w['_wp'] or w['w'] for w in words]
    he = wiki_lookup('he', he_titles, cache, cache_path, langlink='en')
    first_en = [next((e['en'][0] for e in w['e'] if e['en']), '') for w in words]
    en = wiki_lookup('en', first_en, cache, cache_path)

    counts = sorted(freq.get(w['w'], 0) for w in words if freq.get(w['w'], 0) > 0)
    cuts = [counts[len(counts) * k // 4] for k in (1, 2, 3)]
    dist = [0] * 6
    for w, ht, et in zip(words, he_titles, first_en):
        c = freq.get(w['w'], 0)
        w['r'] = 5 if c == 0 else 4 - sum(c >= cut for cut in cuts)
        dist[w['r']] += 1
        reg = register(w, enwikt)
        if reg:
            w['hi'] = reg
        hp = he.get(ht)
        # a curated link is trusted; a same-named page only if it is not a disambiguation page
        if hp and (w['_wp'] or not hp['dis']):
            w['he'] = hp['t']
            if hp['ll']:
                w['en'] = hp['ll']
        if 'en' not in w and en.get(et) and not en[et]['dis']:
            w['en'] = en[et]['t']
        del w['_wp']
    print('rarity distribution 1..5:', dist[1:], 'cuts:', cuts)
    print('register -1..3:', collections.Counter(w.get('hi', 0) for w in words))
    print('high register:', ' '.join([w['w'] for w in words if w.get('hi', 0) >= 2 and w['r'] >= 3][::20]))
    print('with he wiki:', sum('he' in w for w in words), 'with en wiki:', sum('en' in w for w in words))

    with open(out, 'w', encoding='utf-8') as f:
        json.dump(words, f, ensure_ascii=False, separators=(',', ':'))
    print('wrote', out, os.path.getsize(out), 'bytes')


if __name__ == '__main__':
    main()
