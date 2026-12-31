import Foundation
import FoundationModels

struct AppleAlbum: Codable, Equatable, Identifiable {
	let name: String
	let artist: String
	let release_date: String
	let track_number: String
	let disc_count: Int
	var disc_number = ""
	var collection_id: Int?
	var cover_url: URL?
	var is_same_recording = true
	var seconds: Double?
	// Filled only when the album lists the songs of a medley as separate tracks
	var part_tracks: [String: String] = [:]

	var id: String { name }

	var small_cover_url: URL? {
		cover_url.flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "1200x1200", with: "200x200")) }
	}

	var year: String { String(release_date.prefix(4)) }

	func track(ofPart title: String) -> String {
		part_tracks.isEmpty ? track_number : part_tracks[matchKey(withoutVersionNotes(title))] ?? ""
	}
}

// Other recordings of the song are only for the user to choose, such as the album of a concert
func albumChoices(from songs: [AppleSong], title: String, artist: String) -> [AppleAlbum] {
	let wanted_title = matchKey(withoutCredits(title))
	let wanted_artist = matchKey(artist)
	let title_words = recordingWords(title)
	let title_keys = songKeys(title)
	let found = songs.filter { song in
		[song.artistName, splitArtists(song.artistName).first ?? ""].contains { matchKey($0) == wanted_artist }
			&& isRemix(song.trackName) == isRemix(title)
			&& !songKeys(song.trackName).isDisjoint(with: title_keys)
	}
	// Apple can list a medley under its first song only, so one song alone does not mean separate tracks
	let separate_keys = Set(found.map { songKeys($0.trackName).intersection(title_keys) }.filter { $0.count == 1 && title_keys.count > 1 })
	let albums = found.compactMap { song -> AppleAlbum? in
		let main_artist = splitArtists(song.artistName).first ?? ""
		guard let name = song.collectionName, let date = song.releaseDate else {
			return nil
		}
		let keys = songKeys(song.trackName).intersection(title_keys)
		let is_part = separate_keys.count > 1 && separate_keys.contains(keys)
		let number = numberWithTotal(song.trackNumber, song.trackCount)
		// The studio track of a deluxe album has another number than its live version
		let is_other_track = !title_words.isSubset(of: recordingWords("\(song.trackName) \(name)"))
		return AppleAlbum(
			name: name,
			artist: song.collectionArtistName ?? (matchKey(song.artistName) == wanted_artist ? song.artistName : main_artist),
			release_date: String(date.prefix(10)),
			track_number: is_other_track || is_part ? "" : number,
			disc_count: song.discCount ?? 1,
			disc_number: is_other_track || is_part ? "" : numberWithTotal(song.discNumber, song.discCount),
			collection_id: song.collectionId,
			cover_url: song.artworkUrl100.flatMap { URL(string: $0.replacingOccurrences(of: "100x100", with: "1200x1200")) },
			is_same_recording: matchKey(withoutCredits(song.trackName)) == wanted_title && !hasVersionNote(song.trackName),
			seconds: song.trackTimeMillis.map { Double($0) / 1000 },
			part_tracks: is_part && !is_other_track && recordingWords(song.trackName).isSubset(of: title_words) ? Dictionary(uniqueKeysWithValues: keys.map { ($0, number) }) : [:]
		)
	}
	var choices: [AppleAlbum] = []
	for album in albums.sorted(by: { sortKey($0) < sortKey($1) }) {
		if let index = choices.firstIndex(where: { $0.name == album.name }) {
			if choices[index].track_number.isEmpty {
				choices[index].part_tracks.merge(album.part_tracks) { first, _ in first }
			}
		} else {
			choices.append(album)
		}
	}
	return choices
}

struct AlbumPlace: Equatable {
	let track: String
	let disc: String
	let label: String

	init(_ song: AppleSong, is_one_disc: Bool) {
		track = numberWithTotal(song.trackNumber, song.trackCount)
		disc = is_one_disc ? "1/1" : numberWithTotal(song.discNumber, song.discCount)
		let number = song.trackNumber.map(String.init) ?? ""
		label = is_one_disc ? number : "\(song.discNumber ?? 1)-\(number)"
	}
}

