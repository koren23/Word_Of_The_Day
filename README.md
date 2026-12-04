# Word of the Day (המילה היומית)

Android app (Flutter) that sends a daily notification with a Hebrew word, at a
time set in the settings. Opening it shows the definition, example sentences,
the English translation, where the word comes from, its root and other words
from the same root, and links to the Hebrew/English Wikipedia articles.

- The words are hand-picked: lesser-known Hebrew words for familiar things,
  each shown with what it replaces ("במקום: מרפסת").
- Days chosen in the settings (by default Friday and Saturday) get no word and
  no notification.
- "סמן מילה זו כמוכרת" blocks a word for good; other words may come back
  after `AppState.repeatGapDays` days.
- Notifications are scheduled `AppState.daysAhead` days ahead and are renewed
  every time the app is opened.

## Word data

Edit `tool/curated.json` (start a line with `//` to leave a word out), then
regenerate `assets/words.json` with `tool/build_curated.py`; its header has the
usage. `tool/curated_fixes.txt` picks meanings and `tool/curated_examples.txt`
adds sentences. Definitions and quotes are mostly from the Hebrew Wiktionary
(CC BY-SA). `tool/build_words.py` built the earlier automatic list.

## Build

```
flutter test
flutter build apk --release
```
