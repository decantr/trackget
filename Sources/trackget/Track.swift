import Foundation

struct Track {
	var title = ""
	var artist = ""
	var artists = ""
	var album = ""
	var album_artist = ""
	var year = ""
	var genre = ""
	var track_number = ""
	var disc_number = ""
	var parts: [Part] = []
	var split_parts = false
	var chapter_count = 0
	var apple_album: AppleAlbum?
	var album_choices: [AppleAlbum] = []
	var duration = 0.0
	var streams: [AudioStream] = []
	private var cover_album = ""

	var is_complete: Bool {
		guard !trimmed(title).isEmpty, !trimmed(artist).isEmpty else {
			return false
		}
		if split_parts {
			let included = parts.filter(\.include)
			return parts_valid && !included.isEmpty && included.allSatisfy { !trimmed($0.title).isEmpty && !trimmed($0.artist).isEmpty }
		}
		return true
	}

	// Another album name typed by hand makes Apple's cover wrong
	var cover_url: URL? {
		guard let apple_album, trimmed(album) == cover_album else {
			return nil
		}
		return apple_album.cover_url
	}

	var parts_valid: Bool {
		let starts = parts.compactMap(\.start)
		return starts.count == parts.count && zip(starts, starts.dropFirst()).allSatisfy { $0 < $1 }
	}

	// Split parts belong to the release that the main Title and Artist name
	var parts_album: String { trimmed(album).isEmpty ? trimmed(title) : trimmed(album) }
	var parts_album_artist: String { trimmed(album_artist).isEmpty ? trimmed(artist) : trimmed(album_artist) }

	private var part_names: [(included: Bool, title: String)] { parts.map { ($0.include, $0.title) } }
	var part_tracks: [String] { partTracks(part_names, of: title, track: track_number, album: apple_album) }

	mutating func setSplit(_ is_on: Bool) {
		split_parts = is_on
		guard is_on, parts.isEmpty else {
			return
		}
		var names = splitTitle(title)
		if names.count < 2 {
			names = [title, ""]
		}
		let featured = artists.split(separator: ";").map { trimmed(String($0)) }.dropFirst()
		parts = names.enumerated().map { index, name in
			Part(
				start_text: index == 0 ? "0:00" : "",
				title: name,
				artist: artist,
				featured: name.contains(/(?i)\bfeat\./) ? Array(featured) : []
			)
		}
	}

	mutating func addPart() {
		parts.append(Part(start_text: "", title: "", artist: artist))
	}

	mutating func removePart(_ id: Part.ID) {
		parts.removeAll { $0.id == id }
	}

	mutating func useAlbum(_ choice: AppleAlbum?, named name: String? = nil) {
		apple_album = choice
		album = name ?? choice?.name ?? ""
		cover_album = album
		album_artist = choice?.artist ?? ""
		track_number = choice?.track_number ?? ""
		disc_number = choice?.disc_number ?? ""
		year = choice?.year ?? year
	}

	mutating func keepEdits(of old: Track, since found: Track) {
		if !trimmed(old.album).isEmpty, old.album != found.album || old.apple_album != found.apple_album {
			apple_album = old.apple_album
			album = old.album
			cover_album = old.cover_album
			track_number = old.track_number
			disc_number = old.disc_number
		}
		for field in [\Track.album_artist, \.year, \.genre] where !trimmed(old[keyPath: field]).isEmpty && old[keyPath: field] != found[keyPath: field] {
			self[keyPath: field] = old[keyPath: field]
		}
	}

	func tags(ext: String) -> [(String, String)] {
		[
			("title", title),
			("artist", artist),
			("ARTISTS", ext == "m4a" ? "" : artists),
			("album", album),
			("album_artist", album_artist),
			("date", year),
			("genre", genre),
			("track", track_number),
			("disc", disc_number),
		]
	}

	func partTags(_ part: Part, track: String, ext: String) -> [(String, String)] {
		[
			("title", part.title),
			("artist", part.artist),
			("ARTISTS", ext == "m4a" ? "" : ([part.artist] + part.featured).joined(separator: "; ")),
			("album", parts_album),
			("album_artist", parts_album_artist),
			("date", year),
			("genre", genre),
			("track", part.track.isEmpty ? track : part.track),
			("disc", isMedley(part_names, of: title) ? disc_number : ""),
		]
	}
}
