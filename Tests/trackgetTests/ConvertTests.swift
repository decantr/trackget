import Foundation
import Testing
@testable import trackget

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: Tools.path("ffmpeg").path)))
struct ConvertTests {
	private let tags = ["title=Näw", "artist=Boston", "ARTISTS=Boston; Guest", "album=Debut", "album_artist=Boston", "date=1976", "disc=1/2", "genre=Rock", "comment=Note"]

	@Test(arguments: [("opus", AudioFormat.mp3), ("flac", .mp3), ("m4a", .mp3), ("mp3", .opus), ("m4a", .opus), ("flac", .opus), ("mp3", .m4a), ("opus", .m4a)])
	func keepsTagsAndCover(ext: String, format: AudioFormat) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let has_one_track_tag = ["m4a", "mp3"].contains(ext)
		let track = has_one_track_tag ? ["track=3/8"] : ["track=3", "TRACKTOTAL=8", "TOTALTRACKS=8"]
		let song = try await makeSong("song.\(ext)", tags: tags + track, in: folder)
		let before = try await readAudioInfo(song)
		var trashed: [URL] = []
		let new_file = try await convertSong(song, to: format) { trashed.append($0) }
		#expect(trashed == [song])
		#expect(new_file == folder.appendingPathComponent("song.\(format.rawValue)"))
		let after = try await readAudioInfo(new_file)
		#expect(after.tags["track"] == "3/8")
		#expect(after.tags["title"] == "Näw")
		#expect(after.tags["artists"] == (format == .m4a ? nil : before.tags["artists"]))
		#expect(lostTags(before: before.tags, after: after.tags).filter { $0 != "artists" }.isEmpty)
		#expect(after.cover_size == CGSize(width: 64, height: 64))
		#expect(abs(after.duration - before.duration) < 0.2)
		#expect(try await codec(of: new_file) == ["mp3": "mp3", "opus": "opus", "m4a": "aac"][format.rawValue])
	}

	private func addChapters(to song: URL, with_cover: Bool, in folder: URL) async throws -> URL {
		let names = folder.appendingPathComponent("chapters.txt")
		try """
		;FFMETADATA1
		[CHAPTER]
		TIMEBASE=1/1000
		START=0
		END=1700
		title=[SponsorBlock]: Näw \\= \\; \\# \\\\ x
		[CHAPTER]
		TIMEBASE=1/1000
		START=1700
		END=5000
		title=Two
		""".write(to: names, atomically: true, encoding: .utf8)
		let source = folder.appendingPathComponent("chapters.\(song.pathExtension)")
		let pictures = with_cover ? ["-map", "0:v"] : []
		try await runFfmpeg(["-i", song.path, "-f", "ffmetadata", "-i", names.path, "-map", "0:a"] + pictures + ["-c", "copy", "-map_chapters", "1", source.path])
		return source
	}

	@Test(arguments: ["mp3", "m4a"], [true, false])
	func keepsChapters(ext: String, with_cover: Bool) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		var song = try await addChapters(to: makeSong("song.\(ext)", in: folder), with_cover: with_cover, in: folder)
		for format in [AudioFormat.opus, ext == "mp3" ? .m4a : .mp3, .opus] {
			song = try await convertSong(song, to: format) { try FileManager.default.removeItem(at: $0) }
			try await setTags(["genre": "Rock"], of: song)
			try await setTags(["genre": "Jazz"], of: song)
			let info = try await readAudioInfo(song)
			#expect(info.chapters.map(\.title) == ["[SponsorBlock]: Näw = ; # \\ x", "Two"])
			#expect(abs(info.chapters[1].start_time - 1.7) < 0.1)
			#expect(info.has_cover == with_cover)
		}
	}

	@Test func convertsNamelessChapters() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = folder.appendingPathComponent("song.opus")
		let metadata = folder.appendingPathComponent("metadata.txt")
		let chapters = [Chapter(start_time: 0, end_time: 2, title: nil), Chapter(start_time: 2, end_time: 5, title: nil)]
		try (";FFMETADATA1\n" + oggChapterMetadata(chapters)).write(to: metadata, atomically: true, encoding: .utf8)
		try await runFfmpeg(["-f", "lavfi", "-i", "sine=d=5", "-f", "ffmetadata", "-i", metadata.path, "-map", "0:a", "-map_metadata", "1", song.path])
		let m4a = try await convertSong(song, to: .m4a) { _ in }
		#expect(try await readAudioInfo(m4a).chapters.map(\.start_time) == [0, 2])
	}

	private func makeSongWithChapters(_ name: String, titles: [String], in folder: URL) async throws -> URL {
		let song = folder.appendingPathComponent(name)
		let comments = titles.enumerated().flatMap { index, title in
			["-metadata:s:a:0", "CHAPTER00\(index)=00:00:0\(index).000", "-metadata:s:a:0", "CHAPTER00\(index)NAME=\(title)"]
		}
		try await runFfmpeg(["-f", "lavfi", "-i", "sine=d=5"] + comments + [song.path])
		return song
	}

	@Test func keepsUnusualChapterNames() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSongWithChapters("song.opus", titles: ["One\\", "Two\r\nlines", "Three"], in: folder)
		#expect(try await readAudioInfo(song).chapters.map(\.title) == ["One\\", "Two\r\nlines", "Three"])
		for genre in ["Rock", "Jazz"] {
			try await setTags(["genre": genre], of: song)
			let info = try await readAudioInfo(song)
			#expect(info.chapters.map { trimmed($0.title ?? "") } == ["One\\", "Two lines", "Three"])
			#expect(info.tags["genre"] == genre)
			#expect(info.tags["chapter001name"] == nil)
		}
	}

	@Test func splitTracksGetNoChapters() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSongWithChapters("song.opus", titles: ["One", "Two"], in: folder)
		let editor = Editor(genres: GenreList(defaults: nil))
		await editor.open(song)
		#expect(editor.chapters.count == 2)
		editor.artist = "A"
		editor.seek(2)
		editor.split()
		editor.parts[0].artist = "A"
		editor.parts[0].title = "First"
		editor.parts[1].title = "Second"
		await editor.save(to: folder)
		for title in ["First", "Second"] {
			#expect(try await readAudioInfo(folder.appendingPathComponent("A - \(title).opus")).chapters.isEmpty)
		}
		editor.close()
	}

	@Test func tagSaveRefusesToLoseChapters() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = folder.appendingPathComponent("song.flac")
		let chapters = ["-metadata", "CHAPTER000=00:00:00.000", "-metadata", "CHAPTER000NAME=One", "-metadata", "CHAPTER001=00:00:02.000", "-metadata", "CHAPTER001NAME=Two"]
		try await runFfmpeg(["-f", "lavfi", "-i", "sine=d=5"] + chapters + [song.path])
		#expect(try await readAudioInfo(song).chapters.count == 2)
		let before = try Data(contentsOf: song)
		await #expect { try await setTags(["genre": "Rock"], of: song) } throws: { $0.localizedDescription.contains("chapters") }
		#expect(try Data(contentsOf: song) == before)
	}

	private func expectRefusal(of song: URL, to format: AudioFormat, because reason: String) async {
		await #expect { try await convertSong(song, to: format) { _ in Issue.record("Moved a refused song") } } throws: {
			$0.localizedDescription.contains(reason)
		}
	}

	@Test func refusesToLoseHiddenData() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", in: folder)
		let picture = folder.appendingPathComponent("cover.jpg")
		let two_covers = folder.appendingPathComponent("two.mp3")
		try await runFfmpeg(["-i", song.path, "-i", picture.path, "-map", "0", "-map", "1", "-c", "copy", "-disposition:v", "attached_pic", two_covers.path])
		await expectRefusal(of: two_covers, to: .opus, because: "cover art")

		let rated = folder.appendingPathComponent("rated.mp3")
		let rating: [UInt8] = Array("POPM".utf8) + [0, 0, 0, 3, 0, 0] + [0, 255, 0]
		var bytes = [UInt8](try mp3WithTags(Data(contentsOf: song), tags: ["title": String(repeating: "a", count: 300)]))
		bytes = [UInt8](try mp3WithTags(Data(bytes), tags: ["title": "Old"]))
		bytes.insert(contentsOf: rating, at: 10)
		// The empty space at the end of the tag makes room for the rating
		let size = bytes[6..<10].reduce(0) { $0 << 7 | Int($1) }
		bytes.removeSubrange(10 + size..<10 + size + rating.count)
		try Data(bytes).write(to: rated)
		await expectRefusal(of: rated, to: .opus, because: "rating")

		let repeated = try await makeSong("repeated.flac", tags: ["title=Old", "artist=X;Y"], in: folder)
		await expectRefusal(of: repeated, to: .mp3, because: "several values: artist")
	}

	@Test func allowsHarmlessTagDifferences() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.flac", tags: ["title=Old ", "artist=A", "track=03", "TRACKTOTAL=10", "disc=01"], in: folder)
		let info = try await readAudioInfo(try await convertSong(song, to: .m4a) { _ in })
		#expect(["title", "track", "disc"].map { info.tags[$0] } == ["Old", "3/10", "1"])
	}

	private func codec(of file: URL) async throws -> String {
		var name = ""
		_ = try await runProcess(Tools.path("ffprobe"), ["-v", "error", "-select_streams", "a", "-show_entries", "stream=codec_name", "-of", "csv=p=0", file.path]) { name = $0 }
		return name
	}

	@Test func convertsTheOpenSong() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.opus", in: folder)
		let library = Library(genres: GenreList(defaults: nil))
		await library.scan(folder)
		let editor = Editor(genres: GenreList(defaults: nil), trash: { try FileManager.default.removeItem(at: $0) })
		await editor.open(song)
		editor.title = "Typed"
		editor.move(.end, to: 4)
		editor.file_changed = library.fileChanged
		await editor.convert(to: .m4a)
		let new_file = folder.appendingPathComponent("song.m4a")
		#expect(editor.file == new_file)
		#expect(editor.status == "Converted to song.m4a")
		#expect(editor.title == "Typed")
		#expect(editor.trim_end == 4)
		#expect(!editor.busy)
		#expect(library.songs.map(\.type) == ["m4a"])
		editor.close()
	}

	@Test func failedConversionKeepsTheOpenSong() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.opus", in: folder)
		let editor = Editor(genres: GenreList(defaults: nil), trash: { _ in throw ShellError(message: "No Trash") })
		await editor.open(song)
		await editor.convert(to: .mp3)
		#expect(editor.file == song)
		#expect(editor.status == "No Trash")
		#expect(!editor.busy)
		editor.close()
	}

	@Test func leavesNoOldTrackTotalBehind() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.flac", tags: ["title=A", "track=3", "TRACKTOTAL=8"], in: folder)
		let mp3 = try await convertSong(song, to: .mp3) { _ in }
		#expect(try await readAudioInfo(mp3).tags["track"] == "3/8")
		try await setTags(["track": "5"], of: mp3)
		#expect(try await readAudioInfo(mp3).tags["track"] == "5")
	}

	@Test func keepsYearOfLongDate() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.flac", tags: ["title=A", "date=1976-08-25T07:00:00Z"], in: folder)
		let mp3 = try await convertSong(song, to: .mp3) { _ in }
		#expect(try await readAudioInfo(mp3).tags["date"] == "1976")
	}

	@Test func keepsOtherSongWithTheSameName() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let other = try await makeSong("song.mp3", in: folder)
		let before = try Data(contentsOf: other)
		let mp3 = try await convertSong(try await makeSong("song.opus", in: folder), to: .mp3) { _ in }
		#expect(mp3.lastPathComponent == "song (2).mp3")
		#expect(try Data(contentsOf: other) == before)
	}

	@Test func removesMp3WhenTheOriginalCannotMove() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.opus", in: folder)
		await #expect(throws: ShellError.self) {
			try await convertSong(song, to: .mp3) { _ in throw ShellError(message: "No Trash") }
		}
		#expect(FileManager.default.fileExists(atPath: song.path))
		#expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("song.mp3").path))
	}

	@Test func convertsTickedSongsInTheLibrary() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		_ = try await makeSong("a.opus", in: folder)
		_ = try await makeSong("b.mp3", in: folder)
		_ = try await makeSong("c.opus", in: folder)
		let library = Library(
			genres: GenreList(defaults: nil),
			find_match: { _, artist in AppleMatch(artist: artist, genre: "Rock") },
			trash: { try FileManager.default.removeItem(at: $0) }
		)
		await library.scan(folder)
		library.selection = Set(library.songs.prefix(2).map(\.id))
		await library.findDetails()
		let old = library.songs[0].url
		let editor = Editor(genres: GenreList(defaults: nil))
		await editor.open(old)
		editor.title = "Typed"

		library.file_changed = editor.followFile
		await library.convertSelected(to: .mp3)
		#expect(library.status == "Converted 1 of 1 songs")
		#expect(library.songs.map(\.type) == ["mp3", "mp3", "opus"])
		#expect(editor.file == library.songs[0].url)
		#expect(library.selection.contains(library.songs[0].id))
		#expect(!library.busy && !library.can_stop)

		await editor.saveChanges()
		#expect(try await readAudioInfo(library.songs[0].url).tags["title"] == "Typed")
		editor.close()

		await library.applyDetails()
		#expect(try await readAudioInfo(library.songs[0].url).tags["genre"] == "Rock")
	}

	@Test func failedConversionStaysTicked() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		_ = try await makeSong("a.opus", in: folder)
		_ = try await makeSong("b.opus", in: folder)
		let library = Library(genres: GenreList(defaults: nil), trash: { file in
			if file.lastPathComponent == "a.opus" {
				throw ShellError(message: "No Trash")
			}
		})
		await library.scan(folder)
		library.selection = Set(library.songs.map(\.id))
		await library.convertSelected(to: .mp3)
		#expect(library.status == "Converted 1 of 2 songs. a.opus: No Trash")
		#expect(library.songs.map(\.type) == ["opus", "mp3"])
		#expect(library.selection == [library.songs[0].id])
	}

	@Test func stopsAfterTheCurrentSong() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		_ = try await makeSong("a.opus", in: folder)
		_ = try await makeSong("b.opus", in: folder)
		var stop = {}
		let library = Library(genres: GenreList(defaults: nil), trash: { _ in stop() })
		stop = { [weak library] in library?.stop() }
		await library.scan(folder)
		library.selection = Set(library.songs.map(\.id))
		await library.convertSelected(to: .mp3)
		#expect(library.status == "Converted 1 of 2 songs")
		#expect(library.songs.map(\.type) == ["mp3", "opus"])
		#expect(library.selection == [library.songs[1].id])
	}

	@Test func refusesSongThatChangedDuringTheConversion() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.opus", in: folder)
		let changing = keepChanging(song)
		await #expect(throws: ShellError.self) { try await convertSong(song, to: .mp3) { _ in Issue.record("Moved a changed song") } }
		changing.cancel()
		#expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("song.mp3").path))
	}
}
