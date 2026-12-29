import SwiftUI

extension AudioFormat {
	var name: String {
		self == .mp3 ? "MP3" : label
	}

	var encoder: [String] {
		switch self {
		case .opus: ["-c:a", "libopus", "-b:a", "160k"]
		case .m4a: ["-c:a", "aac_at", "-b:a", "256k"]
		case .mp3: ["-c:a", "libmp3lame", "-q:a", "0"]
		}
	}

	func matches(_ file: URL) -> Bool {
		file.pathExtension.lowercased() == rawValue
	}
}

struct ConvertMenu: View {
	let files: [URL]
	let convert: (AudioFormat) -> Void

	var body: some View {
		Menu("Convert") {
			ForEach(AudioFormat.allCases.reversed()) { format in
				let count = files.count { !format.matches($0) }
				Button(files.count > 1 ? "\(format.name) (\(count))" : format.name) { convert(format) }
					.disabled(count == 0)
			}
		}
		.fixedSize()
		.help("Makes a new file of another type and moves the original to the Trash")
	}
}

@MainActor
func convertSong(_ source: URL, to format: AudioFormat, trash: (URL) throws -> Void) async throws -> URL {
	let file_manager = FileManager.default
	let source_date = try modifiedDate(source)
	let before = try await readAudioInfo(source)
	let temp_dir = try file_manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: source, create: true)
	defer { try? file_manager.removeItem(at: temp_dir) }
	let copy = temp_dir.appendingPathComponent("song.\(format.rawValue)")
	let old_cover = before.has_cover ? try await extractCover(of: source) : nil
	defer { old_cover.map { try? file_manager.removeItem(at: $0) } }
	let cover = try old_cover.map { try coverFile(Data(contentsOf: $0)) }
	defer { cover.map { try? file_manager.removeItem(at: $0) } }

	var expected = before.tags.filter { !technical_tags.contains($0.key) }.mapValues(trimmed)
	// M4A has no tag for a list of artists
	if format == .m4a {
		expected["artists"] = nil
		// It keeps the track and disc as numbers, so "03/08" becomes "3/8"
		for key in ["track", "disc"] {
			expected[key] = expected[key]?.replacing(/(^|\/)0+(?=[0-9])/) { $0.1 }
		}
	}
	let joined = joinedTags(expected)
	guard joined.isEmpty else {
		throw ShellError(message: "Not converted, because these tags have several values: \(joined.joined(separator: ", "))")
	}
	let tags = expected.map { ($0 == "artists" ? "ARTISTS" : $0, $1) }
	try await writeAudio(from: source, to: copy, tags: tags, cover: cover, encoder: format.encoder, log: { _ in })

	let after = try await readAudioInfo(copy)
	// The ID3 tag of an MP3 has no place for a month without a day, or for a time
	if format == .mp3, let date = after.tags["date"], expected["date"]?.hasPrefix(date.prefix(4)) == true {
		expected["date"] = date
	}
	var lost = lostTags(before: expected, after: after.tags)
	if after.cover_count < before.cover_count {
		lost.append("cover art")
	}
	if !hasSameChapters(before.chapters, after.chapters) {
		lost.append("chapters")
	}
	if try source.pathExtension.lowercased() == "mp3" && hasRating(Data(contentsOf: source)) {
		lost.append("rating")
	}
	guard lost.isEmpty else {
		throw ShellError(message: "Not converted, because it would lose: \(lost.joined(separator: ", "))")
	}
	guard abs(before.duration - after.duration) <= max(1, before.duration * 0.02) else {
		throw ShellError(message: "Not converted, because the length would change")
	}
	// The Edit tab can save this song during the conversion
	guard try modifiedDate(source) == source_date else {
		throw ShellError(message: "Not converted, because the song changed")
	}

	let target = uniqueFile(in: source.deletingLastPathComponent(), name: source.deletingPathExtension().lastPathComponent, ext: format.rawValue)
	try file_manager.moveItem(at: copy, to: target)
	do {
		try trash(source)
	} catch {
		try? file_manager.removeItem(at: target)
		throw error
	}
	return target
}

private func hasSameChapters(_ before: [Chapter], _ after: [Chapter]) -> Bool {
	before.count == after.count && zip(before, after).allSatisfy { old, new in
		abs(old.start_time - new.start_time) < 0.1 && ((old.title ?? "").isEmpty || old.title == new.title)
	}
}

func moveToTrash(_ file: URL) throws {
	try FileManager.default.trashItem(at: file, resultingItemURL: nil)
}

private func modifiedDate(_ file: URL) throws -> Date? {
	try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
}