// Returns nil when the titles show that this is another edition of the album
func albumPlaces(of titles: [String], in tracks: [AppleSong], album: String) -> [AlbumPlace?]? {
	var unused = Set(tracks.indices)
	var found: [Int?] = titles.map { _ in nil }

	func match<Key>(by key: (String) -> Key, isSame: (Key, Key) -> Bool) {
		let track_keys = tracks.map { key($0.trackName) }
		for (index, title_key) in titles.map(key).enumerated() where found[index] == nil {
			// An album can have the same title twice, such as "In the Flesh?" and "In the Flesh"
			let nearest = unused.filter { isSame(track_keys[$0], title_key) }.min { (abs($0 - index), $0) < (abs($1 - index), $1) }
			if let nearest {
				found[index] = nearest
				unused.remove(nearest)
			}
		}
	}

	match(by: { matchKey(withoutCredits($0)) }, isSame: ==)
	match(by: { ([matchKey(withoutVersionNotes($0))] + recordingWords("\($0) \(album)").sorted()).joined(separator: " ") }, isSame: ==)
	// One site can list "Lovers in Japan / Reign of Love" under its first song only
	func splitKeys(_ title: String) -> (first: String, all: Set<String>, words: Set<String>) {
		(matchKey(splitTitle(withoutVersionNotes(title)).first ?? ""), songKeys(title), recordingWords("\(title) \(album)"))
	}
	match(by: splitKeys, isSame: { track, title in track.all.contains(title.first) && track.words == title.words })
	match(by: splitKeys, isSame: { track, title in !track.all.isDisjoint(with: title.all) && track.words == title.words })
	guard !titles.isEmpty, found.count(where: { $0 != nil }) * 2 >= titles.count else {
		return nil
	}
	if titles.count == tracks.count {
		for index in titles.indices where found[index] == nil && unused.contains(index) {
			found[index] = index
		}
	}
	// Apple's album can be a box set that has this album as one of its discs
	let discs = Set(found.compactMap { $0 }.map { tracks[$0].discNumber })
	return found.map { $0.map { AlbumPlace(tracks[$0], is_one_disc: discs.count == 1) } }
}

private func numberWithTotal(_ number: Int?, _ total: Int?) -> String {
	guard let number else {
		return ""
	}
	return total.map { "\(number)/\($0)" } ?? "\(number)"
}

private func sortKey(_ album: AppleAlbum) -> (Int, Int, Int, String) {
	(album.is_same_recording ? 0 : 1, album.track_number.isEmpty ? 1 : 0, album.disc_count > 1 ? 1 : 0, album.release_date)
}

@MainActor
func originalAlbum(from choices: [AppleAlbum], videoTitle video_title: String, title: String, artist: String) async throws -> AppleAlbum? {
	guard isOriginalVersion(videoTitle: video_title, title: title, artist: artist) else {
		return nil
	}
	let albums = choices.filter(\.is_same_recording)
	return try await chooseAlbum(from: albums, artist: artist) {
		try await modelAlbum(from: albums, title: title, artist: artist)
	}
}

// A file can be cut or have an intro, so a length that fits nothing says nothing
func fitsOnlyOtherRecording(_ seconds: Double, _ albums: [AppleAlbum]) -> Bool {
	let fitting = albums.filter { album in album.seconds.map { abs($0 - seconds) <= 2 } ?? false }
	return !fitting.isEmpty && !fitting.contains(where: \.is_same_recording)
}

// An empty album is easier to notice than a wrong one, so the rules and the model must agree
@MainActor
func chooseAlbum(
	from albums: [AppleAlbum],
	artist: String,
	ask_model: () async throws -> AppleAlbum?
) async throws -> AppleAlbum? {
	let originals = albums.filter { !isCollection($0, artist: artist) }
	guard let earliest = originals.min(by: { sortKey($0) < sortKey($1) }) else {
		return nil
	}
	if !albums.allSatisfy({ isSameAlbum($0.name, earliest.name) }) {
		guard let choice = try await ask_model(), isSameAlbum(choice.name, earliest.name) else {
			return nil
		}
	}
	return plainEdition(of: earliest.name, in: originals)
}

