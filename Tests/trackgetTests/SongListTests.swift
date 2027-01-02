import Foundation
import Testing
@testable import trackget

private let album_id = "OLAK5uy_abc"
private let album_url = "https://music.youtube.com/playlist?list=OLAK5uy_abc"
private let playlist_url = "https://www.youtube.com/playlist?list=PLabc"

private func entry(_ title: String?, uploader: String = "EDITORS", list_id: String = "PLabc", list_title: String = "Road Trip") -> ListEntry {
	ListEntry(url: "https://a.example/\(title ?? "")", title: title, uploader: uploader, playlist_title: list_title, playlist_id: list_id)
}

struct ListAddressTests {
	@Test(arguments: [album_url, playlist_url, "https://youtube.com/playlist?list=PL1&si=x", " https://music.youtube.com/browse/MPREb_gTAcphH99wE "])
	func acceptsLists(address: String) {
		#expect(isListAddress(address))
	}

	@Test(arguments: [
		"https://www.youtube.com/watch?v=abc&list=PLabc",
		"https://youtu.be/abc?list=PLabc",
		"https://www.youtube.com/playlist",
		"https://notyoutube.com/playlist?list=PLabc",
		"https://music.youtube.com/browse/UCabc",
		"",
	])
	func rejectsSongs(address: String) {
		#expect(!isListAddress(address))
	}
}

struct ListKindTests {
	@Test(arguments: [(album_url, ListKind.album), ("https://music.youtube.com/browse/MPREb_abc", .album), (playlist_url, .playlist)])
	func readsKindFromTheAddress(address: String, kind: ListKind) {
		#expect(listKind(of: address) == kind)
	}
}

struct SongListTests {
	@Test func readsAlbumFromListID() {
		var list = SongList(kind: .playlist)
		list.add(entry("Song - Remastered 2009", uploader: "Editors - Topic", list_id: album_id, list_title: "Album - Debut"))
		#expect(list.kind == .album)
		#expect(list.title == "Debut")
		#expect([list.songs[0].title, list.songs[0].artist] == ["Song - Remastered 2009", "Editors"])
	}

	@Test func guessesNamesInPlaylist() {
		var list = SongList(kind: .playlist)
		list.add(entry("Toto - Africa (Official Video)", uploader: "TotoVEVO"))
		list.add(entry("Song - Live", uploader: "Boston - Topic"))
		#expect(list.kind == .playlist)
		#expect(list.songs.map(\.title) == ["Africa", "Song - Live"])
		#expect(list.songs.map(\.artist) == ["Toto", "Boston"])
	}

	@Test func leavesOutUnavailableSongs() {
		var list = SongList(kind: .playlist)
		for title in ["[Private video]", "[Deleted video]", nil, "One"] {
			list.add(entry(title))
		}
		#expect(list.songs.map(\.include) == [false, false, false, true])
		#expect(list.is_complete)
	}

	@Test func newKindKeepsEditedNames() {
		var list = SongList(kind: .playlist)
		list.add(entry("Toto - Africa"))
		list.add(entry("Toto - Rosanna"))
		list.add(entry("Toto - Hold the Line"))
		list.songs[1].title = "Mine"
		list.songs[2].state = .saved
		list.setKind(.album)
		#expect(list.songs.map(\.title) == ["Toto - Africa", "Mine", "Hold the Line"])
	}

	@Test func usesSpellingOfTheArtist() {
		var list = SongList(kind: .album)
		list.add(entry("One"))
		list.add(entry("Two", uploader: "Other"))
		list.add(entry("Three"))
		list.songs[2].title = "Mine"
		list.useSpelling(of: "Editors")
		#expect(list.songs.map(\.artist) == ["Editors", "Other", "EDITORS"])
		#expect(!list.songs[0].is_edited)
	}

	@Test func waitsOnlyForIncludedUnsavedSongs() {
		var list = SongList(kind: .playlist)
		for title in ["One", "Two", "Three"] {
			list.add(entry(title))
		}
		list.songs[0].state = .saved
		list.songs[1].include = false
		#expect(list.waiting.map(\.title) == ["Three"])
		#expect(!list.has_only_failed)
		list.songs[2].state = .failed("x")
		#expect(list.has_only_failed)
		list.songs[2].artist = " "
		#expect(!list.is_complete)
		list.songs[2].state = .saved
		#expect(!list.is_complete && !list.has_only_failed)
	}

	@Test func givesDiscOnlyToSingleDiscAlbums() {
		var list = SongList(kind: .album)
		list.add(entry("One"))
		list.add(entry("Two"))
		var details = Track()
		let guess = TrackGuess(artist: "Editors", title: "Two", featured: ["Guest"])
		for (discs, disc) in [(1, "1/1"), (2, "")] {
			details.useAlbum(AppleAlbum(name: "Debut", artist: "Editors", release_date: "2007", track_number: "1/9", disc_count: discs, disc_number: "1/\(discs)"))
			let track = list.albumTrack(at: 1, guess: guess, details: details)
			#expect([track.title, track.artists, track.album, track.year, track.track_number, track.disc_number] == ["Two", "Editors; Guest", "Debut", "2007", "2/2", disc])
		}
	}

	@Test func usesPlacesOnTheAlbum() {
		var list = SongList(kind: .album)
		for title in ["One", "Two"] {
			list.add(entry(title))
		}
		#expect(list.numberLabel(at: 1) == "2")
		list.setPlaces([AlbumPlace(appleTrack("One", 5, disc: 2, discs: 2), is_one_disc: false), nil])
		#expect([list.numberLabel(at: 0), list.numberLabel(at: 1)] == ["2-5", "–"])
		let guess = TrackGuess(artist: "A", title: "One")
		let numbers = [0, 1].map { index in
			let track = list.albumTrack(at: index, guess: guess, details: Track())
			return [track.track_number, track.disc_number]
		}
		#expect(numbers == [["5/9", "2/2"], ["", ""]])
		list.setPlaces(nil)
		#expect(list.numberLabel(at: 0) == "1")
		#expect(list.songs[0].place == nil)
	}

	@Test func namesAlbumFolder() {
		let folder = albumFolder(in: URL(fileURLWithPath: "/music"), artist: "AC/DC", album: "...And: More")
		#expect(folder.path == "/music/AC-DC/_..And- More")
	}
}

private func appleTrack(_ title: String, _ number: Int, disc: Int = 1, discs: Int = 1) -> AppleSong {
	AppleSong(artistName: "A", trackName: title, primaryGenreName: nil, trackNumber: number, trackCount: 9, discNumber: disc, discCount: discs)
}

// The last one is a video with sound, which is not an audio stream
private let stream_list = #"[{"acodec": "mp4a.40.5", "vcodec": "none", "asr": 22050, "filesize": 1300000}, {"acodec": "opus", "vcodec": "none", "asr": 48000, "filesize": 1200000}, {"acodec": "mp4a.40.2", "vcodec": "none", "asr": 44100, "filesize": 3500000, "filesize_approx": 1}, {"acodec": "opus", "vcodec": "none", "asr": 48000, "filesize": 3400000}, {"acodec": "none", "vcodec": "none", "asr": null}, {"acodec": "mp4a.40.2", "vcodec": "avc1", "asr": 44100, "filesize": 9000000}]"#

private let age_error = "ERROR: [youtube] V6XJnuFG3UE: Sign in to confirm your age. This video may be inappropriate for some users."

struct AlbumReplyTests {
	@Test func skipsTheAlbumItself() throws {
		let json = """
		{"resultCount": 3, "results": [
			{"wrapperType": "collection", "collectionId": 7, "artistName": "A", "collectionName": "Debut", "trackCount": 2},
			{"wrapperType": "track", "collectionId": 7, "artistName": "A", "trackName": "One", "trackNumber": 1, "trackCount": 2, "discNumber": 1, "discCount": 1},
			{"wrapperType": "track", "collectionId": 7, "artistName": "A", "trackName": "Two", "trackNumber": 2, "trackCount": 2, "discNumber": 1, "discCount": 1}
		]}
		"""
		let songs = try JSONDecoder().decode(AlbumReply.self, from: Data(json.utf8)).songs
		#expect(songs.map(\.trackName) == ["One", "Two"])
		#expect(songs.map(\.trackNumber) == [1, 2])
	}
}

