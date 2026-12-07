# DS SortMail

A free, open-source Mac menu bar app that sorts new mail into important, maybe and junk. Gmail, iCloud, Outlook or any IMAP mailbox.

[![Latest release](https://img.shields.io/github/v/release/dstudiolabs/ds-sortmail?label=download&color=C6F43F&labelColor=0E0F12)](https://github.com/dstudiolabs/ds-sortmail/releases)
[![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B-0E0F12)](#macos)
[![License: MIT](https://img.shields.io/badge/license-MIT-0E0F12)](LICENSE)

**Download for macOS:** [DS-SortMail.dmg](https://github.com/dstudiolabs/ds-sortmail/releases/latest/download/DS-SortMail.dmg) · [all files](https://github.com/dstudiolabs/ds-sortmail/releases)

<p align="center">
  <img src="docs/en-03-mail-important.png" width="57.3%" alt="DS SortMail — mailbox: important" title="DS SortMail — mailbox: important">
  <img src="docs/en-14-panel.png" width="38.7%" alt="DS SortMail — menu bar panel" title="DS SortMail — menu bar panel">
</p>
<p align="center">
  <img src="docs/en-11-settings-ai.png" width="32.0%" alt="DS SortMail — settings: AI" title="DS SortMail — settings: AI">
  <img src="docs/en-13-settings-rules.png" width="32.0%" alt="DS SortMail — settings: rules" title="DS SortMail — settings: rules">
  <img src="docs/en-09-settings-account.png" width="32.0%" alt="DS SortMail — settings: account" title="DS SortMail — settings: account">
</p>

The app looks at every new unread email and sorts it: important, maybe later or junk. Important mail comes with a one-line reason, the rest is cleared in a click.

## Features

- **AI reads every email** — Optional: with your Claude or OpenAI key, each important email gets a one-line summary.
- **Three tabs** — Important, maybe and junk. Landed in the wrong place? Move it to another tab.
- **Actions on the server** — Mark as read, move to Trash — and undo or restore from Trash if you change your mind.
- **Your rules** — Always-important and never-important lists by address or word. Mark a sender important once — it sticks.
- **Any mailbox** — Gmail, iCloud, Outlook, Yahoo, ukr.net or any IMAP server, with an app password.
- **In the menu bar** — One click to open, no separate mail client. 17 languages, light and dark theme.

17 interface languages (follows the system, switchable in Settings), light and dark theme, built-in update check.
Everything runs on your computer — no accounts, no servers of ours.

## Install

### macOS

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

This repository holds the macOS app. Needs Xcode Command Line Tools (`xcode-select --install`) and Python 3 —
no Xcode project, no SwiftPM.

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

**DS SortMail** — Безкоштовна програма для Mac у рядку меню з відкритим кодом: розкладає нові листи на важливе, можна потім і сміття. Gmail, iCloud, Outlook чи будь-яка скринька IMAP.

- macOS 14.0+ (Apple Silicon і Intel): [DS-SortMail.dmg](https://github.com/dstudiolabs/ds-sortmail/releases/latest/download/DS-SortMail.dmg) (або [.zip](https://github.com/dstudiolabs/ds-sortmail/releases/latest/download/DS-SortMail.zip)).
- Через Homebrew: `brew tap dstudiolabs/tap && brew trust dstudiolabs/tap && brew install --cask ds-sortmail`
- Сторінка програми: <https://dstudio.com.ua/soft/ds-sortmail/>

Безкоштовно, відкритий код (MIT). Працює на вашому комп’ютері, без наших серверів.
