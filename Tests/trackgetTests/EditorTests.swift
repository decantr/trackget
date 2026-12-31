import Foundation
import Testing
@testable import trackget

@MainActor
struct EditorTests {
	private func editor(duration: Double = 100, title: String = "Foreplay / Long Time") -> Editor {
		let editor = Editor()
		editor.duration = duration
		editor.trim_end = duration
		editor.title = title
		editor.artist = "Boston"
		editor.parts = [EditPart(title: title, artist: "Boston")]
		return editor
	}

	@Test func splitNamesPartsFromTitle() {
		let editor = editor()
		editor.seek(40)
		editor.split()
		#expect(editor.cuts == [40])
		#expect(editor.parts.map(\.title) == ["Foreplay", "Long Time"])
		#expect(editor.boundaries == [0, 40, 100])
	}

	@Test func medleyPartsShareTheTrackOfTheAlbum() {
		let editor = editor()
		editor.track_number = "3/8"
		editor.seek(40)
		editor.split()
		#expect(editor.part_tracks == ["3/8", "3/8"])
	}

	@Test func splitKeepsCutsInOrder() {
		let editor = editor(title: "One")
		editor.seek(60)
		editor.split()
		editor.seek(20)
		editor.split()
		#expect(editor.cuts == [20, 60])
		#expect(editor.parts.count == 3)
	}

	@Test func refusesSplitOnExistingCut() {
		let editor = editor()
		editor.seek(40)
		editor.split()
		editor.seek(40.2)
		#expect(!editor.can_split)
	}

	@Test func markersKeepTheirOrder() {
		let editor = editor()
		editor.seek(40)
		editor.split()
		editor.move(.cut(0), to: 150)
		#expect(editor.cuts == [99.5])
		editor.move(.start, to: 120)
		#expect(editor.trim_start == 99)
		editor.move(.end, to: -5)
		#expect(editor.trim_end == 100)
	}

	@Test func mergeRestoresSingleTrack() {
		let editor = editor()
		editor.seek(40)
		editor.split()
		editor.merge(1)
		#expect(editor.cuts.isEmpty)
		#expect(editor.parts.map(\.title) == ["Foreplay / Long Time"])
	}

	@Test(.enabled(if: FileManager.default.isExecutableFile(atPath: Tools.path("ffmpeg").path)))
	func readsTagsAndPeaks() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trackget-test-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let source = folder.appendingPathComponent("source.flac")
		let status = try await runProcess(
			Tools.path("ffmpeg"),
			["-v", "error", "-f", "lavfi", "-i", "sine=d=10", "-metadata", "title=Foreplay", "-metadata", "artist=Boston", source.path]
		)
		#expect(status == 0)

		let info = try await readAudioInfo(source)
		#expect(abs(info.duration - 10) < 0.1)
		#expect(info.tags["title"] == "Foreplay")
		#expect(info.tags["artist"] == "Boston")

		let peaks = try await loadPeaks(source, duration: info.duration, count: 100)
		#expect((100...101).contains(peaks.count))
		#expect(peaks.max() == 1)

		let editor = Editor()
		await editor.open(source)
		editor.seek(4)
		editor.split()
		editor.parts[1].title = "Long Time"
		await editor.save(to: folder)
		let long_time = try await readAudioInfo(folder.appendingPathComponent("Boston - Long Time.flac"))
		#expect(abs(long_time.duration - 6) < 0.1)
		#expect(long_time.tags["track"] == "2/2")
		#expect(long_time.tags["album"] == "Foreplay")
		editor.close()
	}

	@Test(.enabled(if: FileManager.default.isExecutableFile(atPath: Tools.path("ffmpeg").path)))
	func savesTheTrackOfTheAlbumInMedleyPart() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", tags: ["title=Foreplay / Long Time", "artist=Boston", "track=3/8"], in: folder)
		let editor = Editor()
		await editor.open(song)
		editor.seek(2)
		editor.split()
		editor.parts[0].include = false
		await editor.save(to: folder)
		#expect(try await readAudioInfo(folder.appendingPathComponent("Boston - Long Time.mp3")).tags["track"] == "3/8")
		editor.close()
	}
}

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: Tools.path("ffmpeg").path)))
struct EditorSaveTests {
	private let all_tags = ["title=Old", "artist=Boston", "ARTISTS=Boston; Guest", "album=Debut", "album_artist=Boston", "date=1976", "track=1/8", "disc=1/2", "genre=Rock"]
	private let keys = ["title", "artist", "artists", "album", "album_artist", "date", "track", "disc", "genre"]

