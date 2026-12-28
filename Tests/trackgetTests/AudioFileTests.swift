import Foundation
import Testing
@testable import trackget

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: Tools.path("ffmpeg").path)))
struct AudioFileTests {
	@Test(arguments: ["opus", "m4a", "mp3", "flac"])
	func replacesAndRemovesTags(ext: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let source = folder.appendingPathComponent("source.\(ext)")
		try await runFfmpeg(["-f", "lavfi", "-i", "sine=d=2", "-metadata", "title=Old", "-metadata", "artist=Boston", "-metadata", "album=Boston", source.path])

		let target = folder.appendingPathComponent("target.\(ext)")
		try await writeAudio(from: source, to: target, tags: [("title", "New"), ("album", "")], log: { _ in })
		let tags = try await readAudioInfo(target).tags
		#expect(tags["title"] == "New")
		#expect(tags["artist"] == "Boston")
		#expect(tags["album"] == nil)
	}

	@Test(arguments: ["opus", "m4a", "mp3", "flac"], ["track", "disc"])
	func replacesNumberAndTotal(ext: String, key: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let source = try await makeSong("source.\(ext)", in: folder)
		let numbered = folder.appendingPathComponent("numbered.\(ext)")
		try await writeAudio(from: source, to: numbered, tags: [(key, "3/8")], log: { _ in })
		#expect(try await readAudioInfo(numbered).tags[key] == "3/8")

		let changed = folder.appendingPathComponent("changed.\(ext)")
		try await writeAudio(from: numbered, to: changed, tags: [(key, "4")], log: { _ in })
		#expect(try await readAudioInfo(changed).tags[key] == "4")
	}

	@Test(arguments: ["opus", "flac"])
	func writesVorbisTotalsSeparately(ext: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let source = try await makeSong("source.\(ext)", in: folder)
		let target = folder.appendingPathComponent("target.\(ext)")
		try await writeAudio(from: source, to: target, tags: [("track", "3/8"), ("disc", "1/2")], log: { _ in })
		let data = try Data(contentsOf: target)
		for tag in ["TRACKTOTAL=8", "TOTALTRACKS=8", "DISCTOTAL=2", "TOTALDISCS=2"] {
			#expect(data.range(of: Data(tag.utf8)) != nil)
		}
		#expect(data.range(of: Data("=3/8".utf8)) == nil)
		#expect(data.range(of: Data("=1/2".utf8)) == nil)
	}

	@Test(arguments: ["opus", "m4a", "mp3", "flac"])
	func replacesCover(ext: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let source = try await makeSong("source.\(ext)", in: folder)
		let cover = folder.appendingPathComponent("new.jpg")
		try await runFfmpeg(["-f", "lavfi", "-i", "color=blue:s=80x80", "-frames:v", "1", "-update", "1", cover.path])

		let target = folder.appendingPathComponent("target.\(ext)")
		try await writeAudio(from: source, to: target, tags: [("title", "New")], cover: cover, range: (1, 3), log: { _ in })
		let info = try await readAudioInfo(target)
		#expect(info.cover_count == 1)
		#expect(info.tags["title"] == "New")
		#expect(info.tags["artist"] == "Boston")
		#expect(abs(info.duration - 2) < 0.2)

		let saved_cover = folder.appendingPathComponent("saved.jpg")
		try await runFfmpeg(["-i", target.path, "-map", "0:v:0", "-c", "copy", "-f", "image2", "-update", "1", saved_cover.path])
		#expect(try Data(contentsOf: saved_cover) == Data(contentsOf: cover))
	}

	@Test func keepsOpusCover() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let source = try await makeSong("source.opus", in: folder)
		#expect(try await readAudioInfo(source).has_cover)

		let target = folder.appendingPathComponent("target.opus")
		try await writeAudio(from: source, to: target, tags: [("title", "New")], range: (1, 3), log: { _ in })
		let info = try await readAudioInfo(target)
		#expect(info.tags["title"] == "New")
		#expect(info.has_cover)
		#expect(abs(info.duration - 2) < 0.2)

		let saved_cover = folder.appendingPathComponent("saved.jpg")
		try await runFfmpeg(["-i", target.path, "-map", "0:v:0", "-c", "copy", "-f", "image2", "-update", "1", saved_cover.path])
		#expect(try Data(contentsOf: saved_cover) == Data(contentsOf: folder.appendingPathComponent("cover.jpg")))
	}
}
