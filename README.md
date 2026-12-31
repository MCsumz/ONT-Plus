<p align="center">
  <img alt="ONT+" src="assets/icon/ont_logo_square_color_white_1024x1024.png" width="120" />
</p>

<h1 align="center">ONT+</h1>

<p align="center">
  <b>A private nutrition tracker for Android and iPhone.</b><br />
  Free and open source. No account, no ads, no tracking. Your diary stays on your phone.
</p>

<p align="center">
  <a href="https://github.com/MCsumz/ONT-Plus/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/MCsumz/ONT-Plus?style=flat-square&color=22de5f" /></a>
  <a href="https://github.com/MCsumz/ONT-Plus/actions/workflows/ont-plus-tests.yml"><img alt="Tests" src="https://img.shields.io/github/actions/workflow/status/MCsumz/ONT-Plus/ont-plus-tests.yml?branch=main&style=flat-square&label=tests" /></a>
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-GPLv3-22de5f?style=flat-square" /></a>
  <img alt="Platform" src="https://img.shields.io/badge/platform-Android%20%7C%20iOS-lightgrey?style=flat-square" />
</p>

<p align="center">
  <img src="docs/screens/home.png" width="250" alt="Home with the calorie ring" />
  <img src="docs/screens/diary.png" width="250" alt="Diary with green and red days" />
  <img src="docs/screens/trends.png" width="250" alt="Trends" />
</p>
<p align="center">
  <img src="docs/screens/trends-dark.png" width="250" alt="Trends charts in dark mode" />
  <img src="docs/screens/settings-dark.png" width="250" alt="Settings in groups, dark mode" />
  <img src="docs/screens/profiles.png" width="250" alt="Switching between profiles" />
</p>

## What it does

- **Log fast:** search Open Food Facts, scan a barcode, use your own foods and recipes, or snap a photo
  for a quick entry. Drag foods into your own order or to another meal, swipe one away to delete (with a moment to undo), copy a meal or a whole day
  from any day to any other.
- **See your days:** swipe through days on Home, plan ahead, and spot every day at a glance in the
  Diary: green when you stayed within your goal, red when you went over.
- **Trends that tell you something:** streaks, averages, your week's rhythm, where your energy comes
  from, your favourite foods, plus hints worked out from your own data.
- **Weight, water and fasting:** a weight log with a target, a water goal, and a fasting timer that shows
  which stage you are in.
- **Sync without a cloud:** two phones sync directly over your Wi-Fi with a QR code. Or run the tiny
  [home sync server](tools/home_sync_server/README.md) at home and every phone keeps itself up to date
  while it is on your network. Everything is encrypted on the phone first.
- **A profile for everyone:** several people can use one phone or one home server, each with their own
  diary, foods, recipes, goals, theme and units.
- **Everything in one backup:** the JSON export holds your whole diary, photos and settings.
- **Updates in the app (Android):** ONT+ checks GitHub each time you open it and while it is open, shows what is new and installs with
  one tap. You can put it off, skip a version or turn the check off.
- **Feels good to use:** a liquid glass menu the page shines through, with a lens you can slide, a
  calorie ring that draws itself, calm slides between tabs and days. Everything stays still with your
  phone's reduce-motion setting.
- **Optional AI help:** with your own API key (Anthropic, OpenAI, OpenRouter) or your own server, type
  or photograph a meal and ONT+ finds the foods. The calories still come from the food databases
  ([how it works](docs/ai-architecture.md)).

## Install

**Android:** download `ONT-Plus-<version>-plus.apk` from the
[latest release](https://github.com/MCsumz/ONT-Plus/releases/latest), open it and allow the install.
Later updates come through the app.

**iPhone (iOS 15.5 or later):** the release also has an unsigned `ONT-Plus-<version>-plus.ipa`. Install it
with a sideloading tool that signs it with your own Apple ID, such as iloader, Sideloadly or AltStore. With a
free Apple ID the signature lasts 7 days. To update, install the newer IPA the same way; your data stays.

**Coming from OpenNutriTracker?** ONT+ is a separate app and installs next to it. Export JSON in
OpenNutriTracker (Settings → Export), then import it in ONT+ (You → Data → Export / Import App Data). You only enter your body
profile once more.

## Privacy

Your profile and diary live only on your phone, in a database encrypted with AES-256, with the key in the
Android Keystore or iOS Keychain. ONT+ sends no crash reports and no analytics, and has no account.

Only this leaves your phone:

| Where | When | What |
| :-- | :-- | :-- |
| [Open Food Facts](https://world.openfoodfacts.org/) | Searching or scanning a food, showing its picture | The search words or barcode |
| [GitHub](https://github.com/MCsumz/ONT-Plus) | Android, each time you open ONT+ and every 5 minutes while it is open, to look for an update (can be turned off) | Nothing about you |
| Your own home sync server | Only if you set one up | Your diary, encrypted with your passphrase |
| The AI provider you chose | Only with your own key or server | The meal you typed or photographed |

The details, including each AI provider's rules, are in [docs/privacy.md](docs/privacy.md).

<details>
<summary><b>Check that an APK is really from here</b></summary>

Every ONT+ release is signed with the same key. Its SHA-256 fingerprint:

```
bb588fd7ec0ca92449065c8e003e6f84a7355054912553ad4fd63cf86d69a2d1
```

Compare it with the output of `apksigner verify --print-certs ONT-Plus-<version>-plus.apk`. Each release
also lists the SHA-256 checksums of its files.

</details>

## Feedback and support

- **Found a bug or have an idea?** [Open an issue](https://github.com/MCsumz/ONT-Plus/issues/new/choose),
  or use *Report a bug or idea* at the end of the You tab.
- **Want to help?** See [CONTRIBUTING.md](CONTRIBUTING.md). Translations live in [`lib/l10n`](lib/l10n).
- **Like it?** A star helps, and so does a [donation](https://www.paypal.me/MCsumzz), if you want to. ONT+
  stays free either way.

## Building

Flutter 3.44.6 via [FVM](https://fvm.app/), JDK 17, Android SDK 36:

```sh
cp .env.example .env              # placeholders are fine for a local build
fvm flutter pub get
fvm dart run build_runner build --delete-conflicting-outputs
fvm flutter build apk --flavor develop --debug
fvm flutter build ios --release --flavor develop --no-codesign
```

Releases use the `develop` flavor, signed with ONT+'s own key, which is not in the repository.

## Credits and license

ONT+ is made by **Marcell Marko** ([@MCsumz](https://github.com/MCsumz)). It grew out of
[OpenNutriTracker](https://github.com/simonoppowa/OpenNutriTracker) by
[@simonoppowa](https://github.com/simonoppowa) and its contributors, whose work it is built on. Their original
README is kept in [docs/upstream-README.md](docs/upstream-README.md). ONT+ is not affiliated with that
project, so please report problems here.

Licensed under the [GNU GPLv3](LICENSE), like the original. Nutrition information is for general guidance
only and is not medical advice.
