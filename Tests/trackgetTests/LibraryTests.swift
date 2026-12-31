import Foundation
import Testing
@testable import trackget

private let rumours = AppleAlbum(name: "Rumours", artist: "Fleetwood Mac", release_date: "1977-02-04", track_number: "2/11", disc_count: 1, disc_number: "1/1")

private func song(_ tags: [String: String] = [:], file: String = "song", duration: Double = 257) -> LibrarySong {
	LibrarySong(url: URL(fileURLWithPath: "/music/\(file).mp3"), duration: duration, tags: tags)
}

struct NewTagsTests {
	private let all = ["genre": "Rock", "album": "Rumours", "album_artist": "Fleetwood Mac", "date": "1977", "track": "2/11", "disc": "1/1"]

	@Test func listsMissingTags() {
		#expect(song().missing == ["genre", "album", "album artist", "year", "track"])
		#expect(song(all.merging(["disc": "", "track": " "]) { $1 }).missing == ["track"])
	}

	@Test func fillsAllMissingTags() {
		#expect(newTags(for: song(), genre: "Rock", album: rumours) == all)
		#expect(newTags(for: song(), genre: "", album: nil).isEmpty)
	}

	@Test func neverReplacesTags() {
		let tags = ["genre": "Pop", "album": "Mine", "date": "2004", "track": "2"]
		#expect(newTags(for: song(tags), genre: "Rock", album: rumours) == ["album_artist": "Fleetwood Mac", "disc": "1/1"])
	}

	@Test func replacesAlbumNamedAfterTheWholeSong() {
		let split = song(all.merging(["title": "Long Time", "album": "Foreplay / Long Time", "track": "1/2", "disc": "2/2"]) { $1 })
		#expect(split.missing == ["album", "album artist", "year", "track"])
		#expect(newTags(for: split, genre: "Pop", album: rumours) == all.filter { $0.key != "genre" })
		#expect(song(all.merging(["title": "Rumours"]) { $1 }).missing.isEmpty)
		#expect(song(all.merging(["title": "Long Time", "album": "One / Two"]) { $1 }).missing.isEmpty)
	}

	@Test func clearsNumbersOfOldSplitWhenTheAlbumHasNone() {
		let album = AppleAlbum(name: "Rumours", artist: "Fleetwood Mac", release_date: "1977", track_number: "", disc_count: 1)
		var split = song(all.merging(["title": "Long Time", "album": "Foreplay / Long Time", "track": "2/2", "disc": ""]) { $1 })
		#expect(newTags(for: split, genre: "", album: album) == ["album": "Rumours", "album_artist": "Fleetwood Mac", "date": "1977", "track": ""])
		#expect(newTags(for: split, genre: "", album: nil).isEmpty)
		var separate = album
		separate.part_tracks = ["longtime": "4/11"]
		#expect(newTags(for: split, genre: "", album: separate)["track"] == "4/11")
		split.chosen_album = album
		#expect(split.album_summary == "Rumours, by Fleetwood Mac, 1977, no track number")
	}

	@Test func offersOnlyTheCover() {
		var complete = song(all)
		complete.chosen_album = AppleAlbum(name: "Rumours", artist: "A", release_date: "1977", track_number: "2", disc_count: 1, cover_url: URL(fileURLWithPath: "/cover.jpg"))
		#expect(!complete.has_details)
		complete.needs_cover = true
		#expect(complete.has_details)
		#expect(complete.album_summary == "new cover")
	}

	@Test func skipsNumbersOfAnotherEdition() {
		#expect(newTags(for: song(["track": "9/20"]), genre: "", album: rumours)["disc"] == nil)
		#expect(newTags(for: song(["disc": "2/2"]), genre: "", album: rumours)["track"] == nil)
	}

	@Test func readsNumbersWithLeadingZero() {
		#expect(newTags(for: song(["track": "02/11"]), genre: "", album: rumours)["disc"] == "1/1")
		#expect(newTags(for: song(["disc": "01"]), genre: "", album: rumours)["track"] == "2/11")
	}

