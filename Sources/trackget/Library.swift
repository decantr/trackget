import Foundation
import Observation

struct LibrarySong: Identifiable {
	var url: URL
	let duration: Double
	var tags: [String: String]
	var has_video_thumbnail = false
	var needs_cover = false
	var was_searched = false
	// An album chosen by hand replaces the old details, one that was found only fills gaps
	var replaces_tags = false
	var found_genre = ""
	var album_choices: [AppleAlbum] = []
	var chosen_album: AppleAlbum?

	var id: URL { url }
	var type: String { url.pathExtension.lowercased() }
	var file_name: String { url.deletingPathExtension().lastPathComponent }
	var title: String { tags["title"] ?? file_name }
	var artist: String { tags["artist"] ?? "" }
	var new_tags: [String: String] { newTags(for: self, genre: found_genre, album: chosen_album) }
	var new_cover: URL? { needs_cover || (replaces_tags && new_tags["album"] != nil) ? chosen_album?.cover_url : nil }
	var has_details: Bool { !new_tags.isEmpty || new_cover != nil }
	var new_genre: String { new_tags["genre"] ?? "" }
	// Only what will be written, so a tag that stays is not shown
	var album_summary: String {
		[
			new_tags["album"],
			new_cover.map { _ in "new cover" },
			new_tags["album_artist"].map { "by \($0)" },
			new_tags["date"],
			new_tags["track"].map { $0.isEmpty ? "no track number" : "track \($0)" },
			new_tags["disc"].flatMap { $0.isEmpty ? nil : "disc \($0)" },
		].compactMap(\.self).joined(separator: ", ")
	}
	var needs_album_choice: Bool { isMissing("album") && chosen_album == nil && !album_choices.isEmpty }

	// A missing disc number is normal, so it is filled in but does not list a song
	var missing: [String] {
		[("genre", "genre"), ("album", "album"), ("album_artist", "album artist"), ("date", "year"), ("track", "track")]
			.filter { isMissing($0.0) }
			.map(\.1) + (needs_cover ? ["album cover"] : [])
	}
	var missing_text: String { missing.joined(separator: ", ") }

	// Without an album, a split names it after the whole song, such as "Foreplay / Long Time", and numbers the parts 1/2 and 2/2
	var whole_song: String? {
		guard let album = tags["album"], isMedley([(true, title)], of: album) else {
			return nil
		}
		return album
	}

	func hasSameSearch(as other: LibrarySong) -> Bool {
		title == other.title && artist == other.artist && tags["album"] == other.tags["album"]
	}

	func isMissing(_ key: String) -> Bool {
		trimmed(tags[key] ?? "").isEmpty || (whole_song != nil && key != "genre")
	}
}

private func leadingNumber(_ text: String?) -> Int? {
	text?.split(separator: "/").first.flatMap { Int(trimmed(String($0))) }
}

// Existing tags can be the user's own work, so only an album chosen by hand replaces them, and never the genre
func newTags(for song: LibrarySong, genre: String, album: AppleAlbum?) -> [String: String] {
	var found = ["genre": genre]
	if let album {
		found.merge([
			"album": album.name, "album_artist": album.artist, "date": album.year,
			"track": album.track(ofPart: song.title), "disc": album.disc_number,
		]) { $1 }
		// Another track or disc number means another edition
		if !song.replaces_tags, !song.isMissing("track"), leadingNumber(song.tags["track"]) != leadingNumber(album.track_number) {
			found["disc"] = nil
		}
		if !song.replaces_tags, !song.isMissing("disc"), !album.disc_number.isEmpty, leadingNumber(song.tags["disc"]) != leadingNumber(album.disc_number) {
			found["track"] = nil
		}
	}
	return found.filter { key, value in
		let old = trimmed(song.tags[key] ?? "")
		let replaces = song.replaces_tags && key != "genre" && value != old
		// The old numbers are wrong on another album, even when the right ones are unknown
		return (song.isMissing(key) || replaces) && (!value.isEmpty || !old.isEmpty)
	}
}

