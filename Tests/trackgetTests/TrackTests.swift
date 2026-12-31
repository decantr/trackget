import Foundation
import Testing
@testable import trackget

struct TrackTests {
	private func song() -> Track {
		var track = Track()
		track.title = "One / Two"
		track.artist = "A"
		return track
	}

	@Test func needsTitleAndArtist() {
		#expect(song().is_complete)
		var track = song()
		track.title = " "
		#expect(!track.is_complete)
		track = song()
		track.artist = ""
		#expect(!track.is_complete)
	}

	@Test func needsCompletePartsInOrder() {
		var track = song()
		track.setSplit(true)
		#expect(!track.is_complete)
		track.parts[1].start_text = "1:00"
		#expect(track.is_complete)
		track.parts[1].start_text = "0:00"
		#expect(!track.is_complete)
		track.parts[1].start_text = "1:00"
		track.parts[1].title = ""
		#expect(!track.is_complete)
		track.parts[1].include = false
		#expect(track.is_complete)
		track.parts[0].artist = ""
		#expect(!track.is_complete)
		track.parts[0].include = false
		#expect(!track.is_complete)
	}

	@Test func writesEveryTag() {
		var track = song()
		track.artists = "A; B"
		track.album = "Album"
		track.album_artist = "C"
		track.year = "1977"
		track.genre = "Rock"
		track.track_number = "2/9"
		track.disc_number = "1/2"
		let tags = Dictionary(uniqueKeysWithValues: track.tags(ext: "mp3"))
		#expect(tags == ["title": "One / Two", "artist": "A", "ARTISTS": "A; B", "album": "Album", "album_artist": "C", "date": "1977", "genre": "Rock", "track": "2/9", "disc": "1/2"])
		#expect(track.tags(ext: "m4a").first { $0.0 == "ARTISTS" }?.1 == "")
	}

	@Test func partsNameTheirAlbum() {
		var track = song()
		#expect([track.parts_album, track.parts_album_artist] == ["One / Two", "A"])
		track.album = "Album"
		track.album_artist = "C"
		#expect([track.parts_album, track.parts_album_artist] == ["Album", "C"])
	}

	@MainActor
	@Test func downloadNeedsURLAndCompleteTrack() {
		let model = Model(genres: GenreList(defaults: nil))
		model.track = song()
		#expect(!model.can_download)
		model.url = "https://a.example"
		#expect(model.can_download)
		model.busy = true
		#expect(!model.can_download)
		model.busy = false
		model.track.title = ""
		#expect(!model.can_download)
	}
}

struct TrackEditTests {
	private let debut = AppleAlbum(name: "Debut", artist: "A", release_date: "2007", track_number: "1", disc_count: 1, cover_url: URL(string: "https://a.example/a.jpg"))
	private let live = AppleAlbum(name: "Live", artist: "B", release_date: "2011", track_number: "4", disc_count: 1, disc_number: "1/2", cover_url: URL(string: "https://a.example/b.jpg"))

	@Test func keepsTheChosenAlbum() {
		var found = Track()
		found.useAlbum(debut)
		var old = found
		old.useAlbum(live)
		var track = found
		track.keepEdits(of: old, since: found)
		#expect([track.album, track.album_artist, track.year, track.track_number, track.disc_number] == ["Live", "B", "2011", "4", "1/2"])
		#expect(track.apple_album == live)
		#expect(track.cover_url == live.cover_url)
	}

	@Test func keepsTheChoiceOfNoAlbum() {
		var found = Track()
		found.useAlbum(debut)
		var old = found
		old.useAlbum(nil, named: "Debut")
		var track = found
		track.keepEdits(of: old, since: found)
		#expect(track.apple_album == nil)
		#expect(track.album == "Debut")
	}

	@Test func replacesUnchangedAndEmptyFields() {
		var found = Track()
		found.useAlbum(nil, named: "List")
		found.genre = "Rock"
		var old = found
		old.genre = " "
		old.album = " "
		var track = Track()
		track.useAlbum(debut)
		track.genre = "Pop"
		track.keepEdits(of: old, since: found)
		#expect([track.album, track.album_artist, track.genre] == ["Debut", "A", "Pop"])
		#expect(track.apple_album == debut)

		old = found
		track.keepEdits(of: old, since: found)
		#expect(track.apple_album == debut)
	}
}