	@Test func keepsTrackWhenTheAlbumHasNoDisc() {
		let album = AppleAlbum(name: "Rumours", artist: "A", release_date: "1977", track_number: "2/11", disc_count: 1)
		#expect(newTags(for: song(["disc": "1/1"]), genre: "", album: album)["track"] == "2/11")
	}
}

struct SongLengthTests {
	private func album(_ seconds: Double?, same_recording: Bool) -> AppleAlbum {
		AppleAlbum(name: "A", artist: "A", release_date: "1977", track_number: "1", disc_count: 1, is_same_recording: same_recording, seconds: seconds)
	}

	@Test func findsLengthOfAnotherRecording() {
		let albums = [album(257, same_recording: true), album(310, same_recording: false), album(nil, same_recording: false)]
		#expect(fitsOnlyOtherRecording(311, albums))
		#expect(!fitsOnlyOtherRecording(257, albums))
		#expect(!fitsOnlyOtherRecording(200, albums))
		#expect(!fitsOnlyOtherRecording(257, albums + [album(257, same_recording: false)]))
		#expect(fitsOnlyOtherRecording(267, albums + [album(267, same_recording: false)]))
	}
}

struct SearchLimitTests {
	@Test func allowsSetThenWaitsForTheOldest() {
		let start = ContinuousClock.now
		var limit = SearchLimit(count: 2, window: .seconds(60))
		limit.record(at: start)
		#expect(limit.wait(at: start) == .zero)
		limit.record(at: start + .seconds(10))
		#expect(limit.wait(at: start + .seconds(20)) == .seconds(40))
		#expect(limit.wait(at: start + .seconds(61)) == .zero)
		limit.record(at: start + .seconds(61))
		#expect(limit.wait(at: start + .seconds(61)) == .seconds(9))
	}
}

@MainActor
struct AppleLimitTests {
	@Test func waitsUntilStoppedWhenTheLimitIsReached() async {
		let limit = AppleLimit(SearchLimit(count: 1, window: .seconds(60)))
		#expect(await limit.waitForTurn { _ in })
		var reasons: [String] = []
		let has_turn = await limit.waitForTurn(shouldStop: { !reasons.isEmpty }) { reasons.append($0) }
		#expect(!has_turn)
		#expect(reasons == ["Apple allows the next search in 60 s…"])
	}
}

@MainActor
struct LibrarySearchTests {
	private func library(
		limit: AppleLimit = AppleLimit(),
		_ find_match: @escaping (String, String) async throws -> AppleMatch?
	) -> Library {
		let library = Library(genres: GenreList(defaults: nil), limit: limit, find_match: find_match)
		library.songs = ["One", "Two", "Three"].map { song(["title": $0, "artist": "Boston"], file: $0) }
		return library
	}

	private func genres(_ library: Library) -> [String] {
		library.songs.map(\.new_genre)
	}

	private let rock = AppleMatch(artist: "Boston", genre: "Rock")

	@Test func appliesOnlySongsWithDetails() async {
		let library = library { title, _ in title == "Two" ? nil : rock }
		await findAllDetails(library)
		#expect(genres(library) == ["Rock", "", "Rock"])
		#expect(!library.busy)
		#expect(library.selected_details.map(\.title) == ["One", "Three"])
	}

	@Test func suggestsKnownSpelling() async {
		let library = library { _, _ in AppleMatch(artist: "Boston", genre: "Hip Hop") }
		library.genres.remember("Hip-Hop")
		await findAllDetails(library)
		#expect(genres(library) == ["Hip-Hop", "Hip-Hop", "Hip-Hop"])
	}

