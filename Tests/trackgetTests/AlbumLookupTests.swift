import Foundation
import Testing
@testable import trackget

struct AlbumChoicesTests {
	private func song(_ artist: String, _ track: String, album: String = "Rumours", by album_artist: String? = nil, discs: Int = 1) -> AppleSong {
		AppleSong(
			artistName: artist, trackName: track, primaryGenreName: "Rock", collectionName: album,
			collectionArtistName: album_artist, releaseDate: "1977-02-04T08:00:00Z", trackNumber: 2, trackCount: 11, discNumber: 1, discCount: discs,
			artworkUrl100: "https://a.example/cover.jpg/100x100bb.jpg", trackTimeMillis: 257_800
		)
	}

	@Test func readsAlbumDetails() {
		let albums = albumChoices(from: [song("Fleetwood Mac", "Dreams")], title: "Dreams", artist: "fleetwood mac")
		let cover_url = URL(string: "https://a.example/cover.jpg/1200x1200bb.jpg")
		#expect(albums == [
			AppleAlbum(name: "Rumours", artist: "Fleetwood Mac", release_date: "1977-02-04", track_number: "2/11", disc_count: 1, disc_number: "1/1", cover_url: cover_url, seconds: 257.8),
		])
		#expect(albums.first?.year == "1977")
	}

	@Test func keepsAlbumIDForItsTrackList() {
		var dreams = song("A", "Dreams")
		dreams.collectionId = 7
		#expect(albumChoices(from: [dreams], title: "Dreams", artist: "A").first?.collection_id == 7)
	}

	@Test func readsAlbumArtistAndDiscs() {
		let album = albumChoices(from: [song("A", "Dreams", by: "Various Artists", discs: 4)], title: "Dreams", artist: "A").first
		#expect(album?.artist == "Various Artists")
		#expect(album?.disc_count == 4)
		#expect(album?.disc_number == "1/4")
	}

	@Test(arguments: ["Dreams (Remix)", "Dreams of You"])
	func ignoresRemixesAndOtherSongs(track: String) {
		#expect(albumChoices(from: [song("Fleetwood Mac", track)], title: "Dreams", artist: "Fleetwood Mac").isEmpty)
		#expect(albumChoices(from: [song("Fleetwood Mac", "Dreams")], title: track, artist: "Fleetwood Mac").isEmpty)
	}

	@Test(arguments: [("Dreams", "Dreams (Live)"), ("Dreams", "Dreams (Take 2)"), ("Dreams (Live)", "Dreams"), ("Dreams (Live)", "Dreams (Live)")])
	func marksOtherRecordings(title: String, track: String) {
		let albums = albumChoices(from: [song("Fleetwood Mac", track)], title: title, artist: "Fleetwood Mac")
		#expect(albums.map(\.is_same_recording) == [false])
	}

	@Test(arguments: [
		("Dreams (Live)", "Dreams", "Rumours", ""),
		("Dreams (Live)", "Dreams (Live)", "Rumours", "2/11"),
		("Dreams (Live)", "Dreams", "Rumours (Live)", "2/11"),
		("Dreams", "Dreams (Live)", "Live", "2/11"),
	])
	func leavesOutNumbersOfAnotherRecording(title: String, track: String, album: String, expected: String) {
		let found = albumChoices(from: [song("A", track, album: album)], title: title, artist: "A")
		#expect(found.map(\.track_number) == [expected])
		#expect(found.map(\.disc_number) == [expected.isEmpty ? "" : "1/1"])
	}

	@Test func numbersPartsThatAreSeparateTracks() {
		func numbered(_ track: String, _ number: Int, album: String = "Rumours") -> AppleSong {
			var result = song("A", track, album: album)
			result.trackNumber = number
			return result
		}
		let title = "Rock You / Champions"
		let separate = [numbered("Rock You (Live)", 9), numbered("Rock You", 1), numbered("Champions", 2), numbered("Rock You", 4, album: "Hits")]
		let albums = albumChoices(from: separate, title: title, artist: "A")
		#expect(albums.map(\.name) == ["Rumours", "Hits"])
		#expect(albums.map(\.track_number) == ["", ""])
		#expect(albums.map(\.disc_number) == ["", ""])
		#expect(["Rock You", "Champions"].map(albums[0].track) == ["1/11", "2/11"])
		#expect(["Rock You", "Champions"].map(albums[1].track) == ["4/11", ""])

		let live = albumChoices(from: separate, title: "Rock You / Champions (Live)", artist: "A")
		#expect(["Rock You", "Champions"].map(live[0].track) == ["9/11", ""])
		let studio_only = albumChoices(from: [separate[1], separate[2]], title: "Rock You / Champions (Live)", artist: "A")
		#expect(studio_only[0].part_tracks.isEmpty)

		let one_track = albumChoices(from: [numbered(title, 3), numbered("Champions", 7, album: "Hits")], title: title, artist: "A")
		#expect(["Rock You", "Champions"].map(one_track[0].track) == ["3/11", "3/11"])
	}

	@Test func keepsNumberOfMedleyUnderItsFirstSong() {
		let albums = albumChoices(from: [song("A", "Take Me Home")], title: "Take Me Home / Be My Baby", artist: "A")
		#expect(albums.map(\.track_number) == ["2/11"])
	}

	@Test func prefersTheTrackOfTheSameRecording() {
		var live = song("A", "Dreams (Live)")
		live.trackNumber = 5
		#expect(albumChoices(from: [song("A", "Dreams"), live], title: "Dreams (Live)", artist: "A").map(\.track_number) == ["5/11"])
	}

	@Test func listsEachAlbumOnceWithTheSameRecordingFirst() {
		let songs = [song("A", "Dreams (Live)", album: "Live"), song("A", "Dreams (Live)"), song("A", "Dreams"), song("A", "Dreams")]
		let albums = albumChoices(from: songs, title: "Dreams", artist: "A")
		#expect(albums.map(\.name) == ["Rumours", "Live"])
		#expect(albums.map(\.is_same_recording) == [true, false])
	}

	@Test(arguments: [
		("Dreams (2004 Remaster)", "Dreams"),
		("Dreams", "Dreams - 2004 Remaster"),
		("Get Lucky (feat. Pharrell Williams)", "Get Lucky"),
		("Live and Let Die", "Live and Let Die"),
	])
	func acceptsSameRecording(title: String, track: String) {
		#expect(albumChoices(from: [song("A", track)], title: title, artist: "A").map(\.is_same_recording) == [true])
	}

	@Test func takesOnlySongsByTheMainArtist() {
		let songs = [song("Daft Punk & Pharrell Williams", "Get Lucky", album: "One"), song("Someone, Daft Punk", "Get Lucky", album: "Two")]
		let albums = albumChoices(from: songs, title: "Get Lucky", artist: "Daft Punk")
		#expect(albums.map(\.name) == ["One"])
		#expect(albums.map(\.artist) == ["Daft Punk"])
	}
}