struct AlbumTagsTests {
	@Test func usesNumberOfThePartAndKeepsTheYear() {
		let album = AppleAlbum(name: "Debut", artist: "A", release_date: "", track_number: "", disc_count: 1, part_tracks: ["champions": "2/11"])
		#expect(albumTags(album, title: "Champions") == ["album": "Debut", "album_artist": "A", "track": "2/11", "disc": ""])
	}
}

struct AlbumPlaceTests {
	private func labels(_ titles: [String], _ tracks: [AppleSong], album: String = "Debut") -> [String?]? {
		albumPlaces(of: titles, in: tracks, album: album)?.map { $0?.label }
	}

	@Test func nearestTrackWinsForTheSameTitle() {
		let tracks = [appleTrack("In the Flesh?", 1, discs: 2), appleTrack("Mother", 2, discs: 2), appleTrack("Hey You", 1, disc: 2, discs: 2), appleTrack("In the Flesh", 2, disc: 2, discs: 2)]
		#expect(labels(["In the Flesh?", "Mother", "Hey You", "In the Flesh"], tracks) == ["1-1", "1-2", "2-1", "2-2"])
		#expect(labels(["Mother", "Hey You", "In the Flesh"], tracks) == ["1-2", "2-1", "2-2"])
	}

	@Test func usesEachTrackOnce() {
		#expect(labels(["One", "One", "Two"], [appleTrack("One", 1), appleTrack("Two", 2), appleTrack("One", 3)]) == ["1", "3", "2"])
	}

	@Test func exactTitleWins() {
		#expect(labels(["One (Part 2)", "One (Part 1)"], [appleTrack("One (Part 1)", 1), appleTrack("One (Part 2)", 2)]) == ["2", "1"])
	}

	@Test func leavesOutTheDiscOfBoxSet() {
		let tracks = [appleTrack("Zero", 1, disc: 9, discs: 17), appleTrack("One", 1, disc: 10, discs: 17), appleTrack("Two", 2, disc: 10, discs: 17)]
		let places = albumPlaces(of: ["One", "Two"], in: tracks, album: "Box")
		#expect(places?.map { $0?.disc } == ["1/1", "1/1"])
		#expect(places?.map { $0?.label } == ["1", "2"])
	}

	@Test func followsAppleAndNotTheListOrder() {
		let tracks = [appleTrack("One", 1), appleTrack("Two", 2), appleTrack("Three", 3)]
		#expect(labels(["Three", "One (Remastered 2011)", "Two (feat. B)"], tracks) == ["3", "1", "2"])
	}

	@Test func keepsRecordingsApart() {
		let tracks = [appleTrack("One", 1), appleTrack("Two", 2), appleTrack("One (Live)", 3)]
		#expect(labels(["One (Live)", "Two"], tracks) == ["3", "2"])
		#expect(labels(["Two (Live)", "Two"], tracks) == [nil, "2"])
		#expect(labels(["Two (Live)", "One"], tracks) == [nil, "1"])
		#expect(labels(["One (Live at Wembley)", "Two (Live at Wembley)"], [tracks[0], tracks[1]], album: "Live") == ["1", "2"])
	}

	@Test func otherSpellingTakesItsPositionOnlyInTheSameEdition() {
		let tracks = [appleTrack("One", 1), appleTrack("Two", 2), appleTrack("Three", 3)]
		#expect(labels(["One", "Zwei", "Three"], tracks) == ["1", "2", "3"])
		#expect(labels(["One", "Zwei", "Three", "Bonus"], tracks) == ["1", nil, "3", nil])
		#expect(labels(["Two", "Zwei", "Three"], tracks) == ["2", nil, "3"])
	}

	@Test func findsSongOfDoubleTitle() {
		let tracks = [appleTrack("One / Two", 1), appleTrack("One (Sun Mix)", 2), appleTrack("Three", 3), appleTrack("Four", 4)]
		#expect(labels(["One", "One (Sun Mix)", "Three"], tracks) == ["1", "2", "3"])
		#expect(labels(["Two", "Three"], tracks) == ["1", "3"])
		#expect(labels(["Three / Five", "Four"], tracks) == ["3", "4"])
		#expect(labels(["Two (Live)", "Three"], tracks) == [nil, "3"])
		#expect(labels(["Four / One", "Four"], tracks) == ["1", "4"])
		#expect(labels(["Bonus", "One / Two"], [appleTrack("One", 1), appleTrack("Two", 2), appleTrack("Three", 3)]) == [nil, "1"])
	}

	@Test func refusesAnotherAlbum() {
		let tracks = [appleTrack("One", 1), appleTrack("Two", 2), appleTrack("Three", 3)]
		#expect(labels(["One", "B", "C"], tracks) == nil)
		#expect(labels(["One", "B"], tracks) == ["1", nil])
		#expect(labels([], tracks) == nil)
	}
}

@MainActor
private final class FakeApple {
	var tracks = [appleTrack("Three", 1, disc: 2, discs: 2), appleTrack("One", 1, discs: 2), appleTrack("Two", 2, discs: 2)]
	var fails = false
	var requested: [Int] = []
	var covers = 0
	var failing_covers = 0
	var search_fails = false
	var artist: String?
	var onSearch: () -> Void = {}
	var trashed: [String] = []
	var trash_fails = false

	func find(_ id: Int) throws -> [AppleSong] {
		requested.append(id)
		if fails {
			throw ShellError(message: "offline")
		}
		return tracks
	}
}

@MainActor
private final class FakeYtDlp {
	var titles = ["One", "Two", "Three"]
	var list_id = "PLabc"
	var site_album = "Debut"
	var refusals: [String: Int] = [:]
	var broken: Set<String> = []
	var error_line = ""
	var restricted: Set<String> = []
	var opens_pages = true
	var list_exit_code: Int32 = 0
	var chapters = "NA"
	var has_song_details = true
	var is_corrupt = false
	var download_arguments: [String] = []
	var downloads: [String] = []
	var looked_up: [String] = []
	var stages: [LookupStage?] = []
	var onDownload: () -> Void = {}
	weak var model: Model?

	func run(_ arguments: [String], onLine: (String) -> Void) async throws -> Int32 {
		stages.append(model?.lookup_stage)
		let title = arguments.last!.components(separatedBy: "/").last!
		if arguments.contains("--flat-playlist") {
			for title in titles {
				onLine(#"[song] {"url": "https://a.example/\#(title)", "title": "\#(title)", "uploader": "EDITORS", "playlist_title": "Album - Debut", "playlist_id": "\#(list_id)"}"#)
			}
			return list_exit_code
		}
		let all_fields = ["[track] \(title)", "[artists] [\"Editors\", \"Guest\"]", "[video_title] \(title)", "[uploader] EDITORS", "[album] \(site_album)", "[genre] Rock", "[year] 2007", "[chapters] \(chapters)", "[duration] 200", "[formats] \(stream_list)"]
		let fields = all_fields.filter { has_song_details || !$0.hasPrefix("[track]") && !$0.hasPrefix("[artists]") }
		if arguments.contains("--skip-download") {
			looked_up.append(title)
			if restricted.contains(title) {
				onLine(age_error)
				return 1
			}
			if opens_pages {
				fields.forEach(onLine)
			} else {
				onLine(error_line)
			}
			return opens_pages ? 0 : 1
		}
		downloads.append(title)
		download_arguments = arguments
		onDownload()
		if refusals[title, default: 0] > 0 {
			refusals[title]! -= 1
			onLine("ERROR: HTTP Error 403: Forbidden")
			return 1
		}
		if broken.contains(title) {
			onLine(error_line)
			onLine("Deleting original file")
			return 1
		}
		let folder = arguments[arguments.firstIndex(of: "-P")! + 1]
		try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
		try await runFfmpeg(["-f", "lavfi", "-i", "sine=d=3", "\(folder)/audio.mp3"])
		if is_corrupt {
			try Data("no sound".utf8).write(to: URL(fileURLWithPath: "\(folder)/audio.mp3"))
		}
		fields.forEach(onLine)
		onLine("[progress]  50.0%")
		onLine("[file] \(folder)/audio.mp3")
		return 0
	}
}

@MainActor
struct ListDownloadTests {
	private let fake = FakeYtDlp()
	private let apple = FakeApple()
	private let lock = WriteLock()
	private let model: Model
	private let folder: URL

