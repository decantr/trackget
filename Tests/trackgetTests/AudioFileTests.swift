import Foundation
import Testing
@testable import trackget

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: Tools.path("ffmpeg").path)))
struct AudioFileTests {
	@Test(arguments: ["opus", "m4a", "mp3", "flac"])
	func replacesAndRemovesTags(ext: String) async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trackget-test-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let source = folder.appendingPathComponent("source.\(ext)")
		let status = try await runProcess(
			Tools.path("ffmpeg"),
			["-nostdin", "-v", "error", "-f", "lavfi", "-i", "sine=d=2", "-metadata", "title=Old", "-metadata", "artist=Boston", "-metadata", "album=Boston", source.path]
		)
		#expect(status == 0)

		let target = folder.appendingPathComponent("target.\(ext)")
		try await writeAudio(from: source, to: target, tags: [("title", "New"), ("album", "")], log: { _ in })
		let tags = try await readAudioInfo(target).tags
		#expect(tags["title"] == "New")
		#expect(tags["artist"] == "Boston")
		#expect(tags["album"] == nil)
	}

	@Test func keepsOpusCover() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trackget-test-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let cover = folder.appendingPathComponent("cover.jpg")
		let cover_status = try await runProcess(
			Tools.path("ffmpeg"),
			["-nostdin", "-v", "error", "-f", "lavfi", "-i", "color=red:s=64x64", "-frames:v", "1", "-update", "1", cover.path]
		)
		#expect(cover_status == 0)
		let metadata = folder.appendingPathComponent("cover.txt")
		try oggCoverMetadata(Data(contentsOf: cover)).write(to: metadata, atomically: true, encoding: .utf8)
		let source = folder.appendingPathComponent("source.opus")
		let source_status = try await runProcess(
			Tools.path("ffmpeg"),
			["-nostdin", "-v", "error", "-f", "lavfi", "-i", "sine=d=5", "-f", "ffmetadata", "-i", metadata.path, "-map", "0:a", "-map_metadata", "1", "-metadata", "title=Old", source.path]
		)
		#expect(source_status == 0)
		#expect(try await readAudioInfo(source).has_cover)

		let target = folder.appendingPathComponent("target.opus")
		try await writeAudio(from: source, to: target, tags: [("title", "New")], range: (1, 3), log: { _ in })
		let info = try await readAudioInfo(target)
		#expect(info.tags["title"] == "New")
		#expect(info.has_cover)
		#expect(abs(info.duration - 2) < 0.2)

		let saved_cover = folder.appendingPathComponent("saved.jpg")
		let extract_status = try await runProcess(
			Tools.path("ffmpeg"),
			["-nostdin", "-v", "error", "-i", target.path, "-map", "0:v:0", "-c", "copy", "-f", "image2", "-update", "1", saved_cover.path]
		)
		#expect(extract_status == 0)
		#expect(try Data(contentsOf: saved_cover) == Data(contentsOf: cover))
	}
}