@MainActor
struct ChooseAlbumTests {
	private func album(_ name: String, _ date: String, by artist: String = "A", discs: Int = 1) -> AppleAlbum {
		AppleAlbum(name: name, artist: artist, release_date: date, track_number: "1/9", disc_count: discs)
	}

	private func choose(_ albums: [AppleAlbum], model_choice: AppleAlbum?) async throws -> String? {
		try await chooseAlbum(from: albums, artist: "A") { model_choice }?.name
	}

	@Test func takesEarliestAlbumThatIsNoCollection() async throws {
		let original = album("Rumours", "1977-02-04")
		let others = [
			album("Greatest Hits", "1977-01-01"), album("Dreams - Single", "1976-01-01"), album("Dreams - EP", "1976-01-01"),
			album("Summer Songs", "1975-01-01", by: "Various Artists"), album("Box", "1970-01-01", discs: 4), album("Later", "1990-01-01"),
		]
		#expect(try await choose(others + [original], model_choice: original) == "Rumours")
	}

	@Test func staysEmptyWithoutAgreement() async throws {
		let albums = [album("8-Tracks", "1979-01-01"), album("The Wall", "1979-11-30")]
		#expect(try await choose(albums, model_choice: albums[1]) == nil)
		#expect(try await choose(albums, model_choice: nil) == nil)
		#expect(try await choose([album("Greatest Hits", "1977-01-01")], model_choice: nil) == nil)
	}

	@Test func ignoresAlbumsOfOtherRecordings() async throws {
		var other = album("Tusk", "1979-10-12")
		#expect(try await originalAlbum(from: [other], videoTitle: "Dreams", title: "Dreams", artist: "A") == other)
		other.is_same_recording = false
		#expect(try await originalAlbum(from: [other], videoTitle: "Dreams", title: "Dreams", artist: "A") == nil)
	}

	@Test func prefersPlainEditionWithoutAskingTheModel() async throws {
		let albums = [album("Rumours (Deluxe Edition)", "1977-02-04"), album("Rumours", "1977-02-04")]
		#expect(try await choose(albums, model_choice: nil) == "Rumours")
	}
}

@MainActor
struct AlbumCoverTests {
	private func album(_ name: String) -> AppleAlbum {
		AppleAlbum(
			name: name, artist: "A", release_date: "1977-02-04", track_number: "1/9", disc_count: 1, disc_number: "1/2",
			cover_url: URL(string: "https://a.example/\(name.count).jpg")
		)
	}

	@Test func findsTheAlbumOfTheSite() {
		let albums = [album("Rumours (Deluxe Edition)"), album("Rumours"), album("Greatest Hits")]
		#expect(matchingAlbum(named: "rumours (deluxe edition)", title: "Dreams", in: albums) == albums[0])
		#expect(matchingAlbum(named: "Rumours (2004 Remaster)", title: "Dreams", in: albums) == albums[1])
		#expect(matchingAlbum(named: "Tusk", title: "Dreams", in: albums) == nil)
	}

