import Foundation

enum ListKind {
	case album, playlist
}

enum SongState: Equatable {
	case waiting
	case downloading(Double)
	case working(String)
	case saved
	case skipped
	case failed(String)
}

struct ListEntry: Decodable, Equatable {
	let url: String
	let title: String?
	var uploader: String?
	var channel: String?
	var duration: Double?
	var playlist_title: String?
	var playlist_id: String?

	// yt-dlp lists these, but nobody can download them
	var is_unavailable: Bool { title == nil || ["[Private video]", "[Deleted video]"].contains(title) }

	// Album tracks have clean titles, where a dash is part of the name, such as "Song - Remastered 2009"
	func guess(for kind: ListKind) -> TrackGuess {
		let name = uploader ?? channel ?? ""
		if kind == .album || name.hasSuffix(" - Topic") {
			return TrackGuess(artist: cleanChannel(name), title: title ?? "")
		}
		return guessTrack(videoTitle: title ?? "", uploader: name)
	}
}

struct SavedSong: Equatable {
	var file: URL
	var album_choices: [AppleAlbum]
	var apple_album: AppleAlbum?
}

struct ListSong: Identifiable, Equatable {
	let id = UUID()
	let entry: ListEntry
	var include: Bool
	var title: String
	var artist: String
	var album = ""
	var place: AlbumPlace?
	var saved: SavedSong?
	var state = SongState.waiting
	private var found: TrackGuess

	init(_ entry: ListEntry, kind: ListKind) {
		self.entry = entry
		include = !entry.is_unavailable
		found = entry.guess(for: kind)
		title = found.title
		artist = found.artist
	}

	var is_edited: Bool { trimmed(title) != found.title || trimmed(artist) != found.artist }
	var is_complete: Bool { !trimmed(title).isEmpty && !trimmed(artist).isEmpty }
	var needs_album_choice: Bool { album.isEmpty && saved?.album_choices.isEmpty == false }

	mutating func use(_ guess: TrackGuess) {
		found = guess
		title = guess.title
		artist = guess.artist
	}
}

struct SongList {
	private(set) var kind: ListKind
	var title = ""
	var songs: [ListSong] = []
	var is_incomplete = false
	var replaces_files = false
	var has_details = false
	var found_details = Track()
	private(set) var has_places = false

	init(kind: ListKind) {
		self.kind = kind
	}

	var waiting: [ListSong] { songs.filter { $0.include && $0.state != .saved && ($0.state != .skipped || replaces_files) } }
	var is_complete: Bool { !waiting.isEmpty && waiting.allSatisfy(\.is_complete) }

	var has_only_failed: Bool {
		!waiting.isEmpty && waiting.allSatisfy { song in
			if case .failed = song.state { true } else { false }
		}
	}

	mutating func add(_ entry: ListEntry) {
		if songs.isEmpty {
			title = (entry.playlist_title ?? "").replacing(/^Album\s-\s/, with: "")
			if isAlbumID(entry.playlist_id ?? "") {
				kind = .album
			}
		}
		songs.append(ListSong(entry, kind: kind))
	}

	// Another album or type can have another folder, where the song is still missing
	mutating func checkSkippedAgain() {
		for index in songs.indices where songs[index].state == .skipped {
			songs[index].state = .waiting
		}
	}

	mutating func setKind(_ new_kind: ListKind) {
		kind = new_kind
		checkSkippedAgain()
		for index in songs.indices where !songs[index].is_edited && songs[index].state != .saved {
			songs[index].use(songs[index].entry.guess(for: new_kind))
		}
	}

	// A channel name such as "EDITORS" is often not how the artist spells it
	mutating func useSpelling(of artist: String) {
		for index in songs.indices where !songs[index].is_edited && matchKey(songs[index].artist) == matchKey(artist) {
			songs[index].use(TrackGuess(artist: artist, title: songs[index].title))
		}
	}

	// Without places, the songs count through the list
	mutating func setPlaces(_ places: [AlbumPlace?]?) {
		has_places = places != nil
		for index in songs.indices {
			songs[index].place = places?[index]
		}
	}

	func numberLabel(at index: Int) -> String {
		has_places ? songs[index].place?.label ?? "–" : "\(index + 1)"
	}

