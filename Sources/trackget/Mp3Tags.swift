import Foundation

private let mp3_frames = [("title", "TIT2"), ("artist", "TPE1"), ("album", "TALB"), ("album_artist", "TPE2"), ("genre", "TCON"), ("track", "TRCK"), ("disc", "TPOS")]

// ffmpeg drops MP3 ratings and turns lyrics and comments into plain text tags, so this changes only the frames of the given tags
func mp3WithTags(_ file: Data, tags: [String: String], cover: Data? = nil) throws -> Data {
	guard let old_tag = try readId3Tag(file) else {
		return Data(id3Tag(version: 3, frames: newFrames(tags, cover: cover, version: 3), at_least: 0)) + file
	}
	let version = old_tag.version
	var replaced = Set(mp3_frames.filter { tags[$0.0] != nil }.map(\.1))
	if tags["date"] != nil {
		replaced.formUnion(["TYER", "TDAT", "TIME", "TDRC"])
	}
	if cover != nil {
		replaced.insert("APIC")
	}
	let kept = old_tag.frames.filter { frame in
		let is_old_artists = tags["artists"] != nil && frame.id == "TXXX" && userTextName(frame.bytes.dropFirst(header_size)).uppercased() == "ARTISTS"
		return !is_old_artists && !replaced.contains(frame.id)
	}
	let frames = kept.flatMap(\.bytes) + newFrames(tags, cover: cover, version: version)
	return Data(id3Tag(version: version, frames: frames, at_least: old_tag.size)) + file.dropFirst(header_size + old_tag.size)
}

// ffprobe does not show the rating and play count of an MP3
func hasRating(_ file: Data) throws -> Bool {
	try readId3Tag(file)?.frames.contains { ["POPM", "PCNT"].contains($0.id) } ?? false
}

private let header_size = 10

private struct Id3Tag {
	let version: UInt8
	let size: Int
	var frames: [(id: String, bytes: ArraySlice<UInt8>)] = []
}

private func readId3Tag(_ file: Data) throws -> Id3Tag? {
	let bytes = [UInt8](file)
	guard bytes.starts(with: "ID3".utf8) else {
		return nil
	}
	guard bytes.count > header_size, [3, 4].contains(bytes[3]), bytes[5] == 0 else {
		throw ShellError(message: "Not changed, because this kind of ID3 tag is not supported")
	}
	var tag = Id3Tag(version: bytes[3], size: try sevenBitNumber(bytes[6..<header_size]))
	let tag_end = header_size + tag.size
	guard tag_end <= bytes.count else {
		throw ShellError(message: "Not changed, because the ID3 tag is damaged")
	}

	var position = header_size
	while position + header_size <= tag_end, bytes[position] != 0 {
		let id = bytes[position..<position + 4]
		let size_bytes = bytes[position + 4..<position + 8]
		let size = tag.version == 4 ? try sevenBitNumber(size_bytes) : size_bytes.reduce(0) { $0 << 8 | Int($1) }
		let end = position + header_size + size
		guard id.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }), end <= tag_end else {
			throw ShellError(message: "Not changed, because the ID3 tag is damaged")
		}
		tag.frames.append((String(decoding: id, as: UTF8.self), bytes[position..<end]))
		position = end
	}
	guard bytes[position..<tag_end].allSatisfy({ $0 == 0 }) else {
		throw ShellError(message: "Not changed, because the ID3 tag is damaged")
	}
	return tag
}

// The first byte of a TXXX frame gives the encoding, and its name ends with a zero character
private func userTextName(_ body: ArraySlice<UInt8>) -> String {
	let text = Array(body.dropFirst())
	guard [1, 2].contains(body.first) else {
		return String(decoding: text.prefix { $0 != 0 }, as: UTF8.self)
	}
	let end = stride(from: 0, to: text.count - 1, by: 2).first { text[$0] == 0 && text[$0 + 1] == 0 } ?? text.count
	return String(bytes: text[..<end], encoding: .utf16) ?? ""
}

private func id3Tag(version: UInt8, frames: [UInt8], at_least old_size: Int) -> [UInt8] {
	let size = frames.count <= old_size ? old_size : frames.count + 1024
	let header: [UInt8] = Array("ID3".utf8) + [version, 0, 0] + sevenBitBytes(size)
	return header + frames + [UInt8](repeating: 0, count: size - frames.count)
}

private func newFrames(_ tags: [String: String], cover: Data?, version: UInt8) -> [UInt8] {
	let year_frame = ("date", version == 4 ? "TDRC" : "TYER")
	let text_frames = (mp3_frames + [year_frame]).flatMap { key, id in
		tags[key].map { $0.isEmpty ? [] : textFrame(id, $0, version: version) } ?? []
	}
	return text_frames + (cover.map { coverFrame($0, version: version) } ?? [])
}

private func coverFrame(_ picture: Data, version: UInt8) -> [UInt8] {
	let empty_description: UInt8 = 0
	let body: [UInt8] = [0] + Array(imageType(picture).utf8) + [0, UInt8(front_cover), empty_description] + picture
	return frame("APIC", body, version: version)
}

private func textFrame(_ id: String, _ value: String, version: UInt8) -> [UInt8] {
	let is_ascii = value.allSatisfy(\.isASCII)
	let text: [UInt8] = is_ascii ? [0] + value.utf8 : [1, 0xFF, 0xFE] + value.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
	return frame(id, text, version: version)
}

private func frame(_ id: String, _ body: [UInt8], version: UInt8) -> [UInt8] {
	let size = version == 4 ? sevenBitBytes(body.count) : withUnsafeBytes(of: UInt32(body.count).bigEndian, Array.init)
	return Array(id.utf8) + size + [0, 0] + body
}

// ID3 sizes use seven bits per byte, so they never look like the start of audio
private func sevenBitNumber(_ bytes: ArraySlice<UInt8>) throws -> Int {
	guard bytes.allSatisfy({ $0 < 0x80 }) else {
		throw ShellError(message: "Not changed, because the ID3 tag is damaged")
	}
	return bytes.reduce(0) { $0 << 7 | Int($1) }
}

private func sevenBitBytes(_ number: Int) -> [UInt8] {
	[21, 14, 7, 0].map { UInt8(number >> $0 & 0x7F) }
}
