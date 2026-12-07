# Changelog

## master
### ✨ Features and improvements
- _...Add new stuff here..._

### 🐞 Bug fixes
- _...Add new stuff here..._

## 1.1.0
The first tagged release, installable through HACS.

### ✨ Features and improvements
- **What's playing:** the optional HA Now Playing remote (`remote/`, installed on the PC with
  `Install-HANowPlaying.ps1`) reads Windows' media sessions, so the media player reports playing or paused, the
  title, artist, app and position for browsers (Netflix, Crunchyroll, YouTube and other web players), Spotify and
  most media apps, and Play and Pause do exactly that instead of toggling.
- **Install through HACS** as an integration. The Lovelace card comes with it and registers itself, so the old
  `/local/unified-remote/unified-remote-card.js` dashboard resource should be removed.

### 🐞 Bug fixes
- **Commands that can't reach the server fail with an error** instead of claiming success, so a voice assistant
  says it didn't work. A command reconnects first if the connection has dropped, a server that closes or vanishes
  is noticed straight away (or within about 35 s for a sleeping PC), and the entity shows `off` while it's
  unreachable.
