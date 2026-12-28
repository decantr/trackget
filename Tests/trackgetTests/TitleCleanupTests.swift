import Testing
@testable import trackget

@MainActor
struct ResolveTrackTests {
	private let guess = TrackGuess(artist: "Some Channel", title: "Hurt Lyrics by Johnny Cash")
	private let named = TrackGuess(artist: "johnny cash", title: "Hurt")

	@Test func keepsRulesResultThatAppleKnows() async throws {
		var asked = false
		let track = try await resolveTrack(guess, find_match: { _, _ in AppleMatch(artist: "Boston", genre: "Rock") }) {
			asked = true
			return named
		}
		#expect(track == ResolvedTrack(guess: TrackGuess(artist: "Boston", title: guess.title), genre: "Rock"))
		#expect(!asked)
	}

	@Test func usesModelResultThatAppleKnows() async throws {
		let album = AppleAlbum(name: "American IV", artist: "Johnny Cash", release_date: "2002-11-05", track_number: "2/15", disc_count: 1)
		let track = try await resolveTrack(guess, find_match: { title, artist in
			title == "Hurt" && artist == "johnny cash" ? AppleMatch(artist: "Johnny Cash", genre: "Country", albums: [album]) : nil
		}) { named }
		#expect(track == ResolvedTrack(guess: TrackGuess(artist: "Johnny Cash", title: "Hurt"), genre: "Country", albums: [album]))
	}

	@Test func keepsRulesResultWhenNothingMatches() async throws {
		#expect(try await resolveTrack(guess, find_match: { _, _ in nil }) { named } == ResolvedTrack(guess: guess))
		#expect(try await resolveTrack(guess, find_match: { _, _ in nil }) { nil } == ResolvedTrack(guess: guess))
	}
}

struct TrackFromModelTests {
	@Test(arguments: [
		("Creep", "Radiohead Perform \"Creep\" Live on September 14, 1993", "Creep (Live)"),
		("Live and Let Die", "Wings Live and Let Die live 1976", "Live and Let Die"),
		("Hello", "Oliver Hello official", "Hello"),
	])
	func addsLiveNote(title: String, video_title: String, expected: String) {
		#expect(trackFromModel(title: title, artist: "A", videoTitle: video_title)?.title == expected)
	}

	@Test func ignoresLiveInTheArtistName() {
		let track = trackFromModel(title: "Lightning Crashes", artist: "Live", videoTitle: "Lightning Crashes by Live lyrics")
		#expect(track?.title == "Lightning Crashes")
	}

	@Test(arguments: ["Daft Punk Get Lucky (ft. Pharrell Williams & Nile Rodgers)", "Daft Punk | Get Lucky (ft. Pharrell Williams & Nile Rodgers) [Official Audio]"])
	func keepsGuestsInBrackets(video_title: String) {
		let track = trackFromModel(title: "Get Lucky", artist: "Daft Punk", videoTitle: video_title)
		#expect(track?.title == "Get Lucky (feat. Pharrell Williams & Nile Rodgers)")
		#expect(track?.featured == ["Pharrell Williams", "Nile Rodgers"])
	}

	@Test func ignoresGuestsWithoutBrackets() {
		let unclear = trackFromModel(title: "Get Lucky", artist: "Daft Punk", videoTitle: "Daft Punk ft. Pharrell Williams Get Lucky lyrics")
		#expect(unclear == TrackGuess(artist: "Daft Punk", title: "Get Lucky"))
	}

	@Test(arguments: ["Hurt Johnny Cash cover", "Hurt covered by Jane", "Hurt (Jane Remix)", "Hurt KARAOKE", "Hurt instrumental"])
	func refusesToDropVersionWords(video_title: String) {
		#expect(trackFromModel(title: "Hurt", artist: "Johnny Cash", videoTitle: video_title) == nil)
	}

	@Test func keepsVersionWordsInTheTitle() {
		#expect(trackFromModel(title: "Cover Me", artist: "Bruce Springsteen", videoTitle: "Bruce Springsteen Cover Me")?.title == "Cover Me")
	}
}
