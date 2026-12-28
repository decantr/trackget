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
		let track = try await resolveTrack(guess, find_match: { title, _ in title == "Hurt" ? AppleMatch(artist: "Johnny Cash", genre: "Country") : nil }) { named }
		#expect(track == ResolvedTrack(guess: TrackGuess(artist: "Johnny Cash", title: "Hurt"), genre: "Country"))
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
		("Alive", "Pearl Jam Alive official", "Alive"),
	])
	func addsLiveNote(title: String, video_title: String, expected: String) {
		#expect(trackFromModel(title: title, artist: "A", videoTitle: video_title, featured: []).title == expected)
	}

	@Test func keepsFeaturedArtists() {
		let track = trackFromModel(title: "Get Lucky", artist: "Daft Punk", videoTitle: "", featured: ["Pharrell Williams"])
		#expect(track == TrackGuess(artist: "Daft Punk", title: "Get Lucky (feat. Pharrell Williams)", featured: ["Pharrell Williams"]))
	}
}