	func albumTrack(at index: Int, guess: TrackGuess, details: Track) -> Track {
		var track = details
		track.title = guess.title
		track.artist = guess.artist
		track.artists = guess.artists.joined(separator: "; ")
		if has_places {
			track.track_number = songs[index].place?.track ?? ""
			track.disc_number = songs[index].place?.disc ?? ""
		} else {
			track.track_number = is_incomplete ? "\(index + 1)" : "\(index + 1)/\(songs.count)"
			// The list counts through all discs
			track.disc_number = details.apple_album?.disc_count == 1 ? details.disc_number : ""
		}
		track.parts = []
		track.split_parts = false
		track.chapter_count = 0
		return track
	}
}

func albumTags(_ album: AppleAlbum?, title: String) -> [String: String] {
	var tags = [
		"album": album?.name ?? "",
		"album_artist": album?.artist ?? "",
		"track": album?.track(ofPart: title) ?? "",
		"disc": album?.disc_number ?? "",
	]
	if let year = album?.year, !year.isEmpty {
		tags["date"] = year
	}
	return tags
}

func listKind(of address: String) -> ListKind {
	let url = URLComponents(string: trimmed(address))
	let id = url?.queryItems?.first { $0.name == "list" }?.value ?? ""
	return isAlbumID(id) || url?.path.hasPrefix("/browse/") == true ? .album : .playlist
}

func isAlbumID(_ id: String) -> Bool {
	id.hasPrefix("OLAK5uy_")
}

// A song that was opened from a playlist also has a list in its address, but there the user wants the song
func isListAddress(_ text: String) -> Bool {
	guard let url = URLComponents(string: trimmed(text)), let host = url.host?.lowercased(), host == "youtube.com" || host.hasSuffix(".youtube.com") else {
		return false
	}
	return (url.path == "/playlist" && url.queryItems?.contains { $0.name == "list" } == true)
		|| url.path.hasPrefix("/browse/MPREb_")
}

func albumFolder(in folder: URL, artist: String, album: String) -> URL {
	[artist, album].reduce(folder) { parent, name in
		// Finder hides a folder that starts with a dot
		parent.appendingPathComponent(safeName(trimmed(name)).replacing(/^\./, with: "_"), isDirectory: true)
	}
}

func songFileName(artist: String, title: String) -> String {
	safeName("\(trimmed(artist)) - \(trimmed(title))")
}

private func withoutGuests(_ name: String) -> String {
	name.replacing(/(?i)\s*[\(\[](feat|ft|featuring)\b[^\)\]]*[\)\]]/, with: "")
}

struct SongFolder {
	private struct SongFile {
		let url: URL
		let name: String
		let bare_name: String
	}

	private let files: [SongFile]

	init(_ folder: URL, ext: String) {
		let all_files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
		files = all_files.filter { $0.pathExtension.lowercased() == ext.lowercased() }.map { file in
			let name = Self.baseName(file)
			return SongFile(url: file, name: name, bare_name: withoutGuests(name))
		}
	}

	private static func baseName(_ file: URL) -> String {
		file.deletingPathExtension().lastPathComponent.lowercased()
	}

	func existingSong(name: String, other_names: [String] = [], own_files: [URL] = []) -> URL? {
		func isOwn(_ file: SongFile) -> Bool {
			own_files.contains { isSameFile($0, file.url) }
		}
		let wanted = name.lowercased()
		if let exact = files.first(where: { $0.name == wanted && !isOwn($0) }) {
			return exact.url
		}
		// A second song with the same title was saved as "Song (2)"
		if own_files.contains(where: { Self.baseName($0) == wanted }) {
			let numbered = files.filter { $0.name.hasPrefix(wanted) && $0.name.dropFirst(wanted.count).wholeMatch(of: /\ \(\d+\)/) != nil && !isOwn($0) }
			return numbered.map(\.url).min { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
		}
		// The site often names the guests only on the song page, so "Song" can be "Song (feat. B)"
		let bare_name = withoutGuests(wanted)
		let similar = files.filter { file in
			file.bare_name == bare_name
				&& (file.bare_name == file.name || bare_name == wanted)
				&& !other_names.contains { $0.lowercased() == file.name }
				&& !isOwn(file)
		}
		return similar.count == 1 ? similar[0].url : nil
	}
}

@MainActor
func retrying<Value>(
	after waits: [Duration],
	when should_retry: (Error) -> Bool,
	willRetry: () -> Void,
	_ body: () async throws -> Value
) async throws -> Value {
	for wait in waits {
		do {
			return try await body()
		} catch where should_retry(error) {
			willRetry()
			try await Task.sleep(for: wait)
		}
	}
	return try await body()
}
