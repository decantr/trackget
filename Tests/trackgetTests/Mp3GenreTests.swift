import Foundation
import Testing
@testable import trackget

struct Mp3GenreTests {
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
		let result = try mp3WithGenre(source, genre: "Rock")
		#expect(result == file(version: version, frames: kept + frame("TCON", [0] + "Rock".utf8), padding: 49))
	}

	@Test func keepsLargeVersion3Frames() throws {
		let cover = frame("APIC", [UInt8](repeating: 7, count: 200))
		let result = try mp3WithGenre(file(version: 3, frames: cover + kept, padding: 50), genre: "Rock")
		#expect(result == file(version: 3, frames: cover + kept + frame("TCON", [0] + "Rock".utf8), padding: 35))
	}

	@Test func growsTagWithoutRoom() throws {
		let result = try mp3WithGenre(file(version: 3, frames: kept, padding: 0), genre: "Rock")
		#expect(result == file(version: 3, frames: kept + frame("TCON", [0] + "Rock".utf8), padding: 1024))
	}

	@Test func addsTagToBareFile() throws {
		let result = try mp3WithGenre(Data(audio), genre: "Rock")
		#expect(result == file(version: 3, frames: frame("TCON", [0] + "Rock".utf8), padding: 1024))
	}

	// Some programs write plain sizes in ID3v2.4, so 256 reads as 128 and the next frame seems to start inside the cover
	@Test func refusesPlainSizesInVersion4() {
		let cover = Array("APIC".utf8) + [0, 0, 1, 0, 0, 0] + [UInt8](repeating: 0, count: 256)
		#expect(throws: ShellError.self) { try mp3WithGenre(file(version: 4, frames: cover + kept, padding: 20), genre: "Rock") }
	}

	@Test func refusesUnsupportedAndDamagedTags() {
		#expect(throws: ShellError.self) { try mp3WithGenre(file(version: 2, frames: kept, padding: 0), genre: "Rock") }
		#expect(throws: ShellError.self) { try mp3WithGenre(file(version: 3, flags: 0x80, frames: kept, padding: 0), genre: "Rock") }
		#expect(throws: ShellError.self) { try mp3WithGenre(file(version: 3, frames: Array(kept.dropLast(3)), padding: 0), genre: "Rock") }
	}

	@Test func refusesFileThatEndsInsideItsTag() {
		let cut = file(version: 3, frames: [], padding: 50).prefix(30)
		#expect(throws: ShellError.self) { try mp3WithGenre(cut, genre: "Rock") }
	}
}