	@Test func keepsDetailsWhenSearchFails() async {
		let library = library { title, _ in
			if title == "Two" {
				throw HTTPError(status: 403, address: "itunes.apple.com")
			}
			return rock
		}
		await findAllDetails(library)
		#expect(genres(library) == ["Rock", "", ""])
		#expect(library.status.contains("403"))
		#expect(!library.busy)
	}

	@Test func stopsAndContinues() async {
		var searched: [String] = []
		var library: Library!
		library = self.library { title, _ in
			searched.append(title)
			if title == "One" {
				library.stop()
			}
			return rock
		}
		await findAllDetails(library)
		#expect(genres(library) == ["Rock", "", ""])
		#expect(library.selection == Set(library.songs.map(\.id)))

		await library.findDetails()
		#expect(genres(library) == ["Rock", "Rock", "Rock"])
		#expect(searched == ["One", "Two", "Three"])
		#expect(library.selection == Set(library.songs.map(\.id)))
	}

	@Test func keepsUnsearchedSongsTickedAfterStop() async {
		var searched: [String] = []
		var library: Library!
		library = self.library { title, _ in
			searched.append(title)
			library.stop()
			return nil
		}
		library.selection = [library.songs[0].id, library.songs[2].id]
		await library.findDetails()
		#expect(library.selection == [library.songs[0].id, library.songs[2].id])
		#expect(library.status.contains("0 of 2"))
		await library.findDetails()
		#expect(searched == ["One", "Three"])
	}

	@Test func stopsWhileItWaitsForTheLimit() async {
		let library = library(limit: AppleLimit(SearchLimit(count: 1, window: .seconds(60)))) { _, _ in rock }
		let search = Task { await findAllDetails(library) }
		while !library.status.contains("next search") && !library.status.hasPrefix("Found") {
			await Task.yield()
		}
		library.stop()
		await search.value
		#expect(genres(library) == ["Rock", "", ""])
		#expect(!library.busy)
	}

	@Test func choosesAlbum() async {
		let live = AppleAlbum(name: "Rumours (Live)", artist: "Fleetwood Mac", release_date: "1980", track_number: "1", disc_count: 1, is_same_recording: false, seconds: 310)
		let library = library { _, _ in AppleMatch(artist: "Fleetwood Mac", genre: nil, albums: [rumours, live]) }
		library.songs = [
			song(["title": "Dreams", "artist": "Fleetwood Mac"], file: "plain"),
			song(["title": "Dreams", "artist": "Fleetwood Mac"], file: "Dreams (Live)"),
			song(["title": "Dreams", "artist": "Fleetwood Mac"], file: "long", duration: 310),
			song(["title": "Dreams", "artist": "Fleetwood Mac", "album": "Rumours (Live)"], file: "live album"),
			song(["title": "Dreams", "artist": "Fleetwood Mac", "album": "Tusk"], file: "other album"),
		]
		await findAllDetails(library)
		#expect(library.songs.map { $0.new_tags["album"] } == ["Rumours", nil, nil, nil, nil])
		#expect(library.songs.map { $0.new_tags["track"] } == ["2/11", nil, nil, "1", nil])
	}

	@Test func offersAlbumsToChoose() async {
		let live = AppleAlbum(name: "Rumours (Live)", artist: "Fleetwood Mac", release_date: "1980", track_number: "1", disc_count: 1)
		let tusk = AppleAlbum(name: "Tusk", artist: "Fleetwood Mac", release_date: "1979", track_number: "3", disc_count: 1)
		var searches = 0
		let library = library { _, _ in
			searches += 1
			return AppleMatch(artist: "Fleetwood Mac", genre: nil, albums: [rumours, live, tusk])
		}
		library.songs = [
			song(["title": "Dreams (Live)", "artist": "Fleetwood Mac"], file: "one"),
			song(["title": "Dreams", "artist": "Fleetwood Mac", "album": "Rumours (Remastered)", "track": "2/11"], file: "two"),
		]
		await findAllDetails(library)
		#expect(library.songs.map { $0.album_choices.map(\.name) } == [["Rumours", "Rumours (Live)", "Tusk"], ["Rumours", "Rumours (Live)", "Tusk"]])
		#expect(library.songs.map(\.needs_album_choice) == [true, false])
		#expect(library.songs[1].album_summary == "by Fleetwood Mac, 1977, disc 1/1")
		#expect(library.status.contains("choose an album for 1"))

		library.useAlbum(tusk, for: library.songs[0])
		#expect(library.songs[0].album_summary == "Tusk, by Fleetwood Mac, 1979, track 3")
		#expect(library.selection.count == 2)
		library.useAlbum(nil, for: library.songs[0])
		#expect(library.songs[0].new_tags.isEmpty)
		#expect(library.selection == [library.songs[1].id])

		library.selection = []
		await library.findDetails()
		#expect(searches == 2)
	}

