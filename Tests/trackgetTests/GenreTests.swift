import Foundation
import Testing
@testable import trackget

@MainActor
private func emptyGenres() -> GenreList {
	GenreList(defaults: nil)
}

@MainActor
struct GenreListTests {
	@Test(arguments: ["hip hop", "Hip-Hop", " HIPHOP "])
	func usesKnownSpelling(text: String) {
		let genres = emptyGenres()
		genres.remember("Hip-Hop")
		#expect(genres.matched(text) == "Hip-Hop")
		genres.remember(text)
		#expect(genres.names == ["Hip-Hop"])
	}

	@Test func sortsNewGenresAndIgnoresEmpty() {
		let genres = emptyGenres()
		genres.remember("Rock")
		genres.remember("  ")
		genres.remember("Jazz")
		#expect(genres.names == ["Jazz", "Rock"])
	}

	@Test func forgetsGenre() {
		let genres = emptyGenres()
		genres.remember("Rock")
		genres.forget("Rock")
		#expect(genres.names.isEmpty)
		#expect(genres.matched("rock") == "rock")
	}

	@Test func keepsGenresAfterRestart() throws {
		let suite = "trackget-test"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defaults.removePersistentDomain(forName: suite)
		defer { defaults.removePersistentDomain(forName: suite) }
		let genres = GenreList(defaults: defaults)
		genres.remember("Rock")
		genres.remember("Jazz")
		#expect(GenreList(defaults: defaults).names == ["Jazz", "Rock"])
		genres.forget("Rock")
		#expect(GenreList(defaults: defaults).names == ["Jazz"])
	}
}

struct TagCheckTests {
	@Test func findsTagsAtRisk() {
		#expect(tagsAtRisk(["title": "A", "artists": "B; C", "encoder": "x", "duration": "00:00:05.0", "genre": "Pop"]).isEmpty)
		#expect(tagsAtRisk(["title": "A", "artist": "B;C", "comment": "D", "genre": "E;F"]) == ["artist", "comment", "genre"])
	}

	@Test func reportsMissingAndChangedTags() {
		let before = ["title": "A", "artist": "B", "mood": "C", "encoder": "x"]
		#expect(lostTags(before: before, after: ["title": "A", "artist": "Z", "genre": "Rock"]) == ["artist", "mood"])
	}
}

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: Tools.path("ffmpeg").path)))
struct GenreFileTests {
	@Test(arguments: ["opus", "m4a", "mp3", "flac"])
	func setsGenreAndKeepsTheRest(ext: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let tags = ["title=Old", "artist=Boston", "ARTISTS=Boston; Guest", "album=Debut", "album_artist=Boston", "date=1976", "track=1/8", "disc=1/2"]
		let song = try await makeSong("song.\(ext)", tags: tags, in: folder)
		let before = try await readAudioInfo(song).tags
		try await setTags(["genre": "Rock"], of: song)
		try await setTags(["genre": "Jazz"], of: song)
		let info = try await readAudioInfo(song)
		#expect(info.tags["genre"] == "Jazz")
		#expect(info.tags["title"] == "Old")
		#expect(lostTags(before: before, after: info.tags).isEmpty)
		#expect(info.has_cover)
		#expect(abs(info.duration - 5) < 0.2)
	}

	@Test(arguments: ["opus", "m4a", "mp3", "flac"])
	func fillsEmptyTagsAndKeepsTheRest(ext: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.\(ext)", tags: ["title=Old", "artist=Boston", "genre=Rock"], in: folder)
		let before = try await readAudioInfo(song).tags
		let added = ["album": "Älbum", "album_artist": "Boston", "date": "1976", "track": "2/8", "disc": "1/2"]
		try await setTags(added, of: song)
		let info = try await readAudioInfo(song)
		#expect(lostTags(before: before.merging(added) { $1 }, after: info.tags).isEmpty)
		#expect(info.has_cover)
	}

