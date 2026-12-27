import Foundation
import Testing
@testable import trackget

struct PickGenreTests {
	private func song(_ artist: String, _ track: String, _ genre: String) -> AppleSong {
		AppleSong(artistName: artist, trackName: track, primaryGenreName: genre)
	}

	@Test func ignoresOtherArtistsAndTitles() {
		let songs = [
			song("Twinkle Twinkle Little Rock Star", "Foreplay / Long Time", "Children's Music"),
			song("Boston", "Peace of Mind", "Pop"),
			song("Boston", "Foreplay / Long Time", "Rock"),
		]
		#expect(pickGenre(from: songs, title: "Foreplay / Long Time", artist: "Boston") == "Rock")
		#expect(pickGenre(from: songs, title: "Foreplay / Long Time", artist: "Kansas") == nil)
	}

	@Test func ignoresRemixes() {
		let songs = [
			song("M83", "Midnight City (Eric Prydz Private Remix)", "Dance"),
			song("M83", "Midnight City (Remix)", "Dance"),
			song("M83", "Midnight City", "Rock"),
		]
		#expect(pickGenre(from: songs, title: "Midnight City", artist: "M83") == "Rock")
	}

	@Test func mostCommonGenreWins() {
		let songs = [song("Forss", "Flickermood", "Soundtrack"), song("Forss", "Flickermood", "Electronic"), song("Forss", "Flickermood", "Electronic")]
		#expect(pickGenre(from: songs, title: "Flickermood", artist: "Forss") == "Electronic")
	}

	@Test(arguments: [
		("Get Lucky (feat. Pharrell Williams & Nile Rodgers)", "Daft Punk", "Daft Punk, Pharrell Williams & Nile Rodgers", "Get Lucky"),
		("Whole Lotta Love (Live at The Royal Albert Hall 1970)", "Led Zeppelin", "Led Zeppelin", "Whole Lotta Love - Remastered"),
		("Let It Be", "Beatles", "The Beatles", "Let It Be (Remastered 2009)"),
		("Halo", "Beyonce", "Beyoncé", "Halo"),
		("Foreplay", "Boston", "Boston", "Foreplay / Long Time"),
		("Take Me Home Tonight/Be My Baby (feat. Ronnie Spector)", "Eddie Money", "Eddie Money", "Take Me Home Tonight"),
		("September", "Earth, Wind and Fire", "Earth, Wind & Fire", "September"),
	])
	func matchesOtherSpellings(title: String, artist: String, found_artist: String, found_title: String) {
		#expect(pickGenre(from: [song(found_artist, found_title, "Pop")], title: title, artist: artist) == "Pop")
	}

	@Test func removesSlash() {
		#expect(pickGenre(from: [song("Nas", "N.Y. State of Mind", "Hip-Hop/Rap")], title: "NY State of Mind", artist: "Nas") == "Hip-Hop & Rap")
	}
}

@MainActor
struct LibrarySuggestionTests {
	private func library(_ find_genre: @escaping (String, String) async throws -> String?) -> Library {
		let library = Library(genres: GenreList(defaults: nil), request_gap: .zero, find_genre: find_genre)
		library.songs = ["One", "Two", "Three"].map { UntaggedSong(url: URL(fileURLWithPath: "/music/\($0).mp3"), title: $0, artist: "Boston") }
		return library
	}

	@Test func selectsSongsWithSuggestion() async {
		let library = library { title, _ in title == "Two" ? nil : "Rock" }
		await library.suggestGenres()
		#expect(library.songs.map(\.suggested_genre) == ["Rock", "", "Rock"])
		#expect(library.selected_suggestions.map(\.title) == ["One", "Three"])
		#expect(!library.busy)
	}

	@Test func keepsSuggestionsWhenSearchFails() async {
		let library = library { title, _ in
			if title == "Two" {
				throw HTTPError(status: 403, address: "itunes.apple.com")
			}
			return "Rock"
		}
		await library.suggestGenres()
		#expect(library.songs.map(\.suggested_genre) == ["Rock", "", ""])
		#expect(library.status.contains("403"))
		#expect(!library.busy)
	}

	@Test func stops() async {
		var library: Library!
		library = self.library { _, _ in
			library.stopSuggesting()
			return "Rock"
		}
		await library.suggestGenres()
		#expect(library.songs.map(\.suggested_genre) == ["Rock", "", ""])
	}
}
