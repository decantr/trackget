import Foundation
import Testing
@testable import trackget

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: Tools.path("ffmpeg").path)))
struct SharedSongTests {
	private let genres = GenreList(defaults: nil)
	private let lock = WriteLock()

	@Test func onlyOneWritesAtATime() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.opus", in: folder)
		var check = {}
		let trash: (URL) throws -> Void = { file in
			check()
			try FileManager.default.removeItem(at: file)
		}
		let library = Library(genres: genres, lock: lock, trash: trash)
		let editor = Editor(genres: genres, lock: lock, trash: trash)
		library.file_changed = editor.followFile
		editor.file_changed = library.fileChanged
		await library.scan(folder)
		library.selection = Set(library.songs.map(\.id))
		library.genre = "Rock"
		await editor.open(song)
		editor.title = "Typed"
		#expect(library.can_set_genre && editor.can_save && editor.can_save_changes)

		var checks = 0
		check = {
			checks += 1
			#expect(!editor.can_save && !editor.can_save_changes && !editor.can_write)
			#expect(!library.can_set_genre && !library.can_write)
		}
		await library.convertSelected(to: .mp3)
		await editor.convert(to: .m4a)
		#expect(checks == 2)
		#expect(library.can_set_genre == false && library.can_write && editor.can_save_changes)
		#expect(library.songs.map(\.url) == [editor.file])