	@Test func searchesOnlySelectedSongs() async {
		var searched: [String] = []
		let library = library { title, _ in
			searched.append(title)
			return rock
		}
		library.selection = [library.songs[1].id]
		await library.findDetails()
		#expect(searched == ["Two"])
		#expect(library.status.contains("1 of 1"))
		#expect(library.selection == [library.songs[1].id])

		library.selection = Set(library.songs.map(\.id))
		await library.findDetails()
		#expect(searched == ["Two", "One", "Three"])
		library.selection = []
		#expect(library.songs_to_search.isEmpty)
		await library.findDetails()
		#expect(searched.count == 3)
	}

	@Test func searchesTickedSongAgainAndNoOther() async {
		var searched: [String] = []
		let tusk = AppleAlbum(name: "Tusk", artist: "Fleetwood Mac", release_date: "1979", track_number: "3/20", disc_count: 1, disc_number: "1/1", cover_url: URL(string: "https://a.example/tusk.jpg"))
		let library = library { title, artist in
			searched.append(title)
			return AppleMatch(artist: artist, genre: "Pop", albums: [tusk])
		}
		let tags = ["title": "Sara", "artist": "Fleetwood Mac", "genre": "Rock", "album": "Wrong", "album_artist": "Fleetwood Mac", "date": "2004", "track": "9", "disc": "2/2"]
		library.songs.append(song(tags, file: "complete"))
		library.lists_all = true
		library.selection = [library.songs[3].id]
		await library.findDetails()
		await library.findDetails()
		#expect(searched == ["Sara", "Sara"])
		#expect(library.selection == [library.songs[3].id])
		#expect(library.songs[3].new_tags.isEmpty)
		#expect(library.status.contains("choose an album for 1"))

		library.useAlbum(tusk, for: library.songs[3])
		#expect(library.songs[3].new_tags == ["album": "Tusk", "date": "1979", "track": "3/20", "disc": "1/1"])
		#expect(library.songs[3].new_cover == tusk.cover_url)
		var applied = library.songs[3]
		applied.tags.merge(applied.new_tags) { $1 }
		#expect(!applied.has_details)
		await library.findDetails()
		#expect(!library.songs[3].has_details)
	}

	@Test func newSearchOnlyFillsGapsAgain() async {
		let tusk = AppleAlbum(name: "Tusk", artist: "Fleetwood Mac", release_date: "1979", track_number: "3/20", disc_count: 1)
		let library = library { _, artist in AppleMatch(artist: artist, genre: nil, albums: [tusk]) }
		library.songs = [song(["title": "Sara", "artist": "Fleetwood Mac", "genre": "Rock", "album": "Tusk", "album_artist": "Fleetwood Mac", "date": "2004", "track": "9"])]
		library.lists_all = true
		await findAllDetails(library)
		library.useAlbum(tusk, for: library.songs[0])
		#expect(library.songs[0].new_tags["date"] == "1979")
		await library.findDetails()
		#expect(library.songs[0].chosen_album == tusk)
		#expect(library.songs[0].new_tags["date"] == nil)
	}