	private func picture(_ name: String, size: String, in folder: URL) async throws -> URL {
		let file = folder.appendingPathComponent(name)
		try await runFfmpeg(["-f", "lavfi", "-i", "color=green:s=\(size)", "-frames:v", "1", "-update", "1", file.path])
		return file
	}

	@Test(arguments: ["opus", "m4a", "mp3", "flac"])
	func savesTagsAndCoverInTheFile(ext: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.\(ext)", tags: all_tags, in: folder)
		let before = try await readAudioInfo(song)
		let genres = GenreList(defaults: nil)
		genres.remember("Hip-Hop")
		let editor = Editor(genres: genres)
		await editor.open(song)
		#expect(editor.cover != nil)
		#expect(!editor.can_save_changes)
		await editor.saveChanges()

		editor.title = "Näw"
		editor.artist = " Queen "
		editor.track_number = "2/11"
		editor.disc_number = ""
		editor.genre = "hip hop"
		editor.useCover(try await picture("new.png", size: "80x80", in: folder))
		await editor.saveChanges()
		#expect(!editor.can_save_changes)
		#expect(!editor.busy)
		let info = try await readAudioInfo(song)
		#expect(keys.map { info.tags[$0] ?? "" } == ["Näw", "Queen", "", "Debut", "Boston", "1976", "2/11", "", "Hip-Hop"])
		#expect(info.cover_count == 1)
		#expect(info.cover_size == CGSize(width: 80, height: 80))
		#expect(abs(info.duration - before.duration) < 0.1)
		editor.close()
	}

	@Test func savesPartsWithNewCoverAndKeepsTheFile() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", tags: all_tags, in: folder)
		let before = try Data(contentsOf: song)
		let editor = Editor(genres: GenreList(defaults: nil))
		await editor.open(song)
		editor.year = "1999"
		editor.useCover(try await picture("new.jpg", size: "80x80", in: folder))
		#expect(editor.can_save_changes)
		editor.seek(2.5)
		editor.split()
		editor.parts[1].title = "Two"
		#expect(!editor.can_save_changes)
		await editor.save(to: folder)
		let info = try await readAudioInfo(folder.appendingPathComponent("Boston - Two.mp3"))
		#expect(keys.map { info.tags[$0] ?? "" } == ["Two", "Boston", "", "Debut", "Boston", "1999", "2/2", "1/2", "Rock"])
		#expect(info.cover_size == CGSize(width: 80, height: 80))
		#expect(try Data(contentsOf: song) == before)