		await editor.saveChanges()
		#expect(library.songs.map(\.title) == ["Typed"])
		library.selection = Set(library.songs.map(\.id))
		#expect(library.can_set_genre)
		editor.close()
	}

	@Test func editorGetsLibraryTagsAndKeepsUnsavedEdits() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", in: folder)
		let library = Library(genres: genres, lock: lock)
		let editor = Editor(genres: genres, lock: lock)
		library.file_changed = editor.followFile
		await library.scan(folder)
		await editor.open(song)
		editor.title = "Typed"
		library.selection = Set(library.songs.map(\.id))
		library.genre = "Rock"
		await library.setGenre()
		#expect(editor.genre == "Rock")
		#expect(editor.title == "Typed")

		await editor.saveChanges()
		let tags = try await readAudioInfo(song).tags
		#expect([tags["title"], tags["genre"]] == ["Typed", "Rock"])
		editor.close()
	}

	@Test func replacedSongOpensAgain() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let old_file = try await makeSong("old.mp3", in: folder)
		let other = try await makeSong("other.mp3", in: folder)
		let library = Library(genres: genres, lock: lock)
		let editor = Editor(genres: genres, lock: lock)
		await library.scan(folder)
		await editor.open(old_file)
		editor.title = "Typed"
		editor.move(.end, to: 4)
		try FileManager.default.removeItem(at: old_file)
		let new_file = folder.appendingPathComponent("new.mp3")
		try await runFfmpeg(["-f", "lavfi", "-i", "sine=d=2", "-metadata", "title=New", "-metadata", "genre=Rock", new_file.path])

		await editor.reopen(other, as: new_file)
		#expect(editor.file == old_file)
		let opening = Task { await editor.open(folder.appendingPathComponent("none.mp3")) }
		while !editor.busy {
			await Task.yield()
		}
		await editor.reopen(old_file, as: new_file)
		await opening.value
		#expect(editor.file == new_file)
		#expect(abs(editor.duration - 2) < 0.2)
		#expect(editor.trim_end == editor.duration)
		#expect([editor.title, editor.genre] == ["Typed", "Rock"])

		await library.fileChanged(old_file, to: new_file)
		let row = library.songs.first { $0.url.lastPathComponent == "new.mp3" }
		#expect(row?.tags["genre"] == "Rock")
		editor.close()
	}

	@Test func editorFollowsOnlyItsOwnSongAndAtOnce() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let one = try await makeSong("1.opus", in: folder)
		_ = try await makeSong("2.opus", in: folder)
		let editor = Editor(genres: genres, lock: lock)
		var files: [String?] = []
		let library = Library(genres: genres, lock: lock, trash: { file in
			files.append(editor.file?.lastPathComponent)
			try FileManager.default.removeItem(at: file)
		})
		library.file_changed = editor.followFile
		await library.scan(folder)
		library.selection = Set(library.songs.map(\.id))
		await editor.open(one)
		await library.convertSelected(to: .mp3)
		#expect(files == ["1.opus", "1.mp3"])
		#expect(editor.file?.lastPathComponent == "1.mp3")
		editor.close()
	}

	@Test func editorFollowsSongBehindALink() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let real = folder.appendingPathComponent("real")
		let link = folder.appendingPathComponent("link")
		try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
		try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
		_ = try await makeSong("song.opus", in: real)
		let library = Library(genres: genres, lock: lock, trash: { try FileManager.default.removeItem(at: $0) })
		let editor = Editor(genres: genres, lock: lock)
		library.file_changed = editor.followFile
		await library.scan(real)
		library.selection = Set(library.songs.map(\.id))
		await editor.open(link.appendingPathComponent("song.opus"))
		await library.convertSelected(to: .mp3)
		#expect(editor.file?.lastPathComponent == "song.mp3")

		let model = Model(genres: genres)
		model.saved_file = link.appendingPathComponent("song.opus")
		model.followFile(real.appendingPathComponent("song.opus"), to: real.appendingPathComponent("song.mp3"))
		#expect(model.saved_file?.lastPathComponent == "song.mp3")
		editor.close()
	}

	@Test func failedOpenKeepsTheChosenCover() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", in: folder)
		let picture = folder.appendingPathComponent("new.png")
		try await runFfmpeg(["-f", "lavfi", "-i", "color=green:s=80x80", "-frames:v", "1", "-update", "1", picture.path])
		let broken = folder.appendingPathComponent("broken.mp3")
		try Data("no sound".utf8).write(to: broken)
		let editor = Editor(genres: genres, lock: lock)
		await editor.open(song)
		editor.useCover(picture)
		await editor.open(broken)
		#expect(editor.file == song)
		await editor.saveChanges()
		#expect(editor.status == "Saved song.mp3")
		#expect(try await readAudioInfo(song).cover_size == CGSize(width: 80, height: 80))
		editor.close()
	}

	@Test func tagsAreNotWrittenOverAnotherChange() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.opus", in: folder)
		let changing = keepChanging(song)
		await #expect(throws: ShellError.self) { try await setTags(["title": "New"], of: song) }
		changing.cancel()
		#expect(try await readAudioInfo(song).tags["title"] == "Old")
	}

	@Test func openingAnotherSongDropsTheEdits() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let one = try await makeSong("one.mp3", tags: ["title=One", "artist=A", "album=Debut"], in: folder)
		let two = try await makeSong("two.mp3", tags: ["title=Two", "artist=B"], in: folder)
		let album = AppleAlbum(name: "Debut", artist: "A", release_date: "1976", track_number: "1", disc_count: 1)
		let editor = Editor(genres: genres, lock: lock, find_match: { _, artist in AppleMatch(artist: artist, genre: nil, albums: [album]) })
		await editor.open(one)
		await editor.findDetails()
		editor.useCover(folder.appendingPathComponent("cover.jpg"))
		#expect(editor.new_cover != nil && editor.apple_album == album)
		await editor.open(two)
		#expect([editor.title, editor.album, editor.year] == ["Two", "", ""])
		#expect(editor.new_cover == nil && editor.apple_album == nil && editor.album_choices.isEmpty)
		#expect(!editor.can_save_changes)
		editor.close()
	}

	@Test func lateRefreshLeavesTheNextSongAlone() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let one = try await makeSong("one.mp3", tags: ["title=One", "artist=A"], in: folder)
		let two = try await makeSong("two.mp3", tags: ["title=Two", "artist=B"], in: folder)
		let editor = Editor(genres: genres, lock: lock)
		await editor.open(two)
		editor.file = one
		let refresh = Task { await editor.followFile(one, to: one) }
		await Task.yield()
		editor.file = two
		await refresh.value
		#expect(editor.title == "Two")
		editor.close()
	}

	@Test func everySaveHoldsTheLock() async throws {
		let folder = try makeFolder()
		defer { try? FileManager.default.removeItem(at: folder) }
		let song = try await makeSong("song.mp3", tags: ["title=One", "artist=A"], in: folder)
		let picture = try Data(contentsOf: folder.appendingPathComponent("cover.jpg"))
		let address = URL(string: "https://a.example/a.jpg")!
		var held: [Bool] = []
		let fetch_cover: (URL) async throws -> Data = { _ in
			held.append(lock.is_held)
			return picture
		}
		let editor = Editor(genres: genres, lock: lock, fetch_cover: fetch_cover)
		await editor.open(song)
		editor.new_cover = address
		await editor.save(to: folder)
		#expect(!lock.is_held)
		await editor.saveChanges()
		#expect(!lock.is_held)
		editor.close()

		let library = Library(genres: genres, lock: lock, fetch_cover: fetch_cover)
		await library.scan(folder)
		let album = AppleAlbum(name: "Debut", artist: "A", release_date: "1976", track_number: "1", disc_count: 1, cover_url: address)
		library.useAlbum(album, for: library.songs[0])
		await library.applyDetails()
		#expect(!lock.is_held)
		#expect(held == [true, true, true])
	}
}