	init() async throws {
		folder = try makeFolder()
		let picture = folder.appendingPathComponent("green.jpg")
		try await runFfmpeg(["-f", "lavfi", "-i", "color=green:s=80x80", "-frames:v", "1", "-update", "1", picture.path])
		let album = AppleAlbum(name: "Debut", artist: "Editors", release_date: "2007", track_number: "7/9", disc_count: 1, disc_number: "1/1", cover_url: folder)
		model = Model(
			genres: GenreList(defaults: nil),
			lock: lock,
			cache: AppleCache(folder: folder.appendingPathComponent("cache")),
			retry_waits: [.zero, .zero],
			run_ytdlp: { [fake] in try await fake.run($0, onLine: $1) },
			find_match: { [apple] _, artist in
				apple.onSearch()
				if apple.search_fails {
					throw ShellError(message: "offline")
				}
				return AppleMatch(artist: apple.artist ?? artist, genre: "Alternative", albums: [album])
			},
			find_tracks: { [apple] in try apple.find($0) },
			fetch_cover: { [apple] _ in
				apple.covers += 1
				if apple.failing_covers > 0 {
					apple.failing_covers -= 1
					throw ShellError(message: "offline")
				}
				return try Data(contentsOf: picture)
			},
			trash: { [apple] file in
				if apple.trash_fails {
					throw ShellError(message: "No Trash")
				}
				apple.trashed.append(file.lastPathComponent)
				try FileManager.default.removeItem(at: file)
			}
		)
		fake.model = model
	}

	private func lookUp(_ address: String) async {
		model.url = address
		await model.lookUp()
	}

	private func download() async {
		await model.download(to: folder, format: .mp3, remove_non_music: false)
	}

	private func files(_ path: String = "") throws -> [String] {
		try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(path).path).filter { $0.hasSuffix(".mp3") }.sorted()
	}

	@Test func looksUpAlbumInStagesAndOpensOneSong() async {
		fake.list_id = album_id
		var search_stage: LookupStage?
		var early_details: [String] = []
		apple.onSearch = { [model] in
			search_stage = model.lookup_stage
			early_details = [model.track.title, model.track.album, model.track.year]
		}
		await lookUp(album_url)
		#expect(fake.stages == [.list, .song])
		#expect(search_stage == .details)
		#expect(early_details == ["One (feat. Guest)", "Debut", "2007"])
		#expect(fake.looked_up == ["One"])
		#expect(model.lookup_stage == nil)
		#expect(model.list?.songs.map(\.artist) == ["Editors", "Editors", "Editors"])
		#expect([model.track.album, model.track.album_artist, model.track.year, model.track.genre] == ["Debut", "Editors", "2007", "Alternative"])
		#expect(model.can_download)
	}

	@Test func opensTheFirstAvailableSongOfAnAlbum() async {
		fake.list_id = album_id
		fake.titles = ["[Private video]", "Two"]
		await lookUp(album_url)
		#expect(fake.looked_up == ["Two"])
	}

	@Test(arguments: [(Int32(0), "1/3"), (1, "1")])
	func saysWhenTheListIsIncomplete(exit_code: Int32, track_number: String) async throws {
		fake.list_id = album_id
		fake.list_exit_code = exit_code
		await lookUp(album_url)
		#expect(model.status.contains("missing") == (exit_code != 0))
		let guess = TrackGuess(artist: "A", title: "One")
		#expect(model.list?.albumTrack(at: 0, guess: guess, details: Track()).track_number == track_number)
	}

	@Test func albumWithoutAppleAlbumCanStillDownload() async {
		fake.list_id = album_id
		await lookUp(album_url)
		await model.useListAlbum(nil)
		#expect([model.track.album, model.track.album_artist] == ["Debut", "Editors"])
		#expect(model.track.apple_album == nil)
		#expect(model.can_download)
	}

	@Test func opensNoSongOfPlaylistBeforeTheDownload() async {
		await lookUp(playlist_url)
		#expect(fake.looked_up.isEmpty)
		#expect(model.list?.songs.count == 3)
		#expect(model.can_download)
	}

	@Test func albumStillWorksWhenItsFirstSongDoesNotOpen() async {
		fake.list_id = album_id
		fake.opens_pages = false
		await lookUp(album_url)
		#expect([model.track.album, model.track.album_artist] == ["Debut", "EDITORS"])
		#expect(model.can_download)
		#expect(model.status == "Found \"Debut\", 3 songs. Some details did not load, see log")
		model.track.album = " "
		#expect(!model.can_download)
	}

	@Test func albumSwitchRetriesFailedDetails() async {
		fake.list_id = album_id
		fake.opens_pages = false
		await lookUp(album_url)
		await model.setListKind(.playlist)
		await model.setListKind(.album)
		#expect(model.status == "Found \"Debut\". Some details did not load, see log")
		fake.opens_pages = true
		await model.setListKind(.album)
		#expect(fake.looked_up == ["One", "One", "One"])
		#expect(model.track.genre == "Alternative")
		#expect(model.status == "Found \"Debut\"")
	}

	@Test func albumRetryKeepsTypedDetails() async {
		fake.list_id = album_id
		fake.opens_pages = false
		await lookUp(album_url)
		model.track.album = "Mine"
		model.track.genre = "Jazz"
		await model.setListKind(.album)
		fake.opens_pages = true
		await model.setListKind(.album)
		#expect([model.track.album, model.track.genre, model.track.album_artist, model.track.year] == ["Mine", "Jazz", "Editors", "2007"])
	}

	@Test func albumSwitchRetriesFailedAppleSearch() async {
		fake.list_id = album_id
		apple.search_fails = true
		await lookUp(album_url)
		#expect(model.track.apple_album == nil)
		#expect(model.status == "Found \"Debut\", 3 songs. Some details did not load, see log")
		apple.search_fails = false
		await model.setListKind(.album)
		#expect(model.track.apple_album?.name == "Debut")
		#expect(model.track.genre == "Alternative")
		#expect(model.status == "Found \"Debut\"")
	}

	@Test func albumSwitchRetriesFailedTrackNumbers() async {
		fake.list_id = album_id
		apple.fails = true
		let model = numberedAlbumModel()
		await model.lookUp()
		#expect(model.status.hasSuffix("Some details did not load, see log"))
		apple.fails = false
		await model.setListKind(.album)
		#expect(model.list?.has_places == true)
	}

	@Test func playlistDownloadSaysWhenAppleFails() async {
		await lookUp(playlist_url)
		apple.search_fails = true
		await download()
		#expect(model.status == "Saved 3 of 3 songs. Some details did not load, see log")
	}

	@Test func lookUpSaysWhenAppleFails() async {
		apple.search_fails = true
		await lookUp("https://a.example/One")
		#expect(model.status == "Found \"Editors - One (feat. Guest)\". Some details did not load, see log")
	}

	@Test func singleSongSaysWhenItsCoverFails() async {
		await lookUp("https://a.example/One")
		apple.failing_covers = 1
		await download()
		#expect(model.status == "Saved Editors - One (feat. Guest).mp3, no album cover")
		await replace()
		#expect(model.status == "Replaced Editors - One (feat. Guest).mp3")
	}

