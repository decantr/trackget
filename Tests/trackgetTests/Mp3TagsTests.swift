import Foundation
import Testing
@testable import trackget

struct Mp3TagsTests {
	private let audio: [UInt8] = [0xFF, 0xFB, 0x90, 0x00, 1, 2, 3]

	private func frame(_ id: String, _ body: [UInt8]) -> [UInt8] {
		Array(id.utf8) + [0, 0, UInt8(body.count >> 8), UInt8(body.count & 0xFF), 0, 0] + body
	}

	private func file(version: UInt8, flags: UInt8 = 0, frames: [UInt8], padding: Int) -> Data {
		let size = frames.count + padding
		let header: [UInt8] = Array("ID3".utf8) + [version, 0, flags, 0, 0, UInt8(size >> 7), UInt8(size & 0x7F)]
		return Data(header + frames + [UInt8](repeating: 0, count: padding) + audio)
	}

	private var kept: [UInt8] {
		frame("TIT2", [0] + "Old".utf8)
			+ frame("USLT", [0] + "eng".utf8 + [0] + "La la".utf8)
			+ frame("COMM", [0] + "eng".utf8 + [0] + "Note".utf8)
			+ frame("POPM", [0x61, 0, 0xFF, 0, 0, 0, 5])
	}

	@Test(arguments: [3, 4] as [UInt8])
	func changesOnlyTheGenre(version: UInt8) throws {
		let source = file(version: version, frames: frame("TCON", [0] + "Pop".utf8) + kept, padding: 50)
		let result = try mp3WithTags(source, tags: ["genre": "Rock"])
		#expect(result == file(version: version, frames: kept + frame("TCON", [0] + "Rock".utf8), padding: 49))
	}

	@Test(arguments: [(3, "TYER"), (4, "TDRC")] as [(UInt8, String)])
	func replacesAllGivenTags(version: UInt8, year_frame: String) throws {
		func text(_ id: String, _ value: String) -> [UInt8] {
			frame(id, [0] + value.utf8)
		}
		let old = text("TALB", "Old") + text("TPE2", "Old") + text("TYER", "1") + text("TDAT", "2508") + text("TIME", "1200") + text("TDRC", "1") + text("TRCK", "1") + text("TPOS", "1")
		let tags = ["album": "New", "album_artist": "A", "date": "1976", "track": "2/8", "disc": "1/2"]
		let result = try mp3WithTags(file(version: version, frames: old + kept, padding: 0), tags: tags)
		let new = text("TALB", "New") + text("TPE2", "A") + text("TRCK", "2/8") + text("TPOS", "1/2") + text(year_frame, "1976")
		let padding = old.count - new.count
		#expect(result == file(version: version, frames: kept + new, padding: padding))
	}

	@Test(arguments: [3, 4] as [UInt8])
	func replacesCover(version: UInt8) throws {
		let old = frame("APIC", [UInt8](repeating: 7, count: 60))
		let picture = Data([0xFF, 0xD8, 9])
		let result = try mp3WithTags(file(version: version, frames: old + kept, padding: 0), tags: [:], cover: picture)
		let new = frame("APIC", [0] + "image/jpeg".utf8 + [0, 3, 0] + picture)
		#expect(result == file(version: version, frames: kept + new, padding: old.count - new.count))
	}

	@Test func keepsLargeVersion3Frames() throws {
		let cover = frame("APIC", [UInt8](repeating: 7, count: 200))
		let result = try mp3WithTags(file(version: 3, frames: cover + kept, padding: 50), tags: ["genre": "Rock"])
		#expect(result == file(version: 3, frames: cover + kept + frame("TCON", [0] + "Rock".utf8), padding: 35))
	}

	@Test func removesFrameOfEmptyTag() throws {
		let track = frame("TRCK", [0] + "2/2".utf8)
		let result = try mp3WithTags(file(version: 3, frames: track + kept, padding: 0), tags: ["track": ""])
		#expect(result == file(version: 3, frames: kept, padding: track.count))
	}

	@Test(arguments: [
		[0] + Array("ARTISTS".utf8) + [0] + Array("A; B".utf8),
		[1, 0xFF, 0xFE] + "ARTISTS".utf8.flatMap { [$0, 0] } + [0, 0, 0xFF, 0xFE, 65, 0],
	] as [[UInt8]])
	func removesOnlyTheOldArtists(artists: [UInt8]) throws {
		let sort_name = frame("TXXX", [0] + "ARTISTSORT".utf8 + [0] + "A".utf8)
		let old = frame("TXXX", artists)
		let source = file(version: 3, frames: old + sort_name + kept, padding: 0)
		#expect(try mp3WithTags(source, tags: ["artists": ""]) == file(version: 3, frames: sort_name + kept, padding: old.count))
		#expect(try mp3WithTags(source, tags: [:]) == source)
	}

	@Test func growsTagWithoutRoom() throws {
		let result = try mp3WithTags(file(version: 3, frames: kept, padding: 0), tags: ["genre": "Rock"])
		#expect(result == file(version: 3, frames: kept + frame("TCON", [0] + "Rock".utf8), padding: 1024))
	}

	@Test func addsTagToBareFile() throws {
		let result = try mp3WithTags(Data(audio), tags: ["genre": "Rock"])
		#expect(result == file(version: 3, frames: frame("TCON", [0] + "Rock".utf8), padding: 1024))
	}

	@Test func addsLargeCoverToBareFile() throws {
		let picture = Data([0xFF, 0xD8] + [UInt8](repeating: 9, count: 298))
		let result = try mp3WithTags(Data(audio), tags: [:], cover: picture)
		#expect(result == file(version: 3, frames: frame("APIC", [0] + "image/jpeg".utf8 + [0, 3, 0] + picture), padding: 1024))
	}

	// Some programs write plain sizes in ID3v2.4, so 256 reads as 128 and the next frame seems to start inside the cover
	@Test func refusesPlainSizesInVersion4() {
		let cover = Array("APIC".utf8) + [0, 0, 1, 0, 0, 0] + [UInt8](repeating: 0, count: 256)
		#expect(throws: ShellError.self) { try mp3WithTags(file(version: 4, frames: cover + kept, padding: 20), tags: ["genre": "Rock"]) }
	}

	@Test func refusesUnsupportedAndDamagedTags() {
		#expect(throws: ShellError.self) { try mp3WithTags(file(version: 2, frames: kept, padding: 0), tags: ["genre": "Rock"]) }
		#expect(throws: ShellError.self) { try mp3WithTags(file(version: 3, flags: 0x80, frames: kept, padding: 0), tags: ["genre": "Rock"]) }
		#expect(throws: ShellError.self) { try mp3WithTags(file(version: 3, frames: Array(kept.dropLast(3)), padding: 0), tags: ["genre": "Rock"]) }
	}

	@Test func refusesFileThatEndsInsideItsTag() {
		let cut = file(version: 3, frames: [], padding: 50).prefix(30)
		#expect(throws: ShellError.self) { try mp3WithTags(cut, tags: ["genre": "Rock"]) }
	}
}