		editor.merge(1)
		editor.move(.end, to: 4)
		#expect(!editor.can_save_changes)
		editor.move(.end, to: 5.1)
		editor.move(.start, to: 1)
		#expect(!editor.can_save_changes)
		editor.close()
	}

	@Test func newFileDropsArtistsOfTheOldArtist() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let editor = Editor(genres: GenreList(defaults: nil))
		await editor.open(try await makeSong("song.mp3", tags: all_tags, in: folder))
		editor.artist = "Queen"
		await editor.save(to: folder)
		let info = try await readAudioInfo(folder.appendingPathComponent("Queen - Old.mp3"))
		#expect(keys.map { info.tags[$0] ?? "" } == ["Old", "Queen", "", "Debut", "Boston", "1976", "1/8", "1/2", "Rock"])
		editor.close()
	}

	@Test func findsDetailsAndReplacesThemOnlyByHand() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", tags: ["title=Sara", "artist=Fleetwood Mac", "album=Wrong", "track=9"], in: folder)
		let address = URL(string: "https://a.example/tusk.jpg")!
		let square = try Data(contentsOf: try await picture("tusk.jpg", size: "80x80", in: folder))
		let tusk = AppleAlbum(name: "Tusk", artist: "Fleetwood Mac", release_date: "1979", track_number: "3/20", disc_count: 1, disc_number: "1/1", cover_url: address)
		let editor = Editor(
			genres: GenreList(defaults: nil),
			find_match: { _, artist in AppleMatch(artist: artist, genre: "Rock", albums: [tusk]) },
			fetch_cover: { url in
				#expect(url == address)
				return square
			}
		)
		await editor.open(song)
		await editor.findDetails()
		#expect([editor.genre, editor.album, editor.track_number, editor.year] == ["Rock", "Wrong", "9", ""])
		#expect(editor.new_cover == nil)
		#expect(editor.album_choices == [tusk])

		editor.useAlbum(tusk)
		#expect([editor.genre, editor.album, editor.track_number, editor.disc_number, editor.year] == ["Rock", "Tusk", "3/20", "1/1", "1979"])
		#expect(editor.new_cover == address)
		editor.useAlbum(nil)
		#expect([editor.genre, editor.album, editor.track_number, editor.disc_number, editor.year] == ["Rock", "Wrong", "9", "", ""])
		#expect(editor.new_cover == nil)

		editor.useAlbum(tusk)
		await editor.saveChanges()
		#expect(editor.album_choices.isEmpty)
		let info = try await readAudioInfo(song)
		#expect(info.tags["album"] == "Tusk")
		#expect(info.cover_size == CGSize(width: 80, height: 80))
		editor.close()
	}

	@Test(arguments: [(true, true), (false, false)])
	func replacesThumbnailOnlyWhenAsked(replaces_thumbnail: Bool, expected: Bool) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", tags: ["title=Sara", "artist=A"], in: folder)
		try await setTags([:], cover: try await picture("wide.jpg", size: "160x90", in: folder), of: song)
		let album = AppleAlbum(name: "Tusk", artist: "A", release_date: "1979", track_number: "3", disc_count: 1, cover_url: URL(string: "https://a.example/a.jpg"))
		let editor = Editor(genres: GenreList(defaults: nil), find_match: { _, artist in AppleMatch(artist: artist, genre: nil, albums: [album]) })
		await editor.open(song)
		await editor.findDetails(replaces_thumbnail: replaces_thumbnail)
		#expect(editor.album == "Tusk")
		#expect((editor.new_cover != nil) == expected)
		editor.close()
	}

	@Test(arguments: [true, false])
	func findDetailsWaitsForTheSharedLimit(stops: Bool) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", tags: ["title=Sara", "artist=A"], in: folder)
		let limit = AppleLimit(SearchLimit(count: 1, window: .seconds(1)))
		var searched: [String] = []
		let editor = Editor(genres: GenreList(defaults: nil), limit: limit, find_match: { title, artist in
			searched.append(title)
			return AppleMatch(artist: artist, genre: "Rock")
		})
		await editor.open(song)
		#expect(await limit.waitForTurn { _ in })
		let search = Task { await editor.findDetails() }
		while !editor.is_waiting, searched.isEmpty {
			await Task.yield()
		}
		#expect(editor.status.contains("next search"))
		if stops {
			editor.stopWaiting()
		} else {
			try await setTags(["title": "Tusk"], of: song)
			await editor.followFile(song, to: song)
		}
		await search.value
		#expect(searched == (stops ? [] : ["Tusk"]))
		#expect(editor.genre == (stops ? "" : "Rock"))
		#expect(editor.status == (stops ? "Stopped" : "Found details, save to keep them"))
		#expect(!editor.busy && !editor.is_waiting)

		await editor.findDetails()
		#expect(editor.genre == "Rock")
		editor.close()
	}

	@Test func findDetailsKeepsTheChosenCover() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", tags: ["title=Sara", "artist=A"], in: folder)
		try await setTags([:], cover: try await picture("wide.jpg", size: "160x90", in: folder), of: song)
		let album = AppleAlbum(name: "Tusk", artist: "A", release_date: "1979", track_number: "3", disc_count: 1, cover_url: URL(string: "https://a.example/a.jpg"))
		let editor = Editor(genres: GenreList(defaults: nil), find_match: { _, artist in AppleMatch(artist: artist, genre: nil, albums: [album]) })
		await editor.open(song)
		editor.useCover(try await picture("own.png", size: "80x80", in: folder))
		let own_cover = try #require(editor.new_cover)
		await editor.findDetails()
		#expect(editor.new_cover == own_cover)

		await editor.saveChanges()
		await editor.findDetails()
		#expect(editor.new_cover == nil)
		#expect(try await readAudioInfo(song).cover_size == CGSize(width: 80, height: 80))
		editor.close()
	}

	@Test func failedSaveKeepsTheFileAndTheEdits() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.flac", tags: ["title=Old", "artist=A", "comment=Note"], in: folder)
		let before = try Data(contentsOf: song)
		let editor = Editor(genres: GenreList(defaults: nil))
		await editor.open(song)
		editor.useCover(song)
		#expect(editor.new_cover == nil)
		#expect(editor.status.contains("not a picture"))
		editor.title = "New"
		await editor.saveChanges()
		#expect(editor.status.contains("comment"))
		#expect(editor.title == "New")
		#expect(editor.can_save_changes)
		#expect(try Data(contentsOf: song) == before)
		editor.close()
	}

	@Test func convertsOtherPicturesToJpeg() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let cover = try coverFile(Data(contentsOf: try await picture("a.bmp", size: "80x80", in: folder)))
		defer { try? FileManager.default.removeItem(at: cover) }
		#expect(cover.pathExtension == "jpg")
		#expect(try Data(contentsOf: cover).starts(with: [0xFF, 0xD8]))
	}
}

