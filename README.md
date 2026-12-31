# Immerse

A personal iPhone and iPad YouTube player for Japanese immersion. Built on
[Tuba](https://github.com/pdmIV/Tuba), with Japanese subtitles generated on the
device, Hoshi Reader's dictionary popup and AnkiMobile mining.

**Status: not yet tested on a device.**

## Build

Every push to `main` builds an unsigned IPA on GitHub Actions (`Build IPA`).
Download the artifact from the run page, or with:

```powershell
gh run download --dir dist
```

Run the workflow by hand to also run the unit tests.

## Install from Windows

1. Install [Sideloadly](https://sideloadly.io) and connect the device by cable.
2. Drag the IPA in, enter your Apple ID and start.
3. On the device, trust the developer profile in Settings, and enable Developer Mode.

With a free Apple ID the app expires after 7 days; sideload again to renew.
Keep the same Apple ID so dictionaries, models and settings are kept.

## First-time setup

1. **Speech model:** Library > Immersion > Download model (about 1.5 GB).
2. **Dictionaries:** Library > Immersion > Dictionaries, then import Yomitan ZIP files.
3. **AnkiMobile:** Library > Immersion > AnkiMobile, then fetch decks and map fields.
4. **YouTube account and recommendations:** you need your own Google Cloud iOS
   OAuth client. The client's bundle ID must match the installed app, which
   Sideloadly may change; check it in the app's account settings. Then connect
   Home recommendations from the same screen.

## Known limits

- Shorts have no subtitle overlay.
- Subtitle generation pauses while the app is in the background (iOS forbids
  GPU work there).
- Audio is downloaded in full before transcription starts, so very long videos
  take longer to show first subtitles.

## Licences

GPL-3.0. See [LICENSE](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md).
The whisper-ja-anime model has no stated licence; use it personally and do not
redistribute it.
