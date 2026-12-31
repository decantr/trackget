import AppKit

// Only JPEG and PNG fit in every audio format
func coverFile(_ picture: Data) throws -> URL {
	let is_png = imageType(picture) == "image/png"
	let is_jpeg = picture.starts(with: [0xFF, 0xD8])
	let converted = is_png || is_jpeg ? picture : NSBitmapImageRep(data: picture)?.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
	guard let converted, NSImage(data: converted) != nil else {
		throw ShellError(message: "Not changed, because the album cover is not a picture")
	}
	let file = FileManager.default.temporaryDirectory.appendingPathComponent("trackget-cover-\(UUID().uuidString).\(is_png ? "png" : "jpg")")
	try converted.write(to: file)
	return file
}

@MainActor
func downloadCover(_ url: URL?, fetch: (URL) async throws -> Data) async throws -> URL? {
	guard let url else {
		return nil
	}
	return try await coverFile(fetch(url))
}

@MainActor
func extractCover(of source: URL) async throws -> URL {
	let file = FileManager.default.temporaryDirectory.appendingPathComponent("trackget-cover-\(UUID().uuidString).jpg")
	let status = try await runProcess(
		Tools.path("ffmpeg"),
		["-nostdin", "-y", "-v", "error", "-i", source.path, "-map", "0:v:0", "-c", "copy", "-f", "image2", "-update", "1", file.path]
	)
	guard status == 0 else {
		throw ShellError(message: "Could not read the cover art of \(source.lastPathComponent)")
	}
	return file
}
