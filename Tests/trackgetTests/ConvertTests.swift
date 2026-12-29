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
		let converted = await editor.convert(to: .m4a)
		let new_file = folder.appendingPathComponent("song.m4a")
		#expect(converted == [song: new_file])
		#expect(editor.file == new_file)
		#expect(editor.status == "Converted to song.m4a")
		#expect(editor.title == "Typed")
		#expect(editor.trim_end == 4)
		#expect(!editor.busy)
		library.followFile(song, to: new_file)
		#expect(library.songs.map(\.type) == ["m4a"])
		editor.close()
	}

	@Test func failedConversionKeepsTheOpenSong() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.opus", in: folder)
		let editor = Editor(genres: GenreList(defaults: nil), trash: { _ in throw ShellError(message: "No Trash") })
		await editor.open(song)
		#expect(await editor.convert(to: .mp3).isEmpty)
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

		let converted = await library.convertSelected(to: .mp3)
		#expect(library.status == "Converted 1 of 1 songs")
		#expect(library.songs.map(\.type) == ["mp3", "mp3", "opus"])
		#expect(converted == [old: library.songs[0].url])
		#expect(library.selection.contains(library.songs[0].id))
		#expect(!library.busy && !library.can_stop)

		editor.followFile(converted)
		#expect(await editor.saveChanges())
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
		_ = await library.convertSelected(to: .mp3)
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
		_ = await library.convertSelected(to: .mp3)
		#expect(library.status == "Converted 1 of 2 songs")
		#expect(library.songs.map(\.type) == ["mp3", "opus"])
		#expect(library.selection == [library.songs[1].id])
	}

	@Test func refusesSongThatChangedDuringTheConversion() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.opus", in: folder)
		var is_done = false
		let touching = Task {
			var date = Date.now
			while !is_done {
				date += 10
				try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: song.path)
				try? await Task.sleep(for: .milliseconds(5))
			}
		}
		await #expect(throws: ShellError.self) { try await convertSong(song, to: .mp3) { _ in Issue.record("Moved a changed song") } }
		is_done = true
		await touching.value
		#expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("song.mp3").path))
	}
}