	private func replace() async {
		await model.download(to: folder, format: .mp3, remove_non_music: false, replaces_file: true)
	}

	@Test func singleSongIsSavedOnceAndReplacedWhenAsked() async throws {
		let name = "Editors - One (feat. Guest).mp3"
		await lookUp("https://a.example/One")
		await download()
		#expect(model.existing_file == nil)
		await download()
		#expect(fake.downloads == ["One"])
		#expect(model.existing_file != nil)
		#expect(model.status == "Already saved: \(name)")
		#expect(model.saved_file?.lastPathComponent == name)

		var replaced: [String] = []
		model.file_replaced = { old_file, new_file in replaced = [old_file.lastPathComponent, new_file.lastPathComponent] }
		model.track.album = "Other"
		#expect(model.existing_file != nil)
		await replace()
		#expect(apple.trashed == [name])
		#expect(replaced == [name, name])
		#expect(try files() == [name])
		#expect(model.saved_file?.lastPathComponent == name)
		#expect(model.existing_file == nil)
		let file = try #require(model.saved_file)
		#expect(try await readAudioInfo(file).tags["album"] == "Other")
	}

	@Test(arguments: ["cover", "trash", "audio"])
	func failedReplaceOfSingleSongKeepsTheOldFile(problem: String) async throws {
		await lookUp("https://a.example/One")
		await download()
		await download()
		let old_files = try contents()
		apple.failing_covers = problem == "cover" ? 1 : 0
		apple.trash_fails = problem == "trash"
		fake.is_corrupt = problem == "audio"
		await replace()
		#expect(try contents() == old_files)
		#expect(apple.trashed.isEmpty)
		#expect(model.existing_file != nil)
	}

	@Test func singleSongChecksTheTypeOfTheDownload() async throws {
		await lookUp("https://a.example/One")
		await download()
		await model.download(to: folder, format: .m4a, remove_non_music: false)
		#expect(fake.downloads == ["One", "One"])
		#expect(model.existing_file != nil)
		#expect(model.progress == nil)
		#expect(try files() == ["Editors - One (feat. Guest).mp3"])
	}

	@Test(arguments: ["title", "artist", "split", "url", "folder"])
	func changedSongIsNotAlreadySaved(change: String) async {
		await lookUp("https://a.example/One")
		model.existing_file = folder
		switch change {
		case "title": model.track.title = "Other"
		case "artist": model.track.artist = "Other"
		case "split": model.track.split_parts = true
		case "url": model.url = "https://a.example/Two"
		default: model.checkSkippedAgain()
		}
		#expect(model.existing_file == nil)
	}

	@Test func findsSavedSingleSongBeforeTheDownload() async throws {
		await lookUp("https://a.example/One")
		model.checkSaved(in: folder, format: .mp3)
		#expect(model.existing_file == nil)
		await download()
		model.checkSaved(in: folder, format: .mp3)
		let file = try #require(model.existing_file)
		#expect(file.lastPathComponent == "Editors - One (feat. Guest).mp3")

		model.followFile(file, to: file)
		#expect(model.existing_file == file)
		model.followFile(file, to: folder.appendingPathComponent("other.mp3"))
		#expect(model.existing_file == nil)
	}

	@Test func comparesBothFilesBeforeTheDownload() async throws {
		let file = folder.appendingPathComponent("Editors - One (feat. Guest).mp3")
		try await runFfmpeg(["-f", "lavfi", "-i", "sine=d=1:r=48000", file.path])
		let date = Date(timeIntervalSince1970: 1_000_000_000)
		try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
		let old_size = fileSize(Int64(try Data(contentsOf: file).count))
		func day(_ date: Date) -> String {
			date.formatted(date: .abbreviated, time: .omitted)
		}
		await lookUp("https://a.example/One")
		let lines = await model.replaceQuestion(for: file, format: .mp3).components(separatedBy: "\n")
		#expect(Array(lines[0...2]) == ["Current", file.lastPathComponent, "\(day(date)) · \(old_size) · 48 kHz"])
		#expect(Array(lines[4...6]) == ["New", file.lastPathComponent, "\(day(.now)) · about \(fileSize(6_500_000)) · 48 kHz"])
		#expect(fake.downloads.isEmpty)

		model.track.streams = []
		let unknown = await model.replaceQuestion(for: file, format: .mp3).components(separatedBy: "\n")
		#expect(unknown[6] == day(.now))
	}

	@Test func expectsTheStreamThatYtDlpDownloads() {
		let streams = decodeStreams(stream_list)
		func expected(_ format: AudioFormat, _ streams: [AudioStream]) -> [Double?] {
			let stream = format.stream(in: streams)
			return [stream?.asr, stream.flatMap { format.expectedSize(of: $0, duration: 200) }.map { Double($0) }]
		}
		#expect(streams.count == 4)
		#expect(expected(.opus, streams) == [48000, 3_400_000])
		#expect(expected(.m4a, streams) == [44100, 3_500_000])
		#expect(expected(.mp3, streams) == [48000, 6_500_000])
		#expect(expected(.m4a, streams.filter { $0.acodec == "opus" }) == [48000, 3_400_000])
		#expect(expected(.mp3, decodeStreams(#"[{"acodec": "mp3", "vcodec": "none", "asr": 44100, "filesize_approx": 5000000.5}]"#)) == [44100, 5_000_000])
		#expect(AudioFormat.mp3.expectedSize(of: streams[0], duration: 0) == nil)
		#expect(decodeStreams("NA").isEmpty)
	}

	@Test func keepsTheFoundFileOfAnotherType() async {
		await lookUp("https://a.example/One")
		await download()
		await model.download(to: folder, format: .m4a, remove_non_music: false)
		model.checkSaved(in: folder, format: .m4a)
		#expect(model.existing_file?.pathExtension == "mp3")
	}

	@Test(arguments: [album_url, playlist_url])
	func marksSavedSongsOfListBeforeTheDownload(address: String) async throws {
		fake.list_id = address == album_url ? album_id : "PLabc"
		await lookUp(address)
		await download()
		model.checkSaved(in: folder, format: .mp3)
		#expect(model.list?.songs.map(\.state) == [.saved, .saved, .saved])
		let path = address == album_url ? "Editors/Debut/" : ""
		try FileManager.default.removeItem(at: folder.appendingPathComponent("\(path)Editors - Two (feat. Guest).mp3"))
		await model.lookUp()
		model.checkSaved(in: folder, format: .m4a)
		#expect(model.list?.waiting.count == 3)
		model.checkSaved(in: folder, format: .mp3)
		#expect(model.list?.songs.map(\.state) == [.skipped, .waiting, .skipped])
		fake.downloads = []
		await download()
		#expect(fake.downloads == ["Two"])
		#expect(model.status == "Saved 1 of 1 songs")
	}

	@Test func savedCheckKeepsSongsApartByTheOtherNames() async throws {
		fake.titles = ["One (feat. Guest)", "One"]
		try Data().write(to: folder.appendingPathComponent("Editors - One.mp3"))
		await lookUp(playlist_url)
		model.checkSaved(in: folder, format: .mp3)
		#expect(model.list?.songs.map(\.state) == [.waiting, .skipped])
		model.list?.songs[1].state = .failed("x")
		model.checkSaved(in: folder, format: .mp3)
		#expect(model.list?.songs[1].state == .failed("x"))
	}

	@Test func savedCheckWaitsForTheDownload() async {
		await lookUp(playlist_url)
		fake.onDownload = { [model, folder] in model.checkSaved(in: folder, format: .mp3) }
		await download()
		#expect(model.list?.songs.map(\.state) == [.saved, .saved, .saved])
		#expect(fake.downloads.count == 3)
		await model.lookUp()
		model.busy = true
		model.checkSaved(in: folder, format: .mp3)
		#expect(model.list?.waiting.count == 3)
		model.busy = false
	}

