import Foundation
import Testing
@testable import trackget

@MainActor
private final class Clock {
	var now = Date(timeIntervalSince1970: 1_000_000)
	func pass(days: Double) { now += days * 24 * 60 * 60 }
}

@MainActor
struct AppleCacheTests {
	private let folder: URL
	private let clock = Clock()
	private let debut = AppleAlbum(name: "Debut", artist: "Editors", release_date: "2007", track_number: "7/9", disc_count: 1, disc_number: "1/1", collection_id: 7, cover_url: URL(string: "https://a.example/a.jpg"), seconds: 200, part_tracks: ["one": "1"])

	init() throws {
		folder = try makeFolder().appendingPathComponent("cache")
	}

	private func cache(limit: AppleLimit = AppleLimit()) -> AppleCache {
		AppleCache(folder: folder, limit: limit, now: { [clock] in clock.now })
	}

	private func match(_ genre: String) -> AppleMatch {
		AppleMatch(artist: "Editors", genre: genre, albums: [debut])
	}

	private func search(_ cache: AppleCache, _ title: String = "One", finds found: AppleMatch?) async throws -> (match: AppleMatch?, searches: Int) {
		var searches = 0
		let match = try await cache.match(title: title, artist: "Editors") { _, _ in
			searches += 1
			return found
		}
		// Lets a refresh in the background end
		for _ in 0..<20 {
			await Task.yield()
		}
		return (match, searches)
	}

	@Test func keepsTheWholeMatchAfterRestart() async throws {
		#expect(!cache().hasMatch(title: "One", artist: "Editors"))
		#expect(try await search(cache(), finds: match("Rock")).searches == 1)
		#expect(cache().hasMatch(title: "One", artist: "Editors"))
		let again = try await search(cache(), finds: nil)
		#expect(again.match == match("Rock"))
		#expect(again.searches == 0)
	}

	@Test func sameSongHasTheSameKey() {
		let key = searchKey(title: "One", artist: "Editors")
		#expect(searchKey(title: "One (feat. Guest)", artist: "Editors") == key)
		#expect(searchKey(title: "one ", artist: "EDITORS") == key)
		#expect(searchKey(title: "One (Live)", artist: "Editors") != key)
		#expect(searchKey(title: "One (Live feat. Guest)", artist: "Editors") != key)
		#expect(searchKey(title: "One", artist: "Other") != key)
	}

	@Test func refreshesOldMatchInTheBackground() async throws {
		let cache = cache()
		_ = try await search(cache, finds: match("Rock"))
		clock.pass(days: 179)
		#expect(try await search(cache, finds: match("Pop")).searches == 0)
		clock.pass(days: 2)
		let old = try await search(cache, finds: match("Pop"))
		#expect(old.match == match("Rock"))
		#expect(old.searches == 1)
		let new = try await search(cache, finds: nil)
		#expect(new.match == match("Pop"))
		#expect(new.searches == 0)
	}

	@Test func refreshWithoutResultKeepsTheOldMatch() async throws {
		let cache = cache()
		_ = try await search(cache, finds: match("Rock"))
		clock.pass(days: 181)
		#expect(try await search(cache, finds: nil).searches == 1)
		let again = try await search(cache, finds: match("Pop"))
		#expect(again.match == match("Rock"))
		#expect(again.searches == 1)
	}

	@Test func refreshesOnceAtATime() async throws {
		let cache = cache()
		_ = try await search(cache, finds: match("Rock"))
		clock.pass(days: 181)
		var searches = 0
		for _ in 0..<3 {
			_ = try await cache.match(title: "One", artist: "Editors") { _, _ in
				searches += 1
				try await Task.sleep(for: .milliseconds(50))
				return nil
			}
		}
		try await Task.sleep(for: .milliseconds(100))
		#expect(searches == 1)
	}

	@Test func refreshLeavesTurnsForTheUser() async throws {
		let limit = AppleLimit(SearchLimit(count: 2, window: .seconds(60)))
		let cache = cache(limit: limit)
		_ = try await search(cache, finds: match("Rock"))
		clock.pass(days: 181)
		#expect(await limit.waitForTurn { _ in })
		#expect(try await search(cache, finds: match("Pop")).searches == 0)
	}

	@Test func spareTurnsCountAsSearches() {
		let limit = AppleLimit(SearchLimit(count: 2, window: .seconds(60)))
		#expect(limit.takeSpareTurn())
		#expect(!limit.takeSpareTurn())
	}

	@Test func oldSearchesFreeTheirTurns() {
		let start = ContinuousClock.now
		var limit = SearchLimit(count: 3, window: .seconds(60))
		limit.record(at: start)
		limit.record(at: start + .seconds(30))
		#expect(limit.free(at: start + .seconds(31)) == 1)
		#expect(limit.free(at: start + .seconds(61)) == 2)
	}