// Apple adds "(Live)" to album names where the site often has it only in the song title
func matchingAlbum(named name: String, title: String, in albums: [AppleAlbum]) -> AppleAlbum? {
	let name_words = recordingWords(name)
	let title_words = recordingWords(title)
	let live_words: Set = title_words.contains("live") ? ["acoustic", "unplugged", "concert", "session"] : []
	let same_words = albums.filter { recordingWords($0.name) == name_words }
	let words_from_title = albums.filter {
		let words = recordingWords($0.name)
		let added = words.subtracting(name_words)
		return words.isSuperset(of: name_words)
			&& !added.isDisjoint(with: title_words)
			&& added.isSubset(of: title_words.union(live_words))
	}
	return albums.first { matchKey($0.name) == matchKey(name) }
		?? plainEdition(of: name, in: same_words)
		?? plainEdition(of: name, in: words_from_title)
}

func editions(of name: String, in albums: [AppleAlbum]) -> [AppleAlbum] {
	albums.filter { isSameAlbum($0.name, name) }
}

private func plainEdition(of name: String, in albums: [AppleAlbum]) -> AppleAlbum? {
	editions(of: name, in: albums).min { $0.name.count < $1.name.count }
}

@Generable
private struct AlbumChoice {
	@Guide(description: "The number of the chosen album in the list")
	var number: Int
}

func modelAlbum(from albums: [AppleAlbum], title: String, artist: String) async throws -> AppleAlbum? {
	guard SystemLanguageModel.default.isAvailable else {
		return nil
	}
	let choices = Array(albums.prefix(20))
	let list = choices.enumerated().map { index, album in
		"\(index + 1). \(album.name) (album by \(album.artist)), released \(album.release_date), \(album.disc_count) discs"
	}
	let session = LanguageModelSession(
		instructions: "Pick the original studio album on which the song first came out. Prefer the earliest album. Do not pick a single or an EP. Avoid collections such as greatest hits, box sets, soundtracks and live albums, unless there is nothing else."
	)
	let answer = try await session.respond(
		to: "Song: \(title) by \(artist)\nAlbums:\n\(list.joined(separator: "\n"))",
		generating: AlbumChoice.self,
		options: GenerationOptions(temperature: 0)
	).content
	return choices.indices.contains(answer.number - 1) ? choices[answer.number - 1] : nil
}

// The title clean-up can drop a word such as "live", but the studio album is wrong for that recording
func isOriginalVersion(videoTitle video_title: String, title: String, artist: String) -> Bool {
	recordingWords(video_title).isSubset(of: recordingWords("\(artist) \(title)")) && !hasVersionNote(title)
}

private func hasVersionNote(_ title: String) -> Bool {
	recordingWords(title) != recordingWords(withoutVersionNotes(title))
}

// Titles with the same key get the same search result, such as with and without the guests
func searchKey(title: String, artist: String) -> String {
	let words = recordingWords(title).sorted().joined(separator: " ")
	return [trimmed(artist), trimmed(withoutCredits(title)), words].joined(separator: "\n").lowercased()
}

private func recordingWords(_ text: String) -> Set<String> {
	let words = text.lowercased().matches(of: /\b(live|unplugged|acoustic|demo|session|concert)s?\b/).map { String($0.1) }
	return versionWords(text).union(words)
}

private func withoutCredits(_ title: String) -> String {
	title
		.replacing(/(?i)\s*[\(\[][^\)\]]*\b(feat|ft|featuring|remaster(ed)?)\b[^\)\]]*[\)\]]/, with: "")
		.replacing(/(?i)\s+[-–—]\s+[^-–—]*\bremaster(ed)?\b.*$/, with: "")
}

private func isCollection(_ album: AppleAlbum, artist: String) -> Bool {
	album.name.contains(/(?i) - (single|ep)$/)
		|| album.name.contains(/(?i)\b(greatest|best|essentials?|hits|collection|anthology|gold|ultimate|definitive|singles|box set|soundtrack|live|unplugged|remix(es)?)\b/)
		|| matchKey(album.artist) != matchKey(artist)
}

private func isSameAlbum(_ name: String, _ other: String) -> Bool {
	matchKey(withoutVersionNotes(name)) == matchKey(withoutVersionNotes(other))
}
