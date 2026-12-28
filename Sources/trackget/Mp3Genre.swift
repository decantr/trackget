import Foundation

// ffmpeg drops MP3 ratings and turns lyrics and comments into plain text tags, so this changes only the genre frame
func mp3WithGenre(_ file: Data, genre: String) throws -> Data {
	let bytes = [UInt8](file)
	let header_size = 10
	guard bytes.starts(with: "ID3".utf8) else {
		return Data(id3Tag(version: 3, frames: genreFrame(genre, version: 3), at_least: 0)) + file
	}
	guard bytes.count > header_size, [3, 4].contains(bytes[3]), bytes[5] == 0 else {
		throw ShellError(message: "Not changed, because this kind of ID3 tag is not supported")
	}
	let version = bytes[3]
	let old_size = try sevenBitNumber(bytes[6..<header_size])
	let tag_end = header_size + old_size
	guard tag_end <= bytes.count else {
		throw ShellError(message: "Not changed, because the ID3 tag is damaged")
	}

	var frames: [UInt8] = []
	var position = header_size
	while position + header_size <= tag_end, bytes[position] != 0 {
		let id = bytes[position..<position + 4]
		let size_bytes = bytes[position + 4..<position + 8]
		let size = version == 4 ? try sevenBitNumber(size_bytes) : size_bytes.reduce(0) { $0 << 8 | Int($1) }
		let end = position + header_size + size
		guard id.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }), end <= tag_end else {
			throw ShellError(message: "Not changed, because the ID3 tag is damaged")
		}
		if !id.elementsEqual("TCON".utf8) {
			frames += bytes[position..<end]
		}
		position = end
	}
	guard bytes[position..<tag_end].allSatisfy({ $0 == 0 }) else {
		throw ShellError(message: "Not changed, because the ID3 tag is damaged")
	}
	return Data(id3Tag(version: version, frames: frames + genreFrame(genre, version: version), at_least: old_size)) + file.dropFirst(tag_end)
}

private func id3Tag(version: UInt8, frames: [UInt8], at_least old_size: Int) -> [UInt8] {
	let size = frames.count <= old_size ? old_size : frames.count + 1024
	let header: [UInt8] = Array("ID3".utf8) + [version, 0, 0] + sevenBitBytes(size)
	return header + frames + [UInt8](repeating: 0, count: size - frames.count)
}

private func genreFrame(_ genre: String, version: UInt8) -> [UInt8] {
	let is_ascii = genre.allSatisfy(\.isASCII)
	let text: [UInt8] = is_ascii ? [0] + genre.utf8 : [1, 0xFF, 0xFE] + genre.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
	let size = version == 4 ? sevenBitBytes(text.count) : withUnsafeBytes(of: UInt32(text.count).bigEndian, Array.init)
	return Array("TCON".utf8) + size + [0, 0] + text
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
