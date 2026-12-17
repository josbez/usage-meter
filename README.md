# Usage Meter

macOS menu bar app: how much of your AI plan is left: Claude, Claude Code, ChatGPT and Cursor.

- Nothing to set up: it reads the AI apps you're already signed in to; no account, key or cookie to paste
- Made for the Claude and ChatGPT apps, not just developer tools; no Terminal needed
- macOS 11 and later, Apple Silicon or Intel
- Signed and notarized by Apple; talks only to the services listed under [Privacy](#privacy)

## What it shows

- 5-hour and weekly limit, per source, with reset times (Cursor: its monthly plan usage)
- Menu bar shows the source with the busiest session (a week or month only takes over from 90%)
- Click a card for your usage over time (week by week or day by day), its connection status, or to hide it
- Tap the week bar to see what the week consists of: per model where the plan has model limits, and per Claude product
- Extra usage (Claude) and paid credits (ChatGPT), and when they kick in because a plan limit is full
- Widget for the desktop and Notification Center (small, medium, large; macOS 12+, buttons and source choice on 14+)
- Notifications at 80% / 95% session and 90% weekly
- Signed self-updates; English and Dutch

## Requirements

- macOS 11+, Apple Silicon or Intel
- At least one of these, signed in — nothing to log in to in Usage Meter:
  - [Claude desktop app](https://claude.ai/download)
  - Claude Code (own card when signed in with another account than the Claude app; on an API key: a card without limits)
  - ChatGPT app (with Codex) or Codex
  - Cursor (uses an unofficial endpoint, the one Cursor's own usage view uses; it may stop working without notice)

## Install

- [Download UsageMeter.dmg](https://github.com/josbez/usage-meter/releases/latest/download/UsageMeter.dmg), open it
- Drag **Usage Meter** to **Applications** and open it (signed and notarized by Apple; it starts at login by itself)
- Keychain asks for *Claude Safe Storage* (and *Claude Code-credentials* with Claude Code): choose **Always Allow**

## Update

- Orange dot on the gear → settings → **Update**
- Unsigned updates are refused
- Installed with `install.sh` before 3.5? Nothing to do: it keeps starting at login

## Privacy

- Talks only to claude.ai, api.anthropic.com, status.claude.com, api2.cursor.sh (with Cursor) and GitHub
- Claude Code: its sign-in token is read from the Keychain, kept in memory only, never stored or refreshed
- ChatGPT limits come from the Codex program on your Mac; its sign-in is never read
- Cursor: its sign-in token is read from Cursor's own settings file, kept in memory only, never stored or refreshed
- A hidden source isn't checked at all
- Usage history stays on your Mac
- The widget never goes online: it only reads the numbers the app hands it, without any account details

## Uninstall

- Settings → **Uninstall…**

## More

- Feedback or an idea: Settings → **Feedback** opens a short form (sends app version, macOS, Mac type and language; nothing else)
- [Development](docs/DEVELOPMENT.md) · [MIT license](LICENSE)
- Not affiliated with Anthropic or OpenAI
