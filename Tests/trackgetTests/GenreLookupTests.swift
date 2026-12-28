import Foundation
import Testing
@testable import trackget

struct PickMatchTests {
	private func song(_ artist: String, _ track: String, _ genre: String?) -> AppleSong {
		AppleSong(artistName: artist, trackName: track, primaryGenreName: genre)
	}

	@Test func ignoresOtherArtistsAndTitles() {
		let songs = [
			song("Twinkle Twinkle Little Rock Star", "Foreplay / Long Time", "Children's Music"),
			song("Boston", "Peace of Mind", "Pop"),
			song("Boston", "Foreplay / Long Time", "Rock"),
		]
		#expect(pickMatch(from: songs, title: "Foreplay / Long Time", artist: "Boston")?.genre == "Rock")
		#expect(pickMatch(from: songs, title: "Foreplay / Long Time", artist: "Kansas")?.genre == nil)
	}

	@Test func ignoresRemixes() {
		let songs = [
			song("M83", "Midnight City (Eric Prydz Private Remix)", "Dance"),
			song("M83", "Midnight City (Remix)", "Dance"),
			song("M83", "Midnight City", "Rock"),
		]
		#expect(pickMatch(from: songs, title: "Midnight City", artist: "M83")?.genre == "Rock")
		#expect(pickMatch(from: songs, title: "Midnight City (Eric Prydz Private Remix)", artist: "M83")?.genre == "Dance")
	}

	@Test(arguments: ["Midnight City (Remixes)", "Midnight City (Remixed by Bob)"])
	func doesNotTakeRemixForTheSong(title: String) {
		#expect(pickMatch(from: [song("M83", "Midnight City", "Rock")], title: title, artist: "M83") == nil)
	}

	@Test func prefersSongOverMedley() {
		let medley = song("Boston", "Foreplay / Long Time", "Pop")
		#expect(pickMatch(from: [medley, medley, song("Boston", "Long Time", "Rock")], title: "Long Time", artist: "Boston")?.genre == "Rock")
	}

	@Test func keepsMatchWithoutGenre() {
		#expect(pickMatch(from: [song("Boston", "Long Time", nil)], title: "Long Time", artist: "BOSTON") == AppleMatch(artist: "Boston", genre: nil))
	}

	@Test func mostCommonGenreWins() {
		let songs = [song("Forss", "Flickermood", "Soundtrack"), song("Forss", "Flickermood", "Electronic"), song("Forss", "Flickermood", "Electronic")]
		#expect(pickMatch(from: songs, title: "Flickermood", artist: "Forss")?.genre == "Electronic")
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
		#expect(pickMatch(from: [song(found_artist, found_title, "Pop")], title: title, artist: artist)?.genre == "Pop")
	}

	@Test func usesAppleSpellingOfArtist() {
		#expect(pickMatch(from: [song("Boston", "More Than a Feeling", "Rock")], title: "more than a feeling", artist: "BOSTON")?.artist == "Boston")
		let guests = [song("Daft Punk, Pharrell Williams & Nile Rodgers", "Get Lucky", "Pop")]
		#expect(pickMatch(from: guests, title: "Get Lucky", artist: "daft punk")?.artist == "Daft Punk")
	}

	@Test func takesGenreFromTheFirstResults() {
		let first = Array(repeating: song("Boston", "Long Time", "Rock"), count: 50)
		let later = Array(repeating: song("Boston", "Long Time", "Pop"), count: 60)
		#expect(pickMatch(from: first + later, title: "Long Time", artist: "Boston")?.genre == "Rock")
	}

	@Test func listsAlbums() {
		var long_time = song("Boston", "Long Time", "Rock")
		long_time.collectionName = "Boston"
		long_time.releaseDate = "1976-08-25"
		let first = Array(repeating: song("Boston", "Long Time", "Rock"), count: 50)
		#expect(pickMatch(from: first + [long_time], title: "Long Time", artist: "Boston")?.albums.map(\.name) == ["Boston"])
	}

	@Test func removesSlash() {
		#expect(pickMatch(from: [song("Nas", "N.Y. State of Mind", "Hip-Hop/Rap")], title: "NY State of Mind", artist: "Nas")?.genre == "Hip-Hop & Rap")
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
		#expect(library.selection == Set([library.songs[0].id, library.songs[2].id]))
		#expect(!library.busy)

		library.selection = Set(library.songs.map(\.id))
		#expect(library.selected_suggestions.map(\.title) == ["One", "Three"])
	}

	@Test func suggestsKnownSpelling() async {
		let library = library { _, _ in "Hip Hop" }
		library.genres.remember("Hip-Hop")
		await library.suggestGenres()
		#expect(library.songs.map(\.suggested_genre) == ["Hip-Hop", "Hip-Hop", "Hip-Hop"])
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

	@Test func stopsAndContinues() async {
		var searched: [String] = []
		var library: Library!
		library = self.library { title, _ in
			searched.append(title)
			if title == "One" {
				library.stopSuggesting()
			}
			return "Rock"
		}
		await library.suggestGenres()
		#expect(library.songs.map(\.suggested_genre) == ["Rock", "", ""])

		await library.suggestGenres()
		#expect(library.songs.map(\.suggested_genre) == ["Rock", "Rock", "Rock"])
		#expect(searched == ["One", "Two", "Three"])
	}
}