@MainActor
func findAlbum(for song: LibrarySong, in albums: [AppleAlbum]) async -> AppleAlbum? {
	if !song.isMissing("album") {
		return matchingAlbum(named: song.tags["album"] ?? "", title: song.title, in: albums)
	}
	guard song.whole_song != nil || !fitsOnlyOtherRecording(song.duration, albums) else {
		return nil
	}
	// The song can still get its genre when the model fails
	return try? await originalAlbum(from: albums, videoTitle: song.file_name, title: song.whole_song ?? song.title, artist: song.artist)
}

func changedTags(from old: [String: String], to new: [String: String]) -> [String: String] {
	var changed = new.mapValues(trimmed).filter { $0.value != trimmed(old[$0.key] ?? "") }
	// ARTISTS lists every artist of the song, so it is wrong after a new artist
	if changed["artist"] != nil, old["artists"] != nil {
		changed["artists"] = ""
	}
	return changed
}

@MainActor
@Observable
final class Library {
	var songs: [LibrarySong] = []
	var lists_all = false
	var replaces_thumbnails = true {
		didSet {
			for index in songs.indices where songs[index].has_video_thumbnail {
				songs[index].needs_cover = replaces_thumbnails
			}
		}
	}
	var selection: Set<URL> = []
	var genre = ""
	var busy = false
	var progress: Double?
	var status = ""
	var can_stop = false
	let genres: GenreList
	private let lock: WriteLock
	@ObservationIgnored var file_changed: (URL, URL) async -> Void = { _, _ in }
	@ObservationIgnored private let find_match: (String, String) async throws -> AppleMatch?
	@ObservationIgnored private let fetch_cover: (URL) async throws -> Data
	@ObservationIgnored private let trash: (URL) throws -> Void
	@ObservationIgnored private var limit: SearchLimit
	@ObservationIgnored private var stop_requested = false

	// Apple allows about 20 searches a minute
	init(
		genres: GenreList,
		lock: WriteLock = WriteLock(),
		limit: SearchLimit = SearchLimit(count: 18, window: .seconds(60)),
		find_match: @escaping (String, String) async throws -> AppleMatch? = { try await appleMatch(title: $0, artist: $1) },
		fetch_cover: @escaping (URL) async throws -> Data = fetchData,
		trash: @escaping (URL) throws -> Void = moveToTrash
	) {
		self.genres = genres
		self.lock = lock
		self.limit = limit
		self.find_match = find_match
		self.fetch_cover = fetch_cover
		self.trash = trash
	}

	var shown: [LibrarySong] {
		lists_all ? songs : songs.filter { !$0.missing.isEmpty || $0.has_details }
	}

	// A hidden song can still be selected, but nothing should happen to it unseen
	var selected: [LibrarySong] { shown.filter { selection.contains($0.id) } }

	var selected_without_genre: [LibrarySong] { selected.filter { $0.isMissing("genre") } }

	var can_write: Bool { !busy && !lock.is_held }

	var can_set_genre: Bool { can_write && !selected_without_genre.isEmpty && !trimmed(genre).isEmpty }

	var selected_details: [LibrarySong] { selected.filter(\.has_details) }

	// Songs can be searched again, but after a stop the rest of them comes first
	var songs_to_search: [LibrarySong] {
		let unsearched = selected.filter { !$0.was_searched }
		return unsearched.isEmpty ? selected : unsearched
	}

