# TrackGet

A small GUI for yt-dlp specifically for handling audio allowing tagging,
 splitting, & trimming.

macOS 26 or later on Apple silicon.

## Install

You will need to disable quarantine on the app be fore you can open it as
 it's not notarized.

Download & install
```sh
curl -LO https://github.com/decantr/trackget/releases/latest/download/TrackGet.zip
ditto -x -k TrackGet.zip /Applications && rm TrackGet.zip
```

Allow a browser downloaded install to open.
```sh
xattr -dr com.apple.quarantine /Applications/TrackGet.app
```

On first launch it downloads the depenecies (yt-dlp, ffmpeg, & deno) to
`~/Library/Application Support/trackget/bin`. It never uses brew. Delete that
folder to reinstall them.

## Genres

When a video has no music details, Look Up reads the artist and title from the
video title. If Apple's catalogue does not know the result, it asks the Apple
Intelligence model on the Mac.

Set a genre so players such as hi-pi can group the songs. Look Up searches
Apple's music catalogue for it, and uses the genre from the site if there is no
match. The searches send the title and artist to Apple.

When the site gives no album, Look Up also fills in the album, year, track and
disc number from Apple. It leaves them alone for live versions, covers and
remixes, and when it is not sure which album is the original. With an Apple
album, the file gets the square album cover instead of the video thumbnail.
Click the album under Genre to choose another one.

## Library

The Library tab finds songs that miss a genre, album, album artist, year, track
number or cover, and searches Apple's catalogue for the selected songs, or for
all of them. It also replaces wide video thumbnails with the square album cover,
unless you turn that off. It shows what it found and writes it only when you
apply it. Click the album details to choose another album.

It never replaces a tag that a song already has, with one exception: a split
song whose album is only the name of the whole song gets all details of the real
album. Its genre stays. Apple allows about 20 searches a minute, so a large
folder takes a while.

## Development

Needs Xcode (for Swift Testing) and [mise](https://mise.jdx.dev).

```sh
make bootstrap         # install mise tools and resolve packages
make run               # build and open
make test-tools        # install ffmpeg for the tests, if the app has not
make test
make lint              # check the GitHub workflows
make deploy HOST=mini  # build and install on another Mac over ssh
make icon              # rebuild the icon after editing Resources/AppIcon.svg
```

## License

Copyright (C) 2026 Shaw. GPL-3.0-or-later, see [LICENSE](LICENSE).