	@Test func refusesToJoinRepeatedGenres() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.flac", tags: ["title=Old", "genre=Rock;Pop"], in: folder)
		await #expect(throws: ShellError.self) { try await setTags(["album": "Debut"], of: song) }
		try await setTags(["genre": "Jazz"], of: song)
		#expect(try await readAudioInfo(song).tags["genre"] == "Jazz")
	}

	@Test func refusesToLoseTags() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let plain = try await makeSong("plain.m4a", in: folder)
		let song = folder.appendingPathComponent("song.m4a")
		// ffmpeg writes custom m4a tags only with this flag
		try await runFfmpeg(["-i", plain.path, "-map", "0:a", "-c", "copy", "-movflags", "use_metadata_tags", "-metadata", "mood=Calm", song.path])
		#expect(try await readAudioInfo(song).tags["mood"] == "Calm")

		let before = try Data(contentsOf: song)
		let error = await #expect(throws: ShellError.self) { try await setTags(["genre": "Rock"], of: song) }
		#expect(error?.message.contains("mood") == true)
		#expect(try Data(contentsOf: song) == before)
	}

	@Test(arguments: ["flac", "opus", "m4a"])
	func refusesToJoinRepeatedTags(ext: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		// ffmpeg shows two artist tags as "A;B"
		let song = try await makeSong("song.\(ext)", tags: ["title=Old", "artist=A;B"], in: folder)
		let before = try Data(contentsOf: song)
		await #expect(throws: ShellError.self) { try await setTags(["genre": "Rock"], of: song) }
		#expect(try Data(contentsOf: song) == before)
	}

	@Test func keepsCommentInMp3() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", tags: ["title=Old", "comment=Note"], in: folder)
		try await setTags(["genre": "Rock"], of: song)
		#expect(try await readAudioInfo(song).tags["comment"] == "Note")
	}

	@Test func setsGenreWithOtherLetters() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", in: folder)
		try await setTags(["genre": "Música Popular"], of: song)
		#expect(try await readAudioInfo(song).tags["genre"] == "Música Popular")
	}

	@Test func editorSavesGenre() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", tags: ["title=Old", "artist=Boston", "genre=Rock"], in: folder)
		let genres = emptyGenres()
		genres.remember("Hip-Hop")
		let editor = Editor(genres: genres)
		await editor.open(song)
		#expect(editor.genre == "Rock")

		editor.genre = "Jazz"
		await editor.save(to: folder)
		#expect(try await readAudioInfo(folder.appendingPathComponent("Boston - Old.mp3")).tags["genre"] == "Jazz")
		#expect(genres.names == ["Hip-Hop", "Jazz"])

		editor.genre = "hip hop"
		editor.seek(2.5)
		editor.split()
		editor.parts[0].title = "One"
		editor.parts[1].title = "Two"
		await editor.save(to: folder)
		for title in ["One", "Two"] {
			#expect(try await readAudioInfo(folder.appendingPathComponent("Boston - \(title).mp3")).tags["genre"] == "Hip-Hop")
		}
		editor.close()
	}

	@Test func libraryAppliesSuggestions() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let one = try await makeSong("one.mp3", tags: ["title=One", "artist=Boston"], in: folder)
		let two = try await makeSong("two.mp3", tags: ["title=Two", "artist=Boston"], in: folder)
		let three = try await makeSong("three.mp3", tags: ["title=Three", "artist=Boston"], in: folder)
		let library = Library(genres: emptyGenres(), request_gap: .zero) { title, artist in
			artist == "Boston" ? (title == "One" ? "Rock" : "Jazz") : nil
		}
		await library.scan(folder)
		await library.suggestGenres()
		library.selection.remove(try #require(library.songs.first { $0.title == "Three" }).id)
		await library.applySuggestions()
		#expect(try await readAudioInfo(one).tags["genre"] == "Rock")
		#expect(try await readAudioInfo(two).tags["genre"] == "Jazz")
		#expect(try await readAudioInfo(three).tags["genre"] == nil)
		#expect(library.songs.map(\.title) == ["Three"])
		#expect(library.genres.names == ["Jazz", "Rock"])
	}

	@Test func libraryKeepsRefusedSongAndTagsTheRest() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		_ = try await makeSong("a-refused.flac", tags: ["title=One", "artist=A;B"], in: folder)
		let song = try await makeSong("b-song.mp3", in: folder)
		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		library.selection = Set(library.songs.map(\.id))
		library.genre = "Rock"
		await library.tagSelected()
		#expect(library.songs.map(\.url.lastPathComponent) == ["a-refused.flac"])
		#expect(library.status.contains("a-refused.flac"))
		#expect(try await readAudioInfo(song).tags["genre"] == "Rock")
	}

	@Test func libraryScansMoreThanOneBatch() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("0.mp3", in: folder)
		for number in 1...8 {
			try FileManager.default.copyItem(at: song, to: folder.appendingPathComponent("\(number).mp3"))
		}
		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		#expect(library.songs.count == 9)
	}

	@Test func libraryFindsAndTagsSongs() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let opus = try await makeSong("song.opus", in: folder)
		let mp3 = try await makeSong("song.mp3", in: folder)
		let unselected = try await makeSong("unselected.mp3", in: folder)
		try await setTags(["genre": "Hip-Hop"], of: mp3)

		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		#expect(library.songs.map(\.url.lastPathComponent) == ["song.opus", "unselected.mp3"])
		#expect(library.genres.names == ["Hip-Hop"])

		library.selection = [library.songs[0].id]
		library.genre = "hip hop"
		await library.tagSelected()
		#expect(library.songs.map(\.url.lastPathComponent) == ["unselected.mp3"])
		#expect(try await readAudioInfo(unselected).tags["genre"] == nil)
		#expect(try await readAudioInfo(opus).tags["genre"] == "Hip-Hop")
	}
}
