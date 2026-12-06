# DS SortMail

AI looks at every new Gmail message and tells you if it’s worth opening. Important mail on top, newsletters and junk cleared in one click. Coming soon for Mac.

[![Latest release](https://img.shields.io/github/v/release/dstudiolabs/ds-sortmail?label=download&color=C6F43F&labelColor=0E0F12)](https://github.com/dstudiolabs/ds-sortmail/releases)
[![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B-0E0F12)](https://dstudio.com.ua/soft/ds-sortmail/)
[![License: MIT](https://img.shields.io/badge/license-MIT-0E0F12)](LICENSE)

<p align="center">
  <img src="docs/en-03-mail-important.png" width="300" alt="DS SortMail — mail important">
  <img src="docs/en-11-settings-ai.png" width="300" alt="DS SortMail — settings ai">
  <img src="docs/en-09-settings-account.png" width="300" alt="DS SortMail — settings account">
</p>

The app shows every new Gmail message to AI, and it gives a short verdict: important, later or junk. You see what matters first and clear out newsletters in one click.

## Features

- **AI reads every email** — And sums it up in one line: what it is and whether to open it now.
- **Three buckets** — Important, later, junk. Important comes with a short reason why.
- **Bulk actions** — All newsletters marked as read, all junk to the Trash. In one click.
- **Your rules** — Describe in plain words what matters to you: “invoices, clients, tax office”.
- **Your AI key** — We’re not in the middle: your mail goes only to your own AI.
- **Quiet** — Notifications only for what matters. The rest waits until it suits you.

17 interface languages (follows the system, switchable in Settings), light and dark theme, built-in update check.
Everything runs on your Mac — no accounts, no servers of ours.

## Install

**Download:** [DS-SortMail.dmg](https://github.com/dstudiolabs/ds-sortmail/releases/latest/download/DS-SortMail.dmg) (or [DS-SortMail.zip](https://github.com/dstudiolabs/ds-sortmail/releases/latest/download/DS-SortMail.zip)) from the [latest release](https://github.com/dstudiolabs/ds-sortmail/releases) or from
[dstudio.com.ua/soft/ds-sortmail](https://dstudio.com.ua/soft/ds-sortmail/). Open the .dmg and drag **DS SortMail** to Applications.
The app is signed with a Developer ID and notarized by Apple.

**Homebrew:**

```sh
brew tap dstudiolabs/tap
brew trust dstudiolabs/tap   # Homebrew 5 asks to trust third-party taps once
brew install --cask ds-sortmail
```

Requires macOS 14.0 or later, Apple Silicon or Intel.

## Build from source

Needs Xcode Command Line Tools (`xcode-select --install`) and Python 3 — no Xcode project, no SwiftPM.

```sh
git clone https://github.com/dstudiolabs/ds-sortmail.git
cd ds-sortmail
bin/build.sh mail               # → build/mail/DS SortMail.app
bin/build.sh mail --universal   # arm64 + x86_64
```

Without a signing certificate the app is signed ad-hoc (`SIGN_ID=-`); set `SIGN_ID="Developer ID Application: …"` to use yours.

Layout: `mail/` — the app (`app.conf`, `Sources/`, `i18n/`), `DStudioKit/` — the shared base of DStudio apps
(theme, onboarding, settings, permissions, components, updates), `tools/strings.py` — builds the localizations and stops
the build if a string is missing in any language.

## License

[MIT](LICENSE) © 2026 DStudio. Made in [DStudio](https://dstudio.com.ua) — more free apps: <https://dstudio.com.ua/soft>.

## Українською

**DS SortMail** — ШІ дивиться кожен новий лист Gmail і каже, чи варто відкривати. Важливе — нагору, розсилки й сміття — одним натисканням. Скоро для Mac.

- Завантажити: [DS-SortMail.dmg](https://github.com/dstudiolabs/ds-sortmail/releases/latest/download/DS-SortMail.dmg) (або [.zip](https://github.com/dstudiolabs/ds-sortmail/releases/latest/download/DS-SortMail.zip)), macOS 14.0+, Apple Silicon і Intel.
- Через Homebrew: `brew tap dstudiolabs/tap && brew trust dstudiolabs/tap && brew install --cask ds-sortmail`
- Сторінка програми: <https://dstudio.com.ua/soft/ds-sortmail/>

Безкоштовно, відкритий код (MIT). Працює на вашому Mac, без наших серверів.