@MainActor
struct EditorZoomTests {
	private func editor() -> Editor {
		let editor = Editor()
		editor.duration = 100
		editor.trim_end = 100
		editor.view_length = 100
		return editor
	}

	@Test func zoomKeepsTimeUnderPointer() {
		let editor = editor()
		editor.zoom(by: 4, around: 50)
		#expect(editor.view_length == 25)
		#expect(editor.view_start == 37.5)
	}

	@Test func zoomStopsAtLimits() {
		let editor = editor()
		editor.zoom(by: 1000, around: 0)
		#expect(editor.view_length == Editor.shortest_view)
		#expect(editor.view_start == 0)
		editor.zoom(by: 0.001, around: 0)
		#expect(editor.view_length == 100)
		#expect(!editor.is_zoomed)
	}

	@Test func panStaysInsideSong() {
		let editor = editor()
		editor.zoom(by: 4, around: 50)
		editor.pan(to: 90)
		#expect(editor.view_start == 75)
		editor.pan(to: -10)
		#expect(editor.view_start == 0)
	}
}

@MainActor
struct EditorSuggestionTests {
	// 0–2 s non-music, Song A from 2 s, silence 10–12 s, Song B from 12 s, non-music 18–20 s
	private func makeFile(in folder: URL) async throws -> URL {
		let metadata = folder.appendingPathComponent("chapters.txt")
		let chapters = [(0, 2000, "[SponsorBlock]: Non-Music Section"), (2000, 12000, "Song A"), (12000, 18000, "Song B"), (18000, 20000, "[SponsorBlock]: Non-Music Section")]
		let text = ";FFMETADATA1\n" + chapters.map { "[CHAPTER]\nTIMEBASE=1/1000\nSTART=\($0.0)\nEND=\($0.1)\ntitle=\($0.2)\n" }.joined()
		try text.write(to: metadata, atomically: true, encoding: .utf8)
		// ffmpeg writes no chapters to flac, so the test uses mp3
		let file = folder.appendingPathComponent("source.mp3")
		let status = try await runProcess(Tools.path("ffmpeg"), [
			"-v", "error",
			"-f", "lavfi", "-i", "sine=d=10",
			"-f", "lavfi", "-t", "2", "-i", "anullsrc=r=44100:cl=mono",
			"-f", "lavfi", "-i", "sine=d=8",
			"-i", metadata.path,
			"-filter_complex", "[0][1][2]concat=n=3:v=0:a=1",
			"-map_chapters", "3",
			file.path,
		])
		#expect(status == 0)
		return file
	}

	@Test(.enabled(if: FileManager.default.isExecutableFile(atPath: Tools.path("ffmpeg").path)))
	func suggestsFromChaptersAndSilence() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trackget-test-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }

		let editor = Editor()
		await editor.open(try await makeFile(in: folder))
		editor.artist = "Boston"
		#expect(editor.non_music == [Span(start: 0, end: 2), Span(start: 18, end: 20)])
		#expect(editor.chapters.map(\.title) == ["Song A", "Song B"])
		#expect(editor.silences.count == 1)
		#expect(abs((editor.silence_cuts.first ?? 0) - 11) < 0.2)
		#expect(editor.chapter_cuts == [12])

		editor.splitAtChapters()
		#expect(editor.cuts == [12])
		#expect(editor.parts.map(\.title) == ["Song A", "Song B"])
		#expect(editor.parts.map(\.artist) == ["Boston", "Boston"])

		editor.trimTo(editor.non_music)
		#expect(editor.trim_start == 2)
		#expect(editor.trim_end == 18)
		editor.close()
	}
}