	@Test func keepsLiveAndStudioAlbumsApart() {
		let deluxe = album("Rumours (Deluxe Edition)")
		let live = album("Rumours (Live)")
		#expect(matchingAlbum(named: "Rumours", title: "Dreams", in: [live, deluxe]) == deluxe)
		#expect(matchingAlbum(named: "Rumours", title: "Dreams", in: [live]) == nil)
		#expect(matchingAlbum(named: "Rumours (Live in Boston)", title: "Dreams", in: [deluxe]) == nil)
		#expect(matchingAlbum(named: "Rumours (Live in Boston)", title: "Dreams", in: [deluxe, live]) == live)
	}

	@Test(arguments: [
		("Under A Blood Red Sky", "Sunday Bloody Sunday (Live)", "Under a Blood Red Sky (Live)"),
		("Unplugged", "Layla (Acoustic Live)", "Unplugged (Live)"),
		("One More Car, One More Rider", "Tears in Heaven (Live)", "One More Car, One More Rider (Live On Tour 2001)"),
		("MTV Unplugged In New York", "Come As You Are (Live)", "MTV Unplugged In New York (Live Acoustic)"),
	])
	func findsLiveAlbumFromTheSongTitle(name: String, title: String, expected: String) {
		#expect(matchingAlbum(named: name, title: title, in: [album(expected)]) == album(expected))
	}

	@Test(arguments: [
		("Rumours", "Dreams", "Rumours (Live Acoustic)"),
		("Rumours", "Dreams (Live)", "Rumours (Acoustic)"),
		("Rumours", "Dreams (Live)", "Rumours (Live Remix)"),
		("Rumours", "Dreams (Acoustic)", "Rumours (Live Acoustic)"),
		("Rumours", "Dreams (Acoustic)", "Rumours (Acoustic Session)"),
		("Rumours (Live)", "Dreams (Acoustic)", "Rumours (Acoustic)"),
	])
	func refusesAlbumOfAnotherRecording(name: String, title: String, other: String) {
		#expect(matchingAlbum(named: name, title: title, in: [album(other)]) == nil)
	}

	@Test func prefersAlbumWithTheSameWords() {
		let albums = [album("Rumours (Live)"), album("Rumours (Deluxe Edition)")]
		#expect(matchingAlbum(named: "Rumours", title: "Dreams (Live)", in: albums) == albums[1])
		#expect(matchingAlbum(named: "Rumours (Live)", title: "Dreams (Live)", in: [albums[1]]) == nil)
	}

	@Test func dropsCoverWhenTheAlbumChanges() {
		let model = Model(genres: GenreList(defaults: nil))
		model.track.useAlbum(album("Rumours"))
		#expect(model.track.cover_url == album("Rumours").cover_url)
		model.track.album = "Rumours (Live)"
		#expect(model.track.cover_url == nil)
	}

	@Test func keepsCoverForTheAlbumNameOfTheSite() {
		let model = Model(genres: GenreList(defaults: nil))
		model.track.useAlbum(album("Rumours"), named: "Rumours (2004 Remaster)")
		#expect(model.track.album == "Rumours (2004 Remaster)")
		#expect(model.track.cover_url == album("Rumours").cover_url)

		model.track.useAlbum(nil, named: "Tusk")
		#expect(model.track.album == "Tusk")
		#expect(model.track.cover_url == nil)
	}

	@Test func forgetsAlbumsForNewURL() {
		let model = Model(genres: GenreList(defaults: nil))
		model.track.album_choices = [album("Rumours")]
		model.track.useAlbum(album("Rumours"))
		model.saved_file = URL(fileURLWithPath: "/song.mp3")
		model.url = "https://a.example"
		#expect(model.track.album_choices.isEmpty)
		#expect(model.track.apple_album == nil)
		#expect([model.track.track_number, model.track.disc_number] == ["", ""])
	}

	@Test func fillsAndClearsAlbumDetails() {
		let model = Model(genres: GenreList(defaults: nil))
		model.track.year = "2016"
		model.track.useAlbum(album("Rumours"))
		#expect([model.track.album, model.track.album_artist, model.track.track_number, model.track.disc_number, model.track.year] == ["Rumours", "A", "1/9", "1/2", "1977"])
		model.track.useAlbum(nil)
		#expect([model.track.album, model.track.album_artist, model.track.track_number, model.track.disc_number, model.track.year] == ["", "", "", "", "1977"])
		#expect(model.track.apple_album == nil)
	}
}

struct OriginalVersionTests {
	@Test(arguments: [
		("Miles Davis - So What (Live Video)", "So What", false),
		("Layla unplugged", "Layla", false),
		("Hurt (Jane cover)", "Hurt", false),
		("Layla (Acoustic)", "Layla (Acoustic)", false),
		("Miles Davis - So What (Official Video)", "So What", true),
		("Live and Let Die", "Live and Let Die", true),
	])
	func findsOtherRecordings(video_title: String, title: String, expected: Bool) {
		#expect(isOriginalVersion(videoTitle: video_title, title: title, artist: "A") == expected)
	}
}
