import Testing
@testable import trackget

struct AlbumChoicesTests {
	private func song(_ artist: String, _ track: String, album: String = "Rumours", by album_artist: String? = nil) -> AppleSong {
		AppleSong(
			artistName: artist, trackName: track, primaryGenreName: "Rock", collectionName: album,
			collectionArtistName: album_artist, releaseDate: "1977-02-04T08:00:00Z", trackNumber: 2, trackCount: 11, discCount: 1
		)
	}

	@Test func readsAlbumDetails() {
		let albums = albumChoices(from: [song("Fleetwood Mac", "Dreams")], title: "Dreams", artist: "fleetwood mac")
		#expect(albums == [AppleAlbum(name: "Rumours", artist: "Fleetwood Mac", release_date: "1977-02-04", track_number: "2/11", disc_count: 1)])
		#expect(albums.first?.year == "1977")
	}

	@Test(arguments: ["Dreams (Live)", "Dreams (Remix)", "Dreams (Take 2)", "Dreams of You"])
	func ignoresOtherRecordings(track: String) {
		#expect(albumChoices(from: [song("Fleetwood Mac", track)], title: "Dreams", artist: "Fleetwood Mac").isEmpty)
		#expect(albumChoices(from: [song("Fleetwood Mac", "Dreams")], title: track, artist: "Fleetwood Mac").isEmpty)
	}

	@Test func ignoresLiveRecordingWithTheSameTitle() {
		#expect(albumChoices(from: [song("Fleetwood Mac", "Dreams (Live)")], title: "Dreams (Live)", artist: "Fleetwood Mac").isEmpty)
	}

	@Test(arguments: [
		("Dreams (2004 Remaster)", "Dreams"),
		("Dreams", "Dreams - 2004 Remaster"),
		("Get Lucky (feat. Pharrell Williams)", "Get Lucky"),
		("Live and Let Die", "Live and Let Die"),
	])
	func acceptsSameRecording(title: String, track: String) {
		#expect(albumChoices(from: [song("A", track)], title: title, artist: "A").count == 1)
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

	@Test func prefersPlainEditionWithoutAskingTheModel() async throws {
		let albums = [album("Rumours (Deluxe Edition)", "1977-02-04"), album("Rumours", "1977-02-04")]
		#expect(try await choose(albums, model_choice: nil) == "Rumours")
	}
}

struct OriginalVersionTests {
	@Test(arguments: [
		("Miles Davis - So What (Live Video)", "So What", false),
		("Layla unplugged", "Layla", false),
		("Layla (Acoustic)", "Layla (Acoustic)", false),
		("Miles Davis - So What (Official Video)", "So What", true),
		("Live and Let Die", "Live and Let Die", true),
	])
	func findsOtherRecordings(video_title: String, title: String, expected: Bool) {
		#expect(isOriginalVersion(videoTitle: video_title, title: title, artist: "A") == expected)
	}
}
