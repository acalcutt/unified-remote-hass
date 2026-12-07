# Unified Remote for Home Assistant

Control your computer (Windows, macOS, or Linux) from Home Assistant with a touchpad, media controls, keyboard, and volume — powered by your existing **Unified Remote** server.

## Overview

This project has two parts:

| Part | What it does |
|------|-------------|
| **HA Integration** (`custom_components/unified_remote/`) | Custom HA integration — connects directly to Unified Remote Server over TCP from HA. Also exposes your computer as a `media_player` entity! |
| **Lovelace Card** (`dist/unified-remote-card.js`) | Custom HA dashboard card — touchpad, media bar, keyboard panel, volume buttons |

```
HA Dashboard Card ──(HA native WebSocket)──► HA Integration (on HA host)
                                                      │
                                    ┌─────────────────┴──────────────────┐
                                    ▼                                      ▼
                           Unified Remote TCP :9512              Unified Remote TCP :9512
                           Relmtech.Basic Input                  Unified.Media
                           (mouse/keyboard)                      (media/volume)
```

The card communicates via HA's **built-in** WebSocket connection — no separate Python bridge or extra ports needed.  
The integration runs on your HA host and forwards commands to the Unified Remote Server on your computer.

### Attribution

Touchpad gesture handling and UI structure adapted from  
[lovelace-touchpad-card](https://github.com/michalowskil/lovelace-touchpad-card) by michalowskil (CC BY-NC-ND 4.0).  
Modifications: replaced WebSocket backend routing for Unified Remote, added media control bar, updated config schema.

---

## Features

- **One-finger swipe** → mouse move  
- **Tap** → left click &nbsp;|&nbsp; **Double-tap** → double click  
- **Two-finger tap** → right click  
- **Press-and-hold then drag** → click-drag / select  
- **Two-finger swipe** → scroll (vertical or horizontal)  
- **Media bar** — ⏮ Previous / ⏯ Play-Pause / ⏹ Stop / ⏭ Next (via Unified Remote)  
- **Volume** — Up / Down / Mute (via Unified Remote)  
- **Home Assistant Media Player** — In addition to the card, the integration automatically creates a native `media_player` entity (e.g. `media_player.living_room_pc`) that you can control via standard HA automations, node-RED, or voice assistants like Alexa, Google Home and HA's own Assist (exposes Play, Pause, Stop, Next, Previous, Volume Up, Volume Down, Mute). A command reconnects first if the connection has dropped, and fails with an error if the server still can't be reached, so a voice assistant says it didn't work instead of claiming it did. The entity is `off` while the server is unreachable.
- **Keyboard panel** — text input, arrow keys, Tab/Esc/Del/Home/End/PgUp/PgDn, Ctrl+Alt+Del  
- **Speed multipliers** × 2 / × 3 / × 4  
- **Lock mode** — disables touch so you can scroll the HA page normally  
- Remembers lock, speed, and keyboard state per view  

---

## Requirements

- **Computer (Windows, macOS, or Linux)** with [Unified Remote Server](https://www.unifiedremote.com/) installed and running  
- **Home Assistant** with a Lovelace dashboard  
- HA host must be able to reach the computer on port **9512** (TCP)  

---

## Installation

### 1 — Install the HA integration

**With HACS (recommended):**
1. In HACS, open **⋮ → Custom repositories**, add `https://github.com/acalcutt/unified-remote-hass` with type **Integration**.
2. Search for **Unified Remote**, download it, and restart Home Assistant.

**By hand:** copy the `custom_components/unified_remote/` folder into `<HA config dir>/custom_components/`, then restart
Home Assistant.

The Lovelace card comes with the integration: it registers itself, so there's no dashboard resource to add.

### 2 — Configure the integration

Go to **Settings → Devices & Services → Add Integration** and search for **Unified Remote**.

| Field | Description |
|-------|-------------|
| Integration Name | Friendly name for the entity (default `Unified Remote`) |
| Host | IP address of your computer |
| Port | `9512` (default) |
| Password | Unified Remote server password (leave blank if none) |
| Scroll sensitivity | Scales scroll wheel deltas (default `4.0`) |

The integration will test the connection before saving.

### 2b — What's playing (optional, Windows)

The standard Unified Remote media remote presses the media keys, so Home Assistant can't tell what's playing and
Play and Pause are the same toggle. The **HA Now Playing** remote in [`remote/`](remote/) fixes that: on the PC it
reads Windows' media sessions (what the volume flyout shows), so the entity reports playing or paused, the title,
artist, app and position, and Play and Pause do exactly that. It covers anything that reports to Windows: Chrome,
Edge and Firefox (Netflix, Crunchyroll, YouTube and other web players), Spotify, and most media apps. VLC 3 doesn't
report to Windows, so for VLC it shows the file name from the window title and uses the media keys.

On the PC with Unified Remote Server, from a copy of this repo:

```powershell
powershell -ExecutionPolicy Bypass -File .\remote\Install-HANowPlaying.ps1
```

That copies `remote\HA Now Playing` to `C:\ProgramData\Unified Remote\Remotes\Custom\` and reloads the server's
remotes. Then reload the integration (**Settings → Devices & services → Unified Remote → ⋮ → Reload**); it looks for
the remote each time it connects and uses the standard media remote when it isn't there.

A small PowerShell helper runs in the background while the remote is loaded (about 100 MB, around 1% of a core) and
stops 30 seconds after the remote goes away. It's started through Windows Script Host so no window appears; with
Script Host turned off it starts with a brief console window instead.

### 3 — The Lovelace card

Nothing to install: the integration serves the card and loads it on every dashboard. If you added
`/local/unified-remote/unified-remote-card.js` as a resource before, remove it (**Settings → Dashboards → ⋮ →
Resources**) and hard-refresh the browser.

**Build from source** (writes `dist/unified-remote-card.js` and the integration's copy in
`custom_components/unified_remote/www/`):
```powershell
cd path\to\unified-remote-hass
npm install
npm run build
```

### 4 — Add the card to your dashboard

Edit your dashboard and add a **Manual card**:

```yaml
type: custom:unified-remote-card
show_media_controls: true
show_volume_controls: true
show_keyboard_button: true
```

Or use the **visual editor** — all options are available there.

---

## Card configuration

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `show_lock` | bool | `true` | Show LOCK button |
| `show_speed_buttons` | bool | `true` | Show ×2 / ×3 / ×4 speed toggles |
| `show_status_text` | bool | `true` | Show connection status |
| `show_volume_controls` | bool | `true` | Show volume up / down / mute buttons |
| `show_media_controls` | bool | `true` | Show media controls bar |
| `show_keyboard_button` | bool | `true` | Show keyboard toggle |
| `sensitivity` | float | `1` | Touch-to-move scale factor |
| `scroll_multiplier` | float | `1` | Two-finger scroll scale (card-side) |
| `invert_scroll` | bool | `false` | Reverse scroll direction |
| `double_tap_ms` | int | `250` | Double-tap window in ms |
| `tap_suppression_px` | int | `6` | Max movement (px) still counted as a tap |

> **Scroll tuning:** there are two independent scales.  
> `scroll_multiplier` in the card config scales the raw touchpad delta before sending.  
> `scroll_scale` in the integration config (default `4.0`) scales again before dividing by `WHEEL_DELTA` (120) to produce integer notch counts. Tune the integration's `scroll_scale` first; adjust `scroll_multiplier` for fine-grained feel.

---

## Protocol notes

The integration communicates with Unified Remote over a persistent TCP connection on port **9512** using a proprietary binary TLV format, reverse-engineered from a live PCAP capture (April 2026). See [`debug/unified_remote_protocol.md`](debug/unified_remote_protocol.md) for details.

Mouse, keyboard, media, and volume all use the **TCP** connection on port 9512 (routing to the `Relmtech.Basic Input` and `Unified.Media` remotes respectively).

| Card action | Unified Remote button |
|------------|----------------------|
| Play/Pause | `play_pause` |
| Stop | `stop` |
| Previous | `previous` |
| Next | `next` |
| Volume Up | `volume_up` |
| Volume Down | `volume_down` |
| Mute | `volume_mute` |

---

## Releasing

HACS offers this repository's GitHub releases as the versions to install, so every version needs one.

1. Add each change under `## master` in [CHANGELOG.md](CHANGELOG.md) as it's made.
2. **Actions → Create bump version PR → Run workflow**, picking patch, minor or major. It raises `version` in
   `manifest.json`, turns `## master` into `## <version> - <date>` and opens a pull request.
3. Merge it. **Release** tags `v<version>` and publishes the release, with that changelog section as the notes and
   a zip of the integration attached.

Nobody pushes tags by hand: the release workflow makes them. The bump workflow needs **Settings → Actions → General →
Allow GitHub Actions to create and approve pull requests**.