	func findDetails() async {
		let waiting = songs_to_search
		guard !busy, !waiting.isEmpty else {
			return
		}
		busy = true
		can_stop = true
		stop_requested = false
		var searched: Set<URL> = []
		var failure: String?
		for (checked, id) in waiting.map(\.id).enumerated() {
			progress = Double(checked) / Double(waiting.count)
			await waitForLimit(checked: checked, of: waiting.count)
			if stop_requested {
				break
			}
			// The Edit tab can save or convert a song during the search
			guard let song = songs.first(where: { $0.id == id }) else {
				continue
			}
			status = "Finding details \(checked + 1) of \(waiting.count)…"
			limit.record(at: .now)
			do {
				let match = try await find_match(song.whole_song ?? song.title, song.artist)
				let album = await findAlbum(for: song, in: match?.albums ?? [])
				guard let index = songs.firstIndex(where: { $0.id == id }), songs[index].hasSameSearch(as: song) else {
					continue
				}
				songs[index].found_genre = genres.matched(match?.genre ?? "")
				songs[index].album_choices = match?.albums ?? []
				songs[index].chosen_album = album
				songs[index].replaces_tags = false
				songs[index].was_searched = true
				searched.insert(id)
			} catch {
				failure = error.localizedDescription
				break
			}
		}
		let results = songs.filter { searched.contains($0.id) }
		let found = results.filter(\.has_details)
		let undecided = results.count { $0.needs_album_choice || (!$0.has_details && !$0.album_choices.isEmpty) }
		status = "Found details for \(found.count) of \(waiting.count) songs"
			+ (undecided > 0 ? ", choose an album for \(undecided)" : "")
			+ (failure.map { ". Stopped: \($0)" } ?? "")
		progress = nil
		can_stop = false
		busy = false
	}

	private func waitForLimit(checked: Int, of total: Int) async {
		while !stop_requested {
			let wait = limit.wait(at: .now)
			if wait == .zero {
				return
			}
			status = "Checked \(checked) of \(total). Apple allows the next search in \(wait.components.seconds + 1) s…"
			// Short steps, so Stop works during the wait
			try? await Task.sleep(for: min(wait, .milliseconds(500)))
		}
	}

	func useAlbum(_ album: AppleAlbum?, for song: LibrarySong) {
		guard let index = songs.firstIndex(where: { $0.id == song.id }) else {
			return
		}
		songs[index].chosen_album = album
		songs[index].replaces_tags = album != nil
		if songs[index].has_details {
			selection.insert(song.id)
		} else {
			selection.remove(song.id)
		}
	}

	func stop() {
		stop_requested = true
		status = "Stopping…"
	}

	func scan(_ folder: URL) async {
		guard can_write else {
			return
		}
		busy = true
		lock.is_held = true
		progress = nil
		songs = []
		selection = []
		status = "Finding songs…"
		defer {
			busy = false
			lock.is_held = false
			progress = nil
		}
		guard let files = await Task.detached(operation: { audioFiles(in: folder) }).value else {
			status = "Could not open \(folder.path)"
			return
		}

		var unreadable = 0
		let batch_size = 8
		for start in stride(from: 0, to: files.count, by: batch_size) {
			let batch = files[start..<min(start + batch_size, files.count)]
			let infos = await withTaskGroup(of: (URL, AudioInfo?).self) { group in
				for file in batch {
					group.addTask { (file, try? await readAudioInfo(file)) }
				}
				var found: [URL: AudioInfo] = [:]
				for await (file, info) in group {
					found[file] = info
				}
				return found
			}
			for file in batch {
				guard let info = infos[file] else {
					unreadable += 1
					continue
				}
				genres.remember(info.tags["genre"] ?? "")
				songs.append(song(file, info))
			}
			progress = Double(start + batch.count) / Double(files.count)
			status = "Checked \(start + batch.count) of \(files.count) songs"
		}
		status = "\(songs.count { !$0.missing.isEmpty }) of \(files.count - unreadable) songs have missing tags or covers"
			+ (unreadable > 0 ? ", \(unreadable) could not be read" : "")
	}

	func fileChanged(_ old_file: URL, to new_file: URL) async {
		if old_file == new_file {
			await reload(new_file)
		} else {
			followFile(old_file, to: new_file)
		}
	}

	func reload(_ file: URL) async {
		guard let info = try? await readAudioInfo(file), let index = songIndex(of: file) else {
			return
		}
		songs[index] = song(songs[index].url, info)
	}

	private func song(_ file: URL, _ info: AudioInfo) -> LibrarySong {
		let needs_cover = !info.has_cover || (replaces_thumbnails && info.has_video_thumbnail)
		return LibrarySong(url: file, duration: info.duration, tags: info.tags, has_video_thumbnail: info.has_video_thumbnail, needs_cover: needs_cover)
	}

