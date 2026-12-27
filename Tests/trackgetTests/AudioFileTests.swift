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
}
