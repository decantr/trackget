# TrackGet

A small GUI for yt-dlp that downloads audio, and lets you tag, split and trim it.

## Install

Needs macOS 26 or later on Apple silicon.

```sh
curl -LO https://github.com/decantr/trackget/releases/latest/download/TrackGet.zip
ditto -x -k TrackGet.zip /Applications && rm TrackGet.zip
```

The app is not notarized. If you download it with a browser instead, allow it to
open:

```sh
xattr -dr com.apple.quarantine /Applications/TrackGet.app
```

## Good to know

- The first launch downloads yt-dlp, ffmpeg and Deno to
  `~/Library/Application Support/trackget/bin`. Delete that folder to reinstall
  them.
- Searches for song details send the title and artist to Apple.
- The Library tab changes your music files themselves, so keep a backup.
