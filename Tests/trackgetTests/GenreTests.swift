import Foundation
import Testing
@testable import trackget

@MainActor
private func emptyGenres() -> GenreList {
	GenreList(defaults: nil)
}

@MainActor
struct GenreListTests {
	@Test(arguments: ["hip hop", "Hip-Hop", " HIPHOP "])
	func usesKnownSpelling(text: String) {
		let genres = emptyGenres()
		genres.remember("Hip-Hop")
		#expect(genres.matched(text) == "Hip-Hop")
		genres.remember(text)
		#expect(genres.names == ["Hip-Hop"])
	}

	@Test func keepsNewGenreAndIgnoresEmpty() {
		let genres = emptyGenres()
		genres.remember("Rock")
		genres.remember("  ")
		genres.remember("Jazz")
		#expect(genres.names == ["Jazz", "Rock"])
		genres.forget("Rock")
		#expect(genres.matched("rock") == "rock")
	}
}

struct LostTagsTests {
	@Test func reportsMissingAndChangedTags() {
		let before = ["title": "A", "artist": "B", "mood": "C", "encoder": "x"]
		#expect(lostTags(before: before, after: ["title": "A", "artist": "Z", "genre": "Rock"]) == ["artist", "mood"])
	}
}

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: Tools.path("ffmpeg").path)))
struct GenreFileTests {
	private func makeFolder() throws -> URL {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trackget-test-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		return folder
	}

	private func run(_ arguments: [String]) async throws {
		#expect(try await runProcess(Tools.path("ffmpeg"), ["-nostdin", "-v", "error"] + arguments) == 0)
	}

	private func makeSong(_ ext: String, in folder: URL) async throws -> URL {
		let cover = folder.appendingPathComponent("cover-\(ext).jpg")
		let song = folder.appendingPathComponent("song.\(ext)")
		try await run(["-f", "lavfi", "-i", "color=red:s=64x64", "-frames:v", "1", "-update", "1", cover.path])
		let sound = ["-f", "lavfi", "-i", "sine=d=5"]
		let tags = ["-metadata", "title=Old", "-metadata", "artist=Boston"]
		if ext == "opus" {
			let metadata = folder.appendingPathComponent("cover.txt")
			try oggCoverMetadata(Data(contentsOf: cover)).write(to: metadata, atomically: true, encoding: .utf8)
			try await run(sound + ["-f", "ffmetadata", "-i", metadata.path, "-map", "0:a", "-map_metadata", "1"] + tags + [song.path])
		} else {
			try await run(sound + ["-i", cover.path, "-map", "0", "-map", "1", "-c:v", "copy", "-disposition:v", "attached_pic"] + tags + [song.path])
		}
		return song
	}

	@Test(arguments: ["opus", "m4a", "mp3", "flac"])
	func setsGenreAndKeepsTheRest(ext: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong(ext, in: folder)
		try await setGenre("Rock", of: song)
		try await setGenre("Jazz", of: song)
		let info = try await readAudioInfo(song)
		#expect(info.tags["genre"] == "Jazz")
		#expect(info.tags["title"] == "Old")
		#expect(info.tags["artist"] == "Boston")
		#expect(info.has_cover)
		#expect(abs(info.duration - 5) < 0.2)
	}

	@Test func libraryFindsAndTagsSongs() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let opus = try await makeSong("opus", in: folder)
		let mp3 = try await makeSong("mp3", in: folder)
		try await setGenre("Hip-Hop", of: mp3)

		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		#expect(library.songs.map(\.url.lastPathComponent) == ["song.opus"])
		#expect(library.genres.names == ["Hip-Hop"])

		library.selection = Set(library.songs.map(\.id))
		library.genre = "hip hop"
		await library.tagSelected()
		#expect(library.songs.isEmpty)
		#expect(try await readAudioInfo(opus).tags["genre"] == "Hip-Hop")
	}
}
