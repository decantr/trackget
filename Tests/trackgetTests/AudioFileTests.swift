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
