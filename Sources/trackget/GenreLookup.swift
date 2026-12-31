import Foundation

struct AppleSong: Codable {
	let artistName: String
	let trackName: String
	let primaryGenreName: String?
	var collectionId: Int?
	var collectionName: String?
	var collectionArtistName: String?
	var releaseDate: String?
	var trackNumber: Int?
	var trackCount: Int?
	var discNumber: Int?
	var discCount: Int?
	var artworkUrl100: String?
	var trackTimeMillis: Int?
}

struct AppleMatch: Codable, Equatable {
	let artist: String
	let genre: String?
	var albums: [AppleAlbum] = []
}

func appleMatch(title: String, artist: String) async throws -> AppleMatch? {
	struct Response: Decodable {
		let results: [AppleSong]
	}
	guard !matchKey(title).isEmpty, !matchKey(artist).isEmpty else {
		return nil
	}
	var address = URLComponents(string: "https://itunes.apple.com/search")!
	address.queryItems = [
		URLQueryItem(name: "term", value: "\(artist) \(splitTitle(withoutVersionNotes(title)).first ?? title)"),
		URLQueryItem(name: "media", value: "music"),
		URLQueryItem(name: "entity", value: "song"),
		URLQueryItem(name: "limit", value: "200"),
	]
	let response: Response = try await fetchJSON(address.url!.absoluteString)
	return pickMatch(from: response.results, title: title, artist: artist)
}

struct AlbumReply: Decodable {
	// The first result is the album itself, which has no track name
	private struct Entry: Decodable {
		let song: AppleSong?

		init(from decoder: Decoder) throws {
			song = try? AppleSong(from: decoder)
		}
	}

	private let results: [Entry]
	var songs: [AppleSong] { results.compactMap(\.song) }
}

func appleAlbumTracks(_ collection_id: Int) async throws -> [AppleSong] {
	let reply: AlbumReply = try await fetchJSON("https://itunes.apple.com/lookup?id=\(collection_id)&entity=song&limit=200")
	return reply.songs
}

// The same song can be on many albums with different genres, so the most common one wins
func pickMatch(from songs: [AppleSong], title: String, artist: String) -> AppleMatch? {
	// Later results are mostly collections, which are often in another genre
	let versions = songs.prefix(50).filter { spelling(of: artist, in: $0.artistName) != nil && isRemix($0.trackName) == isRemix(title) }
	let same_song = versions.filter { matchKey(withoutVersionNotes($0.trackName)) == matchKey(withoutVersionNotes(title)) }
	let medleys = versions.filter { !songKeys($0.trackName).isDisjoint(with: songKeys(title)) }
	let matches = same_song.isEmpty ? medleys : same_song
	guard let first = matches.first, let apple_artist = spelling(of: artist, in: first.artistName) else {
		return nil
	}
	let names = matches.compactMap(\.primaryGenreName).filter { !$0.isEmpty && $0 != "Music" }
	var counts: [String: Int] = [:]
	for name in names {
		counts[name, default: 0] += 1
	}
	let highest = counts.values.max()
	// ID3v2.3 separates values with a slash, so "Hip-Hop/Rap" could read as two genres
	let genre = names.first { counts[$0] == highest }?.replacingOccurrences(of: "/", with: " & ")
	return AppleMatch(artist: apple_artist, genre: genre, albums: albumChoices(from: songs, title: title, artist: artist))
}

private func spelling(of artist: String, in found: String) -> String? {
	([found] + splitArtists(found)).first { matchKey($0) == matchKey(artist) }
}

// A remix is often in another genre than the song
func isRemix(_ title: String) -> Bool {
	title.contains(/(?i)\b(re)?mix(es|ed)?\b/)
}

func songKeys(_ title: String) -> Set<String> {
	Set(splitTitle(withoutVersionNotes(title)).map(matchKey).filter { !$0.isEmpty })
}

func withoutVersionNotes(_ title: String) -> String {
	let base = title
		.replacing(/\s*[\(\[][^\)\]]*[\)\]]/, with: "")
		.replacing(/\s+[-–—]\s+.*$/, with: "")
	return trimmed(base).isEmpty ? title : trimmed(base)
}

func matchKey(_ text: String) -> String {
	text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
		.replacing(/^the\s+/, with: "")
		.replacingOccurrences(of: "&", with: "and")
		.filter { $0.isLetter || $0.isNumber }
}
