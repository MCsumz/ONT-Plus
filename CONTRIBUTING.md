# Contributing to ONT+

Thanks for helping! ONT+ is its own app, built on
[OpenNutriTracker](https://github.com/simonoppowa/OpenNutriTracker). Please bring ONT+ matters here, not to
the original project.

## Report a bug or an idea

Open an [issue](https://github.com/MCsumz/ONT-Plus/issues/new/choose). For a bug, the app's log helps most:
**Settings → Log → Copy log**, then paste it into the form. Server addresses are left out of it, but have a
look before you post it, as it can name a food or barcode.

## Translate

The texts are in [`lib/l10n`](lib/l10n), one `intl_<language>.arb` file per language. Open the file on GitHub,
press the pencil, change the text on the right side of a line and propose the change. Texts a language does not
have yet appear in English; copy the line over from `intl_en.arb` to translate it.

## Contribute code

1. Fork the repository and branch off `main`; pull requests go to `main` too.
2. Set up Flutter with [GettingStarted.md](GettingStarted.md). The architecture and conventions are in
   [AGENTS.md](AGENTS.md).
3. New texts go into `lib/l10n/intl_en.arb`, followed by `flutter gen-l10n`.
4. `flutter analyze` and `flutter test` should pass. Add a test for what you change.
5. Keep a pull request to one thing and say in it what it changes for the user.

The original project's more detailed guide is kept in
[docs/upstream-contributing.md](docs/upstream-contributing.md). Its branches, project board and Weblate do not
apply to ONT+.