	@Test func splitSongIgnoresTheFileOfTheWholeSong() async throws {
		await lookUp("https://a.example/One")
		await download()
		model.track.setSplit(true)
		model.track.parts = [Part(start_text: "0:00", title: "A", artist: "X"), Part(start_text: "0:01", title: "B", artist: "X")]
		await download()
		#expect(try files() == ["Editors - One (feat. Guest).mp3", "X - A.mp3", "X - B.mp3"])
	}

	@Test func stopStaysAfterTheWaitForApple() async {
		let model = Model(
			genres: GenreList(defaults: nil),
			limit: AppleLimit(SearchLimit(count: 1, window: .milliseconds(200))),
			run_ytdlp: { [fake] in try await fake.run($0, onLine: $1) },
			find_match: { _, _ in nil }
		)
		var could_stop: [Bool] = []
		fake.onDownload = { could_stop.append(model.can_stop) }
		model.url = playlist_url
		await model.lookUp()
		await model.download(to: folder, format: .mp3, remove_non_music: false)
		#expect(could_stop == [true, true, true])
	}

	@Test func albumFolderUsesTheAlbumArtist() async throws {
		fake.list_id = album_id
		await lookUp(album_url)
		model.track.album_artist = "Various Artists"
		model.list?.songs[1].artist = "Other"
		await download()
		#expect(try files("Various Artists/Debut") == ["Editors - One (feat. Guest).mp3", "Editors - Three (feat. Guest).mp3", "Other - Two.mp3"])
	}

	@Test func albumSongsWithoutDetailsUseTheListNames() async throws {
		fake.list_id = album_id
		await lookUp(album_url)
		fake.has_song_details = false
		await download()
		#expect(try files("Editors/Debut") == ["Editors - One.mp3", "Editors - Three.mp3", "Editors - Two.mp3"])
	}

	@Test func typedNamesStayWhenAppleHasOthers() async throws {
		fake.titles = ["One"]
		fake.has_song_details = false
		apple.artist = "Somebody"
		await lookUp(playlist_url)
		model.list?.songs[0].artist = "Mine"
		await download()
		#expect(try files() == ["Mine - One.mp3"])
	}

	@Test func listDownloadUsesTheOptions() async {
		fake.titles = ["One"]
		await lookUp(playlist_url)
		await model.download(to: folder, format: .m4a, remove_non_music: true)
		#expect(fake.download_arguments.contains { $0.hasPrefix("aac>m4a") })
		#expect(fake.download_arguments.contains("--sponsorblock-remove"))
	}

	@Test(arguments: [(1, 2), (9, 3)])
	func failedAlbumCoverIsTriedAgain(failures: Int, requests: Int) async throws {
		fake.list_id = album_id
		apple.failing_covers = failures
		await lookUp(album_url)
		await download()
		#expect(try files("Editors/Debut").count == 3)
		#expect(apple.covers == requests)
		#expect(model.status == "Saved 3 of 3 songs, no album cover for \(min(failures, 3))")

		apple.failing_covers = 0
		model.list?.songs[0].state = .waiting
		await download()
		#expect(model.status == "Saved 1 of 1 songs")
	}

	@Test func savesAlbumWithSharedDetails() async throws {
		fake.list_id = album_id
		await lookUp(album_url)
		model.list?.songs[0].include = false
		model.list?.songs[2].title = "Mine"
		await download()
		#expect(try files("Editors/Debut") == ["Editors - Mine.mp3", "Editors - Two (feat. Guest).mp3"])
		let info = try await readAudioInfo(folder.appendingPathComponent("Editors/Debut/Editors - Two (feat. Guest).mp3"))
		let tags = info.tags
		#expect(info.cover_size == CGSize(width: 80, height: 80))
		#expect(apple.covers == 1)
		#expect(["album", "album_artist", "date", "genre", "track", "disc"].map { tags[$0] } == ["Debut", "Editors", "2007", "Alternative", "2/3", "1/1"])
		#expect(model.status == "Saved 2 of 2 songs")
		#expect(!model.can_download)
		await model.setListKind(.playlist)
		#expect(model.list?.songs.allSatisfy { $0.saved?.album_choices.isEmpty != false } == true)
	}

	@Test func savesChaptersAsTracks() async throws {
		fake.chapters = #"[{"start_time": 0, "end_time": 1, "title": "1. Intro"}, {"start_time": 1, "end_time": 3, "title": "2. Song"}]"#
		await lookUp("https://a.example/One")
		#expect(model.track.chapter_count == 2)
		#expect(!model.track.split_parts)
		model.track.setSplit(true)
		await download()
		#expect(try files() == ["Editors - Intro.mp3", "Editors - Song.mp3"])
		let info = try await readAudioInfo(folder.appendingPathComponent("Editors - Song.mp3"))
		#expect(["title", "album", "track"].map { info.tags[$0] } == ["Song", "Debut", "2/2"])
		#expect(info.cover_size == CGSize(width: 80, height: 80))
		#expect(abs(info.duration - 2) < 0.2)
		#expect(model.status == "Saved 2 of 2 tracks")
	}

	private func edition(_ name: String, id: Int?) -> AppleAlbum {
		AppleAlbum(name: name, artist: "Editors", release_date: "2007", track_number: "", disc_count: 2, collection_id: id)
	}

	private func numberedAlbumModel() -> Model {
		let album = edition("Debut", id: 7)
		let model = Model(
			genres: GenreList(defaults: nil),
			run_ytdlp: { [fake] in try await fake.run($0, onLine: $1) },
			find_match: { _, artist in AppleMatch(artist: artist, genre: nil, albums: [album]) },
			find_tracks: { [apple] in try apple.find($0) }
		)
		model.url = album_url
		return model
	}

	@Test func numbersAlbumWithOneRequest() async throws {
		fake.list_id = album_id
		await lookUp(album_url)
		#expect(apple.requested.isEmpty)

		await model.useListAlbum(edition("Debut", id: 7))
		#expect(model.list?.songs.map { $0.place?.label } == ["1-1", "1-2", "2-1"])
		await download()
		#expect(apple.requested == [7])
		let tags = try await readAudioInfo(folder.appendingPathComponent("Editors/Debut/Editors - Three (feat. Guest).mp3")).tags
		#expect(["track", "disc"].map { tags[$0] } == ["1/9", "2/2"])

		await model.useListAlbum(edition("Other", id: nil))
		#expect(model.list?.has_places == false)
		await model.useListAlbum(edition("Debut", id: 7))
		#expect(model.list?.has_places == true)
		#expect(apple.requested == [7])
	}

	@Test func numbersFollowTheListWithoutAppleTracks() async {
		fake.list_id = album_id
		await lookUp(album_url)
		await model.useListAlbum(edition("Debut", id: 7))
		apple.fails = true
		await model.useListAlbum(edition("Deluxe", id: 8))
		#expect(model.list?.has_places == false)
		#expect(!model.busy && model.can_download)
		#expect(model.status == "Track numbers follow the list. Some details did not load, see log")
		apple.fails = false
		await model.setListKind(.album)
		#expect(model.track.album == "Deluxe")
		#expect(model.list?.has_places == true)
		apple.tracks = [appleTrack("X", 1)]
		await model.useListAlbum(edition("Deluxe 2", id: 9))
		#expect(model.list?.has_places == false)
		#expect(model.status == "Track numbers follow the list")
	}

	@Test func lookUpNumbersTheAlbum() async {
		fake.list_id = album_id
		let model = numberedAlbumModel()
		await model.lookUp()
		#expect(apple.requested == [7])
		#expect(model.list?.songs.map { $0.place?.label } == ["1-1", "1-2", "2-1"])
	}

	@Test func savesPlaylistSongsWithTheirOwnDetails() async throws {
		await lookUp(playlist_url)
		model.list?.songs[1].artist = "Mine"
		await download()
		#expect(try files() == ["Editors - One (feat. Guest).mp3", "Editors - Three (feat. Guest).mp3", "Mine - Two.mp3"])
		let tags = try await readAudioInfo(folder.appendingPathComponent("Editors - One (feat. Guest).mp3")).tags
		#expect(["album", "track"].map { tags[$0] } == ["Debut", "7/9"])
		#expect(try await readAudioInfo(folder.appendingPathComponent("Mine - Two.mp3")).cover_size == CGSize(width: 80, height: 80))
		#expect(model.list?.songs.map(\.album) == ["Debut", "Debut", "Debut"])
	}

