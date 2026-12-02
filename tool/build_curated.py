"""Builds assets/words.json from the hand-picked list in curated.json.

Usage:
  python tool/build_curated.py <hewiktionary-pages-articles.xml.bz2> <old_words.json>

  dump: https://dumps.wikimedia.org/hewiktionary/latest/hewiktionary-latest-pages-articles.xml.bz2
  old_words.json: the generated list of commit 5f091ae, for origins and roots:
      git show 5f091ae:assets/words.json > old_words.json

curated.json holds {"w": word, "i": what it replaces}; lines starting with //
are left out. curated_fixes.txt picks meanings and fixes entries, and
curated_examples.txt (word|sentence, the word in *stars*) adds sentences.
"""
import json
import os
import re
import sys

import build_words as b

HERE = os.path.dirname(os.path.abspath(__file__))


def read(name):
    with open(os.path.join(HERE, name), encoding='utf-8') as f:
        return f.read()


def load_list():
    lines = [l for l in read('curated.json').splitlines() if not l.lstrip().startswith('//')]
    return json.loads(re.sub(r',(\s*\])', r'\1', '\n'.join(lines)))


def load_fixes():
    fixes = {}
    for line in read('curated_fixes.txt').splitlines():
        if not line or line.startswith('#'):
            continue
        word, _, rule = line.partition('|')
        fix = fixes.setdefault(word, {})
        if rule == '-':
            fix['drop'] = True
        elif rule.isdigit():
            fix['sense'] = int(rule)
        else:
            key, _, value = rule.partition('=')
            fix[key] = value
    return fixes


def load_examples():
    examples = {}
    path = os.path.join(HERE, 'curated_examples.txt')
    if os.path.exists(path):
        for line in read('curated_examples.txt').splitlines():
            if line and not line.startswith('#'):
                word, _, text = line.partition('|')
                examples[word] = re.sub(r'\*([^*]+)\*', r'<b>\1</b>', text)
    return examples


def skeleton(word):
    """The word without the vav and yod that spelling may add or leave out."""
    return re.sub('(?<=.)[וי]', '', word)


def senses_of(text):
    """Every meaning of a page, in the order review used: (heading, body, sense)."""
    found = []
    for heading, body in b.sections(text):
        cur = None
        for raw in re.split(r'^===', body, flags=re.M)[0].split('\n'):
            raw = raw.strip()
            if re.match(r'^#[:*]', raw):
                if cur is not None and 'משפט מדגים' not in raw:
                    ex = b.parse_example(raw[1:])
                    if ex:
                        cur['x'].append(ex)
            elif raw.startswith('#') and not raw.startswith('##'):
                line = b.Line()
                d = re.sub(r'</?b>', '', line.clean(raw[1:]).partition(b.SRC)[0]).strip(' .;,')
                cur = None
                if d:
                    cur = {'d': d, 't': [t for t in dict.fromkeys(line.tags) if len(t) > 1][:3], 'x': []}
                    found.append((heading, body, cur))
    return found


def best_examples(examples):
    short = sorted((e for e in examples if len(e['t']) <= b.MAX_EXAMPLE_LEN), key=b.example_rank)
    return ([e for e in short if e['k'] == 'm'][:1] + [e for e in short if e['k'] == 's'][:1])


def build_entry(word, text, fix, example):
    """The one meaning of the word that the list is about."""
    found = senses_of(text) if text else []
    number = fix.get('sense', 1)
    head, body, sense = word, '', None
    if 'd' in fix:
        sense = {'d': fix['d'], 't': [], 'x': []}
        number = 0
    elif len(found) >= number:
        heading, body, sense = found[number - 1]
        head = re.sub(r'</?b>', '', b.Line().clean(heading))
        if not b.HEB_WORD.match(b.NIKUD.sub('', head).replace('־', '').replace(' ', '')):
            head = word
    if sense is None:
        return None
    sense['x'] = best_examples(sense['x'])
    if example:
        sense['x'] = [{'t': example, 's': '', 'k': 'm'}] + [e for e in sense['x'] if e['k'] == 's']
    pos = re.sub(r'[־\-]', ' ', b.param(body, 'חלק דיבר'))
    gender = b.param(body, 'מין')
    if not re.match(r'^[א-ת ,/]{0,20}$', gender):
        gender = ''
    english = []
    # a page's translations belong to its first meaning
    if number == 1:
        for part in re.finditer(r'^===\s*תרגום\s*===\s*$(.*?)(?=^===|\Z)', body, re.M | re.S):
            line = b.Line()
            line.clean(part.group(1))
            english += [e for e in line.english if re.match(r"^[A-Za-z][A-Za-z '\-().,/]*$", e)]
    entry = {'h': head, 'p': pos, 'g': gender, 's': [sense], 'en': list(dict.fromkeys(english))[:4]}
    roots = b.parse_roots(body)
    if roots:
        entry['rt'] = ' / '.join(r for r, _ in roots)
    return entry


def main():
    dump, old_path = sys.argv[1:3]
    items, fixes, examples = load_list(), load_fixes(), load_examples()
    wanted = {skeleton(x['w']) for x in items}
    pages = {t: x for t, x in b.read_pages(dump) if skeleton(t) in wanted}
    spelled = {}
    for title in pages:
        spelled.setdefault(skeleton(title), title)
    with open(old_path, encoding='utf-8') as f:
        old = {w['w']: w for w in json.load(f)}

    words, skipped = [], []
    for item in items:
        word, fix = item['w'], fixes.get(item['w'], {})
        if fix.get('drop'):
            continue
        title = word if word in pages else spelled.get(skeleton(word))
        entry = build_entry(word, pages.get(title, ''), fix, examples.get(word))
        if entry is None:
            skipped.append(word)
            continue
        out = {'w': word, 'i': fix.get('i', item['i']), 'r': 3, 'e': [entry]}
        # origin and related words, when the old list has the same vocalized word
        before = old.get(title)
        if before:
            for e in before['e']:
                if b.vowel_key(e['h']) == b.vowel_key(entry['h']):
                    entry.update({k: e[k] for k in ('o', 'op', 'oe', 'rt', 'rw') if k in e})
                    out.update({k: before[k] for k in ('he', 'en') if k in before})
                    break
        words.append(out)

    path = os.path.join(HERE, '..', 'assets', 'words.json')
    with open(path, 'w', encoding='utf-8', newline='\n') as f:
        json.dump(words, f, ensure_ascii=False, separators=(',', ':'))
    bare = [w['w'] for w in words if not w['e'][0]['s'][0]['x']]
    print('listed', len(items), 'written', len(words), 'without example', len(bare))
    print('no meaning found:', ' '.join(skipped))
    with open(os.path.join(HERE, '..', 'build', 'without_example.txt'), 'w', encoding='utf-8') as f:
        f.write('\n'.join('%s=%s' % (w['w'], w['i']) for w in words if w['w'] in bare))


if __name__ == '__main__':
    main()
