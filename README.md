# Word of the Day (המילה היומית)

Android app (Flutter) that sends a daily notification with a Hebrew word, at a
time set in the settings. Opening it shows the definition, example sentences,
the English translation, where the word comes from, its root and other words
from the same root, and links to the Hebrew/English Wikipedia articles.

- Mostly archaic and elevated words are picked (לשון המקרא, חז"ל, מליצה,
  ארכאי...); the most common words never come up and loanwords hardly ever
  (weights in `AppState.rarityWeights` and `AppState.registerWeights`; the
  register comes from `register()` in `tool/build_words.py`).
- "סמן מילה זו כמוכרת" blocks a word for good; other words may come back
  after `AppState.repeatGapDays` days.
- Notifications are scheduled `AppState.daysAhead` days ahead and are renewed
  every time the app is opened.

## Word data

`assets/words.json` is generated from the Hebrew Wiktionary dump (CC BY-SA) and
a word-frequency list; see the header of `tool/build_words.py`.

## Build

```
flutter test
flutter build apk --release
```