	private func savedPlaylist() async throws -> (ListSong, URL) {
		fake.titles = ["One"]
		await lookUp(playlist_url)
		await download()
		let song = try #require(model.list?.songs.first)
		return (song, try #require(song.saved?.file))
	}

	private var live_album: AppleAlbum {
		AppleAlbum(name: "Live", artist: "Band", release_date: "2011", track_number: "4/8", disc_count: 2, disc_number: "2/2", cover_url: folder)
	}

	@Test func changesTheAlbumOfSavedSong() async throws {
		let (song, file) = try await savedPlaylist()
		#expect(song.saved?.album_choices.map(\.name) == ["Debut"])
		#expect(song.saved?.apple_album?.name == "Debut")
		var changed: [URL] = []
		model.file_changed = { old_file, new_file in changed += [old_file, new_file] }

		await model.useAlbum(live_album, for: song.id)
		var info = try await readAudioInfo(file)
		let keys = ["title", "artist", "genre", "album", "album_artist", "date", "track", "disc"]
		#expect(keys.map { info.tags[$0] } == ["One (feat. Guest)", "Editors", "Alternative", "Live", "Band", "2011", "4/8", "2/2"])
		#expect(info.cover_size == CGSize(width: 80, height: 80))
		#expect(model.list?.songs[0].album == "Live")
		#expect(model.list?.songs[0].saved?.apple_album == live_album)
		#expect(changed == [file, file])
		#expect(!lock.is_held && !model.busy)

		await model.useAlbum(nil, for: song.id)
		info = try await readAudioInfo(file)
		#expect(keys.map { info.tags[$0] } == ["One (feat. Guest)", "Editors", "Alternative", nil, nil, "2011", nil, nil])
		#expect(info.has_cover)
		#expect(model.list?.songs[0].needs_album_choice == true)
	}

	@Test func changesNoAlbumWhileAnotherTabWrites() async throws {
		let (song, file) = try await savedPlaylist()
		lock.is_held = true
		await model.useAlbum(live_album, for: song.id)
		#expect(try await readAudioInfo(file).tags["album"] == "Debut")
		#expect(lock.is_held)
	}

	@Test func changesNoAlbumDuringAnotherTask() async throws {
		let (song, file) = try await savedPlaylist()
		model.busy = true
		await model.useAlbum(live_album, for: song.id)
		#expect(try await readAudioInfo(file).tags["album"] == "Debut")
	}

	@Test func holdsTheLockDuringTheChange() async throws {
		let (song, _) = try await savedPlaylist()
		var was_held = false
		model.file_changed = { [lock] _, _ in was_held = lock.is_held }
		await model.useAlbum(live_album, for: song.id)
		#expect(was_held)
	}

	@Test func failedChangeKeepsTheOldAlbum() async throws {
		let (song, file) = try await savedPlaylist()
		try FileManager.default.removeItem(at: file)
		await model.useAlbum(live_album, for: song.id)
		#expect(model.list?.songs[0].album == "Debut")
		#expect(model.list?.songs[0].state == .saved)
		#expect(!lock.is_held && !model.busy)
	}

	@Test func followsConvertedSongOfTheList() async throws {
		let (_, file) = try await savedPlaylist()
		let new_file = folder.appendingPathComponent("new.m4a")
		model.followFile(folder.appendingPathComponent("other.mp3"), to: new_file)
		#expect(model.list?.songs[0].saved?.file == file)
		model.followFile(file, to: new_file)
		#expect(model.list?.songs[0].saved?.file == new_file)
	}

	@Test func countsSongsThatNeedAnAlbum() async {
		let album = AppleAlbum(name: "Hits", artist: "Various", release_date: "2011", track_number: "1", disc_count: 1, is_same_recording: false)
		fake.site_album = "NA"
		let model = Model(
			genres: GenreList(defaults: nil),
			run_ytdlp: { [fake] in try await fake.run($0, onLine: $1) },
			find_match: { title, artist in AppleMatch(artist: artist, genre: nil, albums: title.hasPrefix("One") ? [album] : []) }
		)
		model.url = playlist_url
		await model.lookUp()
		await model.download(to: folder, format: .mp3, remove_non_music: false)
		#expect(model.list?.songs.map(\.needs_album_choice) == [true, false, false])
		#expect(model.status == "Saved 3 of 3 songs, choose an album for 1")
	}

	@Test func retriesRefusedSongAndContinuesAfterFailure() async throws {
		fake.refusals = ["One": 2, "Two": 3]
		await lookUp(playlist_url)
		await download()
		#expect(fake.downloads == ["One", "One", "One", "Two", "Two", "Two", "Three"])
		#expect(model.list?.songs.map(\.state) == [.saved, .failed("Refused (403)"), .saved])
		#expect(model.status == "Saved 2 of 3 songs")
		#expect(model.list?.has_only_failed == true)

		fake.downloads = []
		await download()
		#expect(fake.downloads == ["Two"])
		#expect(try files().count == 3)
	}

	@Test func stopFinishesTheCurrentSong() async throws {
		await lookUp(playlist_url)
		fake.onDownload = { [model] in
			#expect(model.can_stop)
			model.stop()
			#expect(model.status == "Stopping after this song…")
		}
		await download()
		#expect(fake.downloads == ["One"])
		#expect(model.list?.songs.map(\.state) == [.saved, .waiting, .waiting])
		#expect(model.status == "Saved 1 of 3 songs, stopped")
		#expect(!model.can_stop)

		fake.onDownload = {}
		await download()
		#expect(fake.downloads == ["One", "Two", "Three"])
	}

	@Test func retriesOnlyRefusedSongs() async {
		fake.broken = ["One"]
		await lookUp(playlist_url)
		await download()
		#expect(fake.downloads == ["One", "Two", "Three"])
		#expect(model.list?.songs[0].state == .failed("yt-dlp failed, see log"))
	}

	@Test func failedSongShowsTheErrorOfYtDlp() async {
		fake.broken = ["Two"]
		fake.error_line = "ERROR: [youtube] dQw4w9WgXcQ: Video unavailable"
		await lookUp(playlist_url)
		await download()
		#expect(model.list?.songs.map(\.state) == [.saved, .failed("Video unavailable"), .saved])
	}

	@Test func fillsInOnlyTheMissingSongs() async throws {
		fake.list_id = album_id
		await lookUp(album_url)
		await download()
		let all_files = try files("Editors/Debut")
		try FileManager.default.removeItem(at: folder.appendingPathComponent("Editors/Debut/Editors - Two (feat. Guest).mp3"))
		fake.downloads = []

		await model.lookUp()
		await download()
		#expect(fake.downloads == ["Two"])
		#expect(try files("Editors/Debut") == all_files)
		#expect(model.list?.songs.map(\.state) == [.skipped, .saved, .skipped])
		#expect(model.status == "Saved 1 of 3 songs, 2 already in the folder")
		#expect(model.list?.waiting.isEmpty == true)
		#expect(!model.can_download)

		await model.setListKind(.playlist)
		#expect(model.list?.songs.map(\.state) == [.waiting, .saved, .waiting])
	}

	@Test func anotherAlbumChecksSkippedSongsAgain() async {
		fake.list_id = album_id
		await lookUp(album_url)
		await download()
		await model.lookUp()
		await download()
		#expect(model.list?.waiting.isEmpty == true)
		await model.useListAlbum(edition("Other", id: nil))
		#expect(model.list?.waiting.count == 3)
	}

	@Test(arguments: [true, false])
	func typedFolderNameChecksSkippedSongsAgain(is_album: Bool) async {
		fake.list_id = album_id
		await lookUp(album_url)
		await download()
		await model.lookUp()
		await download()
		model.track.genre = "Jazz"
		#expect(!model.can_download)
		if is_album {
			model.track.album = "Other"
		} else {
			model.track.album_artist = "Other"
		}
		#expect(model.can_download)
	}

	@Test func replacesExistingSongsWhenAsked() async throws {
		fake.list_id = album_id
		fake.titles = ["One", "Two"]
		await lookUp(album_url)
		await download()
		let old_files = try files("Editors/Debut")
		await model.lookUp()
		await download()
		#expect(model.list?.waiting.isEmpty == true)

		var changed: [String] = []
		model.file_replaced = { old_file, new_file in changed += [old_file.lastPathComponent, new_file.lastPathComponent] }
		model.list?.replaces_files = true
		#expect(model.can_download)
		model.track.genre = "Jazz"
		await download()
		#expect(apple.trashed == ["Editors - One (feat. Guest).mp3", "Editors - Two (feat. Guest).mp3"])
		#expect(try files("Editors/Debut") == old_files)
		#expect(changed == old_files.flatMap { [$0, $0] })
		let file = try #require(model.list?.songs[0].saved?.file)
		#expect(file.lastPathComponent == "Editors - One (feat. Guest).mp3")
		#expect(try await readAudioInfo(file).tags["genre"] == "Jazz")
		#expect(model.status == "Saved 2 of 2 songs")
	}

	@Test(arguments: [true, false])
	func failedReplaceKeepsTheOldFile(is_locked: Bool) async throws {
		fake.titles = ["One"]
		await lookUp(playlist_url)
		await download()
		let old_files = try files()
		await model.lookUp()
		model.list?.replaces_files = true
		apple.trash_fails = !is_locked
		lock.is_held = is_locked
		await download()
		#expect(try files() == old_files)
		#expect(apple.trashed.isEmpty)
		#expect(model.list?.songs[0].saved == nil)
		#expect(model.status == "Saved 0 of 1 songs")
	}

	private func savedOnce(_ address: String) async throws -> [String: Data] {
		fake.titles = ["One"]
		await lookUp(address)
		await download()
		await model.lookUp()
		model.list?.replaces_files = true
		return try contents(address == album_url ? "Editors/Debut" : "")
	}

	private func contents(_ path: String = "") throws -> [String: Data] {
		try Dictionary(uniqueKeysWithValues: files(path).map { ($0, try Data(contentsOf: folder.appendingPathComponent("\(path)/\($0)"))) })
	}

	@Test func corruptDownloadKeepsTheOldFile() async throws {
		let old_files = try await savedOnce(playlist_url)
		fake.is_corrupt = true
		await download()
		#expect(try contents() == old_files)
		#expect(apple.trashed.isEmpty)
		#expect(model.status == "Saved 0 of 1 songs")
	}

	@Test func failedSearchKeepsTheOldFile() async throws {
		let old_files = try await savedOnce(playlist_url)
		try FileManager.default.removeItem(at: folder.appendingPathComponent("cache"))
		apple.search_fails = true
		await download()
		#expect(try contents() == old_files)
		#expect(apple.trashed.isEmpty)
		#expect(model.list?.songs[0].state == .failed("Not replaced, because some details did not load"))
		#expect(model.status == "Saved 0 of 1 songs. Some details did not load, see log")
	}

	@Test(arguments: [playlist_url, album_url])
	func failedCoverKeepsTheOldFile(address: String) async throws {
		fake.list_id = address == album_url ? album_id : "PLabc"
		let old_files = try await savedOnce(address)
		apple.failing_covers = 1
		await download()
		#expect(try contents(address == album_url ? "Editors/Debut" : "") == old_files)
		#expect(apple.trashed.isEmpty)
	}

	@Test func albumWithoutDetailsKeepsTheOldFile() async throws {
		fake.list_id = album_id
		let old_files = try await savedOnce(album_url)
		model.list?.has_details = false
		await download()
		#expect(try contents("Editors/Debut") == old_files)
		#expect(apple.trashed.isEmpty)
	}

	@Test func oneFailedSearchDoesNotStopTheNextReplace() async throws {
		fake.titles = ["One", "Two"]
		await lookUp(playlist_url)
		await download()
		await model.lookUp()
		model.list?.replaces_files = true
		try FileManager.default.removeItem(at: folder.appendingPathComponent("cache"))
		apple.onSearch = { [apple, fake] in apple.search_fails = fake.downloads.last == "One" }
		await download()
		#expect(apple.trashed == ["Editors - Two (feat. Guest).mp3"])
		#expect(model.status == "Saved 1 of 2 songs. Some details did not load, see log")
	}

	@Test func replaceKeepsTheFileOfAnotherSongInTheList() async throws {
		fake.titles = ["One (feat. Guest)", "One"]
		try Data().write(to: folder.appendingPathComponent("Editors - One.mp3"))
		await lookUp(playlist_url)
		model.list?.songs[1].include = false
		model.list?.replaces_files = true
		await download()
		#expect(apple.trashed.isEmpty)
		#expect(try files() == ["Editors - One (feat. Guest).mp3", "Editors - One.mp3"])
	}

	@Test func replacedSongGetsTheNewNameWithoutNumber() async throws {
		fake.titles = ["One"]
		try Data().write(to: folder.appendingPathComponent("Editors - One.mp3"))
		await lookUp(playlist_url)
		model.list?.replaces_files = true
		await download()
		#expect(apple.trashed == ["Editors - One.mp3"])
		#expect(try files() == ["Editors - One (feat. Guest).mp3"])
		#expect(model.list?.songs[0].saved?.file.lastPathComponent == "Editors - One (feat. Guest).mp3")
	}

	@Test func findsExistingSongByTheNamesOfItsPage() async throws {
		fake.titles = ["One"]
		fake.has_song_details = false
		apple.artist = "Somebody"
		await lookUp(playlist_url)
		await download()
		await model.lookUp()
		await download()
		#expect(try files() == ["Somebody - One.mp3"])
		#expect(model.list?.songs.map(\.state) == [.skipped])
	}

	@Test func savesAndReplacesBothSongsWithTheSameTitle() async throws {
		let both_files = ["Editors - One (feat. Guest) (2).mp3", "Editors - One (feat. Guest).mp3"]
		fake.titles = ["One", "One"]
		await lookUp(playlist_url)
		await download()
		#expect(try files() == both_files)

		await model.lookUp()
		model.list?.replaces_files = true
		await download()
		#expect(try files() == both_files)
		#expect(apple.trashed.sorted() == both_files)
	}

	@Test func existingSongPrefersTheExactName() throws {
		func found(_ name: String, _ files: [String], others: [String] = [], own: [String] = []) throws -> String? {
			let songs = folder.appendingPathComponent(UUID().uuidString)
			try FileManager.default.createDirectory(at: songs, withIntermediateDirectories: true)
			for file in files {
				try Data().write(to: songs.appendingPathComponent("\(file).mp3"))
			}
			let own_files = own.map { songs.appendingPathComponent("\($0).mp3") }
			return SongFolder(songs, ext: "mp3").existingSong(name: name, other_names: others, own_files: own_files)?.deletingPathExtension().lastPathComponent
		}
		let versions = ["A - One", "A - One (feat. B)", "A - One (feat. C)"]
		for name in versions {
			#expect(try found(name, versions) == name)
		}
		#expect(try found("A - One", ["A - One (feat. B)", "A - One (feat. C)"]) == nil)
		#expect(try found("A - One (feat. B)", ["A - One (feat. C)"]) == nil)
		#expect(try found("A - One (feat. B)", ["A - One"]) == "A - One")
		#expect(try found("A - One (feat. B)", ["A - One"], others: ["A - One"]) == nil)
		#expect(try found("A - One", ["A - One", "A - One (10)", "A - One (2)", "A - One (Live)"], own: ["A - One"]) == "A - One (2)")
		#expect(try found("A - One", ["A - One (2)"]) == nil)
		#expect(try found("A - One", ["A - One", "A - One (2)", "A - One (3)"], own: ["A - One", "A - One (2)"]) == "A - One (3)")
		#expect(try found("A - One", ["A - One (feat. B)"], own: ["A - One (feat. B)"]) == nil)
	}

	@Test func existingSongNeedsTheSameNameAndFormat() throws {
		for name in ["A - In the Flesh.mp3", "a - Song (feat. B).mp3", "A - AC-DC.mp3", "A - Live (Live).mp3"] {
			try Data().write(to: folder.appendingPathComponent(name))
		}
		func found(_ title: String, _ ext: String = "mp3") -> String? {
			SongFolder(folder, ext: ext).existingSong(name: songFileName(artist: "A", title: title))?.lastPathComponent
		}
		#expect(found("Song") == "a - Song (feat. B).mp3")
		#expect(found("AC/DC") == "A - AC-DC.mp3")
		#expect(found("In the Flesh?") == nil)
		#expect(found("Live") == nil)
		#expect(found("Song", "m4a") == nil)
		#expect(SongFolder(folder.appendingPathComponent("none"), ext: "mp3").existingSong(name: "A - Song") == nil)
	}

	@Test func ageRestrictedSongIsNotTriedAgain() async {
		fake.broken = ["Two", "Three"]
		fake.onDownload = { [fake] in
			fake.error_line = fake.downloads.last == "Two" ? age_error : "ERROR: Other"
		}
		await lookUp(playlist_url)
		await download()
		#expect(model.list?.songs.map(\.state) == [.saved, .failed("Age-restricted"), .failed("Other")])
		#expect(model.list?.songs.map(\.include) == [true, false, true])
		#expect(model.status == "Saved 1 of 3 songs")
		await download()
		#expect(fake.downloads == ["One", "Two", "Three", "Three"])

		model.list?.songs[1].include = true
		fake.broken = []
		await download()
		#expect(model.list?.songs.map(\.state) == [.saved, .saved, .saved])
	}

	@Test func albumDetailsComeFromTheNextSong() async throws {
		fake.list_id = album_id
		fake.restricted = ["One"]
		await lookUp(album_url)
		#expect(fake.looked_up == ["One", "Two"])
		#expect([model.track.album, model.track.genre, model.track.year] == ["Debut", "Alternative", "2007"])
		#expect(model.list?.songs.map(\.state) == [.failed("Age-restricted"), .waiting, .waiting])
		#expect(model.list?.songs.map(\.include) == [false, true, true])
		#expect(model.status == "Found \"Debut\", 3 songs")
		await download()
		#expect(try files("Editors/Debut") == ["Editors - Three (feat. Guest).mp3", "Editors - Two (feat. Guest).mp3"])
	}

	@Test func albumLookUpOpensAtMostThreeSongs() async {
		fake.list_id = album_id
		fake.titles = ["One", "Two", "Three", "Four"]
		fake.restricted = ["One", "Two", "Three", "Four"]
		await lookUp(album_url)
		#expect(fake.looked_up == ["One", "Two", "Three"])
		#expect(model.status.hasSuffix("Some details did not load, see log"))
		#expect(model.track.album == "Debut")
	}

	@Test func singleSongSaysItIsAgeRestricted() async {
		fake.opens_pages = false
		fake.error_line = age_error
		await lookUp("https://a.example/One")
		#expect(model.status.hasPrefix("Age-restricted"))
	}

	@Test(arguments: [
		("ERROR: Postprocessing: Conversion failed!", "Postprocessing: Conversion failed!"),
		("ERROR: [download] Got error: timed out", "Got error: timed out"),
		("WARNING: [youtube] slow", nil),
	])
	func readsTheErrorOfYtDlp(line: String, reason: String?) {
		#expect(ytdlpError(line) == reason)
	}

	@Test func waitsForTheSearchLimit() async {
		let model = Model(
			genres: GenreList(defaults: nil),
			limit: AppleLimit(SearchLimit(count: 1, window: .milliseconds(400))),
			run_ytdlp: { [fake] in try await fake.run($0, onLine: $1) },
			find_match: { _, _ in nil }
		)
		model.url = "https://a.example/One"
		await model.lookUp()
		let start = ContinuousClock.now
		await model.lookUp()
		#expect(ContinuousClock.now - start > .milliseconds(200))
	}

	@Test func stopEndsTheWaitForAppleAndKeepsTheSong() async throws {
		fake.titles = ["One", "Two"]
		var searches = 0
		let model = Model(
			genres: GenreList(defaults: nil),
			limit: AppleLimit(SearchLimit(count: 1, window: .seconds(60))),
			run_ytdlp: { [fake] in try await fake.run($0, onLine: $1) },
			find_match: { _, _ in
				searches += 1
				return nil
			}
		)
		model.url = playlist_url
		await model.lookUp()
		let work = Task { await model.download(to: folder, format: .mp3, remove_non_music: false) }
		while !model.status.contains("next search") && !model.status.hasPrefix("Saved") {
			await Task.yield()
		}
		model.stop()
		await work.value
		#expect(model.list?.songs.map(\.state) == [.saved, .saved])
		#expect(searches == 1)
		#expect(model.status == "Saved 2 of 2 songs, stopped")
	}

	@Test func stopEndsTheWaitOfLookUp() async {
		let limit = AppleLimit(SearchLimit(count: 1, window: .seconds(60)))
		let model = Model(
			genres: GenreList(defaults: nil),
			limit: limit,
			run_ytdlp: { [fake] in try await fake.run($0, onLine: $1) },
			find_match: { _, _ in nil }
		)
		#expect(await limit.waitForTurn { _ in })
		model.url = "https://a.example/One"
		let work = Task { await model.lookUp() }
		while !model.can_stop, !model.status.hasPrefix("Found") {
			await Task.yield()
		}
		model.stop()
		#expect(model.status == "Stopping…")
		await work.value
		#expect(model.track.title == "One (feat. Guest)")
		#expect(model.status.hasSuffix("Stopped before all details were found"))
		#expect(!model.can_stop && !model.busy)
	}

	@Test func stopEndsRetries() async {
		fake.refusals = ["One": 9]
		await lookUp(playlist_url)
		fake.onDownload = { [model] in model.stop() }
		await download()
		#expect(fake.downloads == ["One"])
	}

	@Test func retriesRefusedSingleSong() async throws {
		fake.refusals = ["One": 1]
		await lookUp("https://a.example/One")
		#expect(model.list == nil)
		await download()
		#expect(fake.downloads == ["One", "One"])
		#expect(model.status == "Saved Editors - One (feat. Guest).mp3")
	}

	@Test func playlistChangedToAlbumGetsDetails() async {
		await lookUp(playlist_url)
		await model.setListKind(.album)
		#expect(model.list?.kind == .album)
		#expect(model.track.album == "Debut")
		#expect(fake.looked_up == ["One"])
		await model.setListKind(.playlist)
		#expect(model.list?.kind == .playlist)
		await model.setListKind(.album)
		#expect(fake.looked_up == ["One"])
		#expect(model.list?.songs.map(\.artist) == ["Editors", "Editors", "Editors"])
	}

	@Test func failedLookUpKeepsTheOldSong() async {
		await lookUp("https://a.example/One")
		fake.opens_pages = false
		await lookUp("https://a.example/Two")
		#expect(model.track.title == "One (feat. Guest)")
		fake.titles = []
		await lookUp(playlist_url)
		#expect(model.list == nil)
		#expect(model.track.title == "One (feat. Guest)")
		#expect(!model.can_download)

		fake.titles = ["One", "Two"]
		await lookUp(playlist_url)
		fake.titles = []
		await model.lookUp()
		#expect(model.list?.songs.map(\.title) == ["One", "Two"])
	}

	@Test func newURLDropsTheList() async {
		await lookUp(playlist_url)
		model.url = "https://a.example/One"
		#expect(model.list == nil)
	}
}