	@Test func searchUsesTagsSavedDuringTheSearch() async {
		var searched: [String] = []
		var edit = {}
		let library = library { title, artist in
			searched.append(title)
			edit()
			return AppleMatch(artist: artist, genre: "Genre of \(title)")
		}
		edit = { [weak library] in
			library?.songs[1].tags["title"] = "Right"
			edit = {}
		}
		await findAllDetails(library)
		#expect(searched == ["One", "Right", "Three"])
		#expect(genres(library) == ["Genre of One", "Genre of Right", "Genre of Three"])
	}

	@Test(arguments: ["title", "artist", "album"])
	func dropsResultOfOldTags(key: String) async {
		var edit = {}
		let library = library { _, artist in
			edit()
			return AppleMatch(artist: artist, genre: "Rock")
		}
		edit = { [weak library] in library?.songs[0].tags[key] = "Right" }
		await findAllDetails(library)
		#expect(genres(library) == ["", "Rock", "Rock"])
		#expect(library.songs.map(\.was_searched) == [false, true, true])
		#expect(library.songs_to_search.map(\.id) == [library.songs[0].id])
		#expect(library.status == "Found details for 2 of 3 songs")
		#expect(!library.busy)
	}

	@Test func searchSkipsSongConvertedMeanwhile() async {
		var searched: [String] = []
		var convert = {}
		let library = library { title, _ in
			searched.append(title)
			convert()
			return rock
		}
		convert = { [weak library] in library?.followFile(URL(fileURLWithPath: "/music/Two.mp3"), to: URL(fileURLWithPath: "/music/Two.m4a")) }
		await findAllDetails(library)
		#expect(searched == ["One", "Three"])
		#expect(library.songs.map(\.was_searched) == [true, false, true])
	}

	@Test func leavesHiddenSongsAlone() async {
		let library = library { _, _ in rock }
		library.songs[0].tags = ["title": "One", "genre": "Pop", "album": "A", "album_artist": "A", "date": "1976", "track": "1"]
		library.selection = [library.songs[0].id]
		#expect(library.shown.map(\.title) == ["Two", "Three"])
		#expect(library.songs_to_search.isEmpty)
		library.lists_all = true
		#expect(library.songs_to_search.map(\.title) == ["One"])
	}

	@Test func countsThumbnailsAsMissingOnlyWhenAsked() {
		let library = library { _, _ in nil }
		library.songs[0].has_video_thumbnail = true
		library.songs[1].needs_cover = true
		library.replaces_thumbnails = false
		#expect(library.songs.map(\.needs_cover) == [false, true, false])
		library.replaces_thumbnails = true
		#expect(library.songs.map(\.needs_cover) == [true, true, false])
	}

	@Test func searchesPartByTheWholeSong() async {
		var searched: [String] = []
		let live = AppleAlbum(name: "Live", artist: "A", release_date: "1980", track_number: "1", disc_count: 1, is_same_recording: false, seconds: 257)
		let library = library { title, _ in
			searched.append(title)
			return AppleMatch(artist: "Fleetwood Mac", genre: nil, albums: [rumours, live])
		}
		library.songs = [song(["title": "Long Time", "artist": "Fleetwood Mac", "album": "Foreplay / Long Time", "track": "2/2"])]
		await findAllDetails(library)
		#expect(searched == ["Foreplay / Long Time"])
		#expect(library.songs[0].new_tags["album"] == "Rumours")
		#expect(library.songs[0].new_tags["track"] == "2/11")
	}

	@Test func setsGenreOnlyWhereItIsMissing() {
		let library = library { _, _ in nil }
		library.songs[1].tags["genre"] = "Jazz"
		library.selection = Set(library.songs.map(\.id))
		#expect(library.selected_without_genre.map(\.title) == ["One", "Three"])
		#expect(!library.can_set_genre)
		library.genre = "Rock"
		#expect(library.can_set_genre)
	}
}