	@Test func stopWorksWhenEverySongIsCached() async throws {
		let cache = cache()
		let library = Library(genres: GenreList(defaults: nil), cache: cache, find_match: { _, _ in nil })
		library.songs = (0..<50).map { LibrarySong(url: URL(fileURLWithPath: "/\($0).mp3"), duration: 200, tags: ["title": "Song \($0)", "artist": "Editors"]) }
		for song in library.songs {
			_ = try await search(cache, song.title, finds: match("Rock"))
		}
		let work = Task { await findAllDetails(library) }
		while !library.busy, library.status.isEmpty {
			await Task.yield()
		}
		library.stop()
		await work.value
		#expect(library.songs.count(where: \.was_searched) < 50)
	}

	@Test func missingSongIsSearchedAgainTheNextDay() async throws {
		let cache = cache()
		#expect(try await search(cache, finds: nil).searches == 1)
		#expect(cache.hasMatch(title: "One", artist: "Editors"))
		#expect(try await search(cache, finds: match("Rock")).searches == 0)
		clock.pass(days: 1.1)
		#expect(!cache.hasMatch(title: "One", artist: "Editors"))
		#expect(try await search(cache, finds: match("Rock")).match == match("Rock"))
	}

	@Test func failedSearchIsNotKept() async throws {
		let cache = cache()
		await #expect(throws: ShellError.self) {
			try await cache.match(title: "One", artist: "Editors") { _, _ in throw ShellError(message: "offline") }
		}
		#expect(!cache.hasMatch(title: "One", artist: "Editors"))
	}

	@Test func damagedFileIsSearchedAgain() async throws {
		let cache = cache()
		_ = try await search(cache, finds: match("Rock"))
		let file = try #require(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
		try Data("{".utf8).write(to: file)
		#expect(try await search(cache, finds: match("Pop")).match == match("Pop"))
	}

	@Test func keepsAlbumTracks() async throws {
		let song = AppleSong(artistName: "Editors", trackName: "One", primaryGenreName: nil, collectionId: 7, trackNumber: 1)
		_ = try await cache().tracks(of: 7) { _ in [song] }
		#expect(cache().hasTracks(of: 7) && !cache().hasTracks(of: 8))
		let tracks = try await cache().tracks(of: 7) { _ in [] }
		#expect(tracks.map(\.trackName) == ["One"])
		_ = try await cache().tracks(of: 8) { _ in [] }
		clock.pass(days: 1.1)
		#expect(!cache().hasTracks(of: 8))
	}

	@Test func tabsShareTheCacheAndSkipTheWait() async throws {
		let files = try makeFolder()
		let file = try await makeSong("song.mp3", tags: ["title=One (feat. Guest)", "artist=Editors"], in: files)
		let start = ContinuousClock.now
		let limit = AppleLimit(SearchLimit(count: 1, window: .seconds(60)))
		let cache = cache(limit: limit)
		let genres = GenreList(defaults: nil)
		var searches = 0
		let find_match: (String, String) async throws -> AppleMatch? = { [self] _, _ in
			searches += 1
			return match("Rock")
		}
		let model = Model(genres: genres, limit: limit, cache: cache, run_ytdlp: { _, onLine in
			["[track] One", "[artists] [\"Editors\"]", "[video_title] One", "[uploader] Editors"].forEach(onLine)
			return 0
		}, find_match: find_match, find_tracks: { _ in [] })
		model.url = "https://a.example/One"
		await model.lookUp()
		await model.lookUp()
		#expect(model.track.genre == "Rock")

		let song = AppleSong(artistName: "Editors", trackName: "One", primaryGenreName: nil, trackNumber: 1)
		_ = try await cache.tracks(of: 7) { _ in [song] }
		var list = SongList(kind: .album)
		list.add(try JSONDecoder().decode(ListEntry.self, from: Data(#"{"url": "https://a.example/One", "title": "One"}"#.utf8)))
		model.list = list
		await model.useListAlbum(debut)
		#expect(model.list?.has_places == true)

		let editor = Editor(genres: genres, limit: limit, cache: cache, find_match: find_match)
		await editor.open(file)
		await editor.findDetails()
		#expect(editor.genre == "Rock")
		editor.close()

		let library = Library(genres: genres, limit: limit, cache: cache, find_match: find_match)
		library.songs = [LibrarySong(url: file, duration: 200, tags: ["title": "One", "artist": "Editors"])]
		await findAllDetails(library)
		#expect(library.songs[0].new_genre == "Rock")
		#expect(searches == 1)
		#expect(ContinuousClock.now - start < .seconds(30))
	}
}
