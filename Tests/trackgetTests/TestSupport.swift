import Foundation
import Testing
@testable import trackget

func makeFolder() throws -> URL {
	let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trackget-test-\(UUID().uuidString)")
	try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
	return folder
}

@MainActor
func findAllDetails(_ library: Library) async {
	library.selection = Set(library.shown.map(\.id))
	await library.findDetails()
}

@MainActor
func runFfmpeg(_ arguments: [String]) async throws {
	#expect(try await runProcess(Tools.path("ffmpeg"), ["-nostdin", "-y", "-v", "error"] + arguments) == 0)
}

@MainActor
func makeSong(_ name: String, tags: [String] = ["title=Old", "artist=Boston"], in folder: URL) async throws -> URL {
	let cover = folder.appendingPathComponent("cover.jpg")
	let song = folder.appendingPathComponent(name)
	try await runFfmpeg(["-f", "lavfi", "-i", "color=red:s=64x64", "-frames:v", "1", "-update", "1", cover.path])
	let sound = ["-f", "lavfi", "-i", "sine=d=5"]
	let tag_arguments = tags.flatMap { ["-metadata", $0] }
	if song.pathExtension == "opus" {
		let metadata = folder.appendingPathComponent("cover.txt")
		try oggCoverMetadata(Data(contentsOf: cover)).write(to: metadata, atomically: true, encoding: .utf8)
		try await runFfmpeg(sound + ["-f", "ffmetadata", "-i", metadata.path, "-map", "0:a", "-map_metadata", "1"] + tag_arguments + [song.path])
	} else {
		try await runFfmpeg(sound + ["-i", cover.path, "-map", "0", "-map", "1", "-c:v", "copy", "-disposition:v", "attached_pic"] + tag_arguments + [song.path])
	}
	return song
}