	func setGenre() async {
		guard can_set_genre else {
			return
		}
		genre = genres.matched(genre)
		await tag(selected_without_genre.map { ($0, ["genre": genre], nil) })
	}

	func applyDetails() async {
		guard can_write else {
			return
		}
		let applied = Set(selected_details.map(\.id))
		await tag(selected_details.map { song in
			var tags = song.new_tags
			// A genre learned since the search can have another spelling
			tags["genre"] = tags["genre"].map(genres.matched)
			return (song, tags, song.new_cover)
		})
		for index in songs.indices where applied.contains(songs[index].id) && !songs[index].has_details && !songs[index].needs_album_choice {
			forgetDetails(at: index)
		}
	}

	func convertSelected(to format: AudioFormat) async {
		let chosen = selected.filter { !format.matches($0.url) }
		guard can_write, !chosen.isEmpty else {
			return
		}
		busy = true
		lock.is_held = true
		can_stop = true
		stop_requested = false
		var converted = 0
		var failure: String?
		for (number, song) in chosen.enumerated() where !stop_requested {
			status = "Converting \(number + 1) of \(chosen.count)…"
			progress = Double(number) / Double(chosen.count)
			do {
				let new_file = try await convertSong(song.url, to: format, trash: trash)
				converted += 1
				followFile(song.url, to: new_file)
				await file_changed(song.url, new_file)
			} catch {
				failure = "\(song.url.lastPathComponent): \(error.localizedDescription)"
			}
		}
		status = "Converted \(converted) of \(chosen.count) songs" + (failure.map { ". \($0)" } ?? "")
		progress = nil
		can_stop = false
		lock.is_held = false
		busy = false
	}

	func followFile(_ old_file: URL, to new_file: URL) {
		guard let index = songIndex(of: old_file) else {
			return
		}
		selection.remove(songs[index].id)
		songs[index].url = new_file
		if songs[index].has_details {
			selection.insert(new_file)
		}
	}

	private func songIndex(of file: URL) -> Int? {
		songs.firstIndex { isSameFile($0.url, file) }
	}

	private func forgetDetails(at index: Int) {
		songs[index].found_genre = ""
		songs[index].album_choices = []
		songs[index].chosen_album = nil
		songs[index].replaces_tags = false
		songs[index].was_searched = false
	}

	private func tag(_ chosen: [(LibrarySong, [String: String], URL?)]) async {
		busy = true
		lock.is_held = true
		var tagged = 0
		var failure: String?
		for (number, (song, tags, cover_url)) in chosen.enumerated() {
			status = "Tagging \(number + 1) of \(chosen.count)…"
			progress = Double(number) / Double(chosen.count)
			do {
				let cover = try await saveCover(cover_url)
				defer { cover.map { try? FileManager.default.removeItem(at: $0) } }
				try await setTags(tags, cover: cover, of: song.url)
				finish(song, with: tags, new_cover: cover != nil)
				tagged += 1
				await file_changed(song.url, song.url)
			} catch {
				failure = "\(song.url.lastPathComponent): \(error.localizedDescription)"
			}
		}
		status = "Tagged \(tagged) of \(chosen.count) songs" + (failure.map { ". \($0)" } ?? "")
		progress = nil
		lock.is_held = false
		busy = false
	}

	private func saveCover(_ url: URL?) async throws -> URL? {
		guard let url else {
			return nil
		}
		return try await coverFile(fetch_cover(url))
	}

	private func finish(_ song: LibrarySong, with tags: [String: String], new_cover: Bool) {
		genres.remember(tags["genre"] ?? "")
		guard let index = songs.firstIndex(where: { $0.id == song.id }) else {
			return
		}
		songs[index].tags.merge(tags) { $1 }
		if new_cover {
			songs[index].needs_cover = false
			songs[index].has_video_thumbnail = false
		}
		if !songs[index].has_details {
			selection.remove(song.id)
		}
	}
}

private func audioFiles(in folder: URL) -> [URL]? {
	guard (try? folder.checkResourceIsReachable()) == true,
		let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
	else {
		return nil
	}
	return found.compactMap { $0 as? URL }
		.filter(isAudio)
		.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
}
