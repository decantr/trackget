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

	@Test(arguments: ["opus", "m4a", "mp3", "flac"])
	func editsTagsOfCompleteSong(ext: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let tags = ["title=Old", "artist=Boston", "ARTISTS=Boston; Guest", "album=Debut", "album_artist=Boston", "date=1976", "track=1/8", "disc=1/2", "genre=Rock"]
		let song = try await makeSong("song.\(ext)", tags: tags, in: folder)
		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		#expect(library.shown.isEmpty)
		library.lists_all = true
		#expect(library.status.hasPrefix("0 of 1 songs"))
		#expect(library.songs_to_search.isEmpty)

		let new = ["title": "Näw", "artist": " Queen ", "album": "Debut", "track": "2/11", "disc": "", "genre": "rock"]
		try await library.editTags(new, of: try #require(library.shown.first))
		let info = try await readAudioInfo(song)
		let keys = ["title", "artist", "artists", "album", "album_artist", "date", "track", "disc", "genre"]
		#expect(keys.map { info.tags[$0] ?? "" } == ["Näw", "Queen", "", "Debut", "Boston", "1976", "2/11", "", "Rock"])
		#expect(info.has_cover)
		#expect(library.shown.map(\.title) == ["Näw"])
	}

	@Test func applyClearsDetailsUnlessAnAlbumIsNeeded() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		_ = try await makeSong("a.mp3", tags: tags_without_genre, in: folder)
		_ = try await makeSong("b.mp3", tags: ["title=Two (Live)", "artist=Boston"], in: folder)
		_ = try await makeSong("c-refused.flac", tags: ["title=Three", "artist=Boston", "album=Other", "comment=A"], in: folder)
		let album = AppleAlbum(name: "Other", artist: "Boston", release_date: "1976", track_number: "1/8", disc_count: 1, is_same_recording: false)
		let library = Library(genres: emptyGenres(), find_match: { _, artist in AppleMatch(artist: artist, genre: "Rock", albums: [album]) })
		await library.scan(folder)
		library.lists_all = true
		await findAllDetails(library)
		#expect(library.songs.map(\.album_choices.count) == [1, 1, 1])
		await library.applyDetails()
		#expect(library.songs.map { $0.tags["genre"] } == ["Rock", "Rock", nil])
		#expect(library.songs.map(\.album_choices.count) == [0, 1, 1])
		#expect(library.selection == [library.songs[2].id])
	}

	@Test func editForgetsDetailsOfTheOldTags() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		_ = try await makeSong("song.mp3", tags: ["title=Wrong", "artist=Boston"], in: folder)
		let album = AppleAlbum(name: "Debut", artist: "Boston", release_date: "1976", track_number: "1/8", disc_count: 1)
		let library = Library(genres: emptyGenres(), find_match: { _, artist in AppleMatch(artist: artist, genre: "Rock", albums: [album]) })
		await library.scan(folder)
		await findAllDetails(library)
		#expect(library.selection.count == 1)
		try await library.editTags(["title": "Right"], of: library.shown[0])
		#expect(!library.shown[0].has_details)
		#expect(!library.shown[0].was_searched)
		#expect(library.songs_to_search.map(\.title) == ["Right"])
		#expect(!library.busy)
	}

	@Test func editThatFailsKeepsTheSong() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		_ = try await makeSong("song.flac", tags: ["title=Old", "artist=A", "genre=Rock;Pop"], in: folder)
		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		await #expect(throws: ShellError.self) { try await library.editTags(["title": "New"], of: library.shown[0]) }
		#expect(library.shown.map(\.title) == ["Old"])
		#expect(!library.busy)
	}

	@Test(arguments: ["opus", "m4a", "mp3", "flac"])
	func replacesVideoThumbnail(ext: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let wide = folder.appendingPathComponent("wide.jpg")
		let square = folder.appendingPathComponent("square.jpg")
		try await runFfmpeg(["-f", "lavfi", "-i", "color=blue:s=160x90", "-frames:v", "1", "-update", "1", wide.path])
		try await runFfmpeg(["-f", "lavfi", "-i", "color=green:s=80x80", "-frames:v", "1", "-update", "1", square.path])
		let song = try await makeSong("song.\(ext)", in: folder)
		#expect(try await !readAudioInfo(song).has_video_thumbnail)
		try await setTags([:], cover: wide, of: song)
		#expect(try await readAudioInfo(song).has_video_thumbnail)

		let library = Library(genres: emptyGenres(), find_match: { _, artist in
			let album = AppleAlbum(name: "Debut", artist: artist, release_date: "1976", track_number: "1/8", disc_count: 1, cover_url: square)
			return AppleMatch(artist: artist, genre: "Rock", albums: [album])
		}, fetch_cover: { try Data(contentsOf: $0) })
		await library.scan(folder)
		await findAllDetails(library)
		#expect(library.shown[0].album_summary == "Debut, new cover, by Boston, 1976, track 1/8")
		await library.applyDetails()
		#expect(library.shown.isEmpty)
		let info = try await readAudioInfo(song)
		#expect(info.cover_count == 1)
		#expect(info.cover_size == CGSize(width: 80, height: 80))
		#expect(info.tags["title"] == "Old")
		#expect(info.tags["album"] == "Debut")
	}

	@Test func keepsSongWhenTheCoverFails() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", in: folder)
		let before = try Data(contentsOf: song)
		let library = Library(genres: emptyGenres(), find_match: { _, _ in nil }, fetch_cover: { _ in Data("no picture".utf8) })
		await library.scan(folder)
		library.songs[0].needs_cover = true
		library.useAlbum(
			AppleAlbum(name: "Debut", artist: "A", release_date: "1976", track_number: "1", disc_count: 1, cover_url: folder),
			for: library.shown[0]
		)
		await library.applyDetails()
		#expect(library.status.contains("not a picture"))
		#expect(try Data(contentsOf: song) == before)
	}

	@Test(arguments: [(0, false), (1, true), (2, false)])
	func findsVideoThumbnail(cover_count: Int, expected: Bool) {
		let info = AudioInfo(duration: 1, cover_count: cover_count, cover_size: CGSize(width: 160, height: 90), chapters: [], tags: [:])
		#expect(info.has_video_thumbnail == expected)
	}

	@Test(arguments: [(500, 375, true), (500, 460, false), (600, 530, false), (400, 600, false), (500, 500, false)])
	func takesOnlyWideCoversAsThumbnails(width: Int, height: Int, expected: Bool) {
		let info = AudioInfo(duration: 1, cover_count: 1, cover_size: CGSize(width: width, height: height), chapters: [], tags: [:])
		#expect(info.has_video_thumbnail == expected)
	}

	@Test func listsThumbnailsOnlyWhenAsked() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", tags: tags_without_genre + ["genre=Rock"], in: folder)
		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		#expect(library.shown.isEmpty)

		let wide = folder.appendingPathComponent("wide.jpg")
		try await runFfmpeg(["-f", "lavfi", "-i", "color=blue:s=160x90", "-frames:v", "1", "-update", "1", wide.path])
		try await setTags([:], cover: wide, of: song)
		library.replaces_thumbnails = false
		await library.scan(folder)
		#expect(library.shown.isEmpty)
		library.replaces_thumbnails = true
		#expect(library.shown.map(\.missing_text) == ["album cover"])

		let bare = folder.appendingPathComponent("bare.mp3")
		try await runFfmpeg(["-i", song.path, "-map", "0:a", "-c", "copy", bare.path])
		library.replaces_thumbnails = false
		await library.scan(folder)
		#expect(library.shown.map(\.url.lastPathComponent) == ["bare.mp3"])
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

	private let tags_without_genre = ["artist=Boston", "album=Debut", "album_artist=Boston", "date=1976", "track=1/8"]

	@Test func libraryAppliesDetails() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let one = try await makeSong("one.mp3", tags: ["title=One"] + tags_without_genre, in: folder)
		let two = try await makeSong("two.mp3", tags: ["title=Two"] + tags_without_genre, in: folder)
		let three = try await makeSong("three.mp3", tags: ["title=Three"] + tags_without_genre, in: folder)
		let library = Library(genres: emptyGenres(), find_match: { title, artist in
			AppleMatch(artist: artist, genre: title == "One" ? "Rock" : "Jazz")
		})
		await library.scan(folder)
		await findAllDetails(library)
		library.selection.remove(try #require(library.shown.first { $0.title == "Three" }).id)
		await library.applyDetails()
		#expect(try await readAudioInfo(one).tags["genre"] == "Rock")
		#expect(try await readAudioInfo(two).tags["genre"] == "Jazz")
		#expect(try await readAudioInfo(three).tags["genre"] == nil)
		#expect(library.shown.map(\.title) == ["Three"])
		#expect(library.genres.names == ["Jazz", "Rock"])
	}

	@Test func libraryFillsAlbumAndKeepsSongsWithMissingTags() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let one = try await makeSong("one.mp3", tags: ["title=One", "artist=Boston", "genre=Pop"], in: folder)
		let two = try await makeSong("two.mp3", tags: ["title=Two", "artist=Boston"], in: folder)
		let album = AppleAlbum(name: "Debut", artist: "Boston", release_date: "1976-08-25", track_number: "1/8", disc_count: 1, disc_number: "1/1")
		let library = Library(genres: emptyGenres(), find_match: { title, artist in
			AppleMatch(artist: artist, genre: "Rock", albums: title == "One" ? [album] : [])
		})
		await library.scan(folder)
		await findAllDetails(library)
		await library.applyDetails()
		let tags = try await readAudioInfo(one).tags
		#expect(["genre", "album", "album_artist", "date", "track", "disc"].map { tags[$0] } == ["Pop", "Debut", "Boston", "1976", "1/8", "1/1"])
		#expect(try await readAudioInfo(two).tags["genre"] == "Rock")
		#expect(library.shown.map(\.title) == ["Two"])
		#expect(library.shown[0].missing_text == "album, album artist, year, track")
		#expect(library.shown[0].new_tags.isEmpty)
	}

	@Test func libraryKeepsRefusedSongAndTagsTheRest() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		_ = try await makeSong("a-refused.flac", tags: ["title=One", "artist=A;B"], in: folder)
		let song = try await makeSong("b-song.mp3", tags: tags_without_genre, in: folder)
		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		library.selection = Set(library.shown.map(\.id))
		library.genre = "Rock"
		await library.setGenre()
		#expect(library.shown.map(\.url.lastPathComponent) == ["a-refused.flac"])
		#expect(library.status.contains("a-refused.flac"))
		#expect(try await readAudioInfo(song).tags["genre"] == "Rock")
	}

	@Test func setGenreKeepsOtherGenresAndFoundDetails() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let pop = try await makeSong("a.mp3", tags: ["title=One", "artist=A", "genre=Pop"], in: folder)
		let bare = try await makeSong("b.mp3", tags: ["title=Two", "artist=A"], in: folder)
		let complete = try await makeSong("c.mp3", tags: tags_without_genre, in: folder)
		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		let album = AppleAlbum(name: "Debut", artist: "A", release_date: "1976", track_number: "1/8", disc_count: 1, disc_number: "1/1")
		for song in library.shown {
			library.useAlbum(album, for: song)
		}
		library.selection = Set(library.shown.map(\.id))
		library.genre = "Rock"
		await library.setGenre()
		#expect(try await readAudioInfo(pop).tags["genre"] == "Pop")
		#expect(try await readAudioInfo(bare).tags["genre"] == "Rock")
		#expect(library.shown.count == 3)
		#expect(library.selection == Set(library.shown.map(\.id)))

		await library.applyDetails()
		#expect(library.shown.isEmpty)
		#expect(library.selection.isEmpty)
		#expect(try await readAudioInfo(complete).tags["disc"] == "1/1")
	}

	@Test(arguments: ["mp3", "m4a", "opus", "flac"], ["3/8", ""])
	func repairsOldSplit(ext: String, track: String) async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let part = try await makeSong("part.\(ext)", tags: ["title=Long Time", "artist=Boston", "genre=Rock"], in: folder)
		try await setTags(["album": "Foreplay / Long Time", "album_artist": "Boston", "date": "2017", "track": "2/2", "disc": "2/2"], of: part)
		let disc = track.isEmpty ? "" : "1/1"
		let album = AppleAlbum(name: "Boston", artist: "Boston", release_date: "1976", track_number: track, disc_count: 1, disc_number: disc)
		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		library.useAlbum(album, for: try #require(library.shown.first))
		await library.applyDetails()
		#expect(library.status == "Tagged 1 of 1 songs")
		let tags = try await readAudioInfo(part).tags
		#expect(["title", "genre", "album", "date", "track", "disc"].map { tags[$0] ?? "" } == ["Long Time", "Rock", "Boston", "1976", track, disc])
		#expect(library.shown.map(\.missing_text) == (track.isEmpty ? ["track"] : []))
		#expect(library.selection.isEmpty)
	}

	@Test func setGenreUnticksSongWithoutDetails() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		_ = try await makeSong("song.mp3", tags: ["title=One", "artist=A"], in: folder)
		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		library.selection = [library.shown[0].id]
		library.genre = "Rock"
		await library.setGenre()
		#expect(library.shown.map(\.title) == ["One"])
		#expect(library.selection.isEmpty)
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
		#expect(library.shown.count == 9)
	}

	@Test func libraryFindsAndTagsSongs() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let opus = try await makeSong("song.opus", tags: tags_without_genre, in: folder)
		let mp3 = try await makeSong("song.mp3", tags: tags_without_genre, in: folder)
		let unselected = try await makeSong("unselected.mp3", tags: tags_without_genre, in: folder)
		try await setTags(["genre": "Hip-Hop"], of: mp3)

		let library = Library(genres: emptyGenres())
		await library.scan(folder)
		#expect(library.shown.map(\.url.lastPathComponent) == ["song.opus", "unselected.mp3"])
		#expect(library.genres.names == ["Hip-Hop"])

		library.selection = [library.shown[0].id]
		library.genre = "hip hop"
		await library.setGenre()
		#expect(library.shown.map(\.url.lastPathComponent) == ["unselected.mp3"])
		#expect(try await readAudioInfo(unselected).tags["genre"] == nil)
		#expect(try await readAudioInfo(opus).tags["genre"] == "Hip-Hop")
	}
}
