import Foundation

struct AppleSong: Decodable, Equatable {
	let artistName: String
	let trackName: String
	let primaryGenreName: String?
}

func appleGenre(title: String, artist: String) async throws -> String? {
	struct Response: Decodable {
		let results: [AppleSong]
	}
	guard !matchKey(title).isEmpty, !matchKey(artist).isEmpty else {
		return nil
	}
	var address = URLComponents(string: "https://itunes.apple.com/search")!
	address.queryItems = [
		URLQueryItem(name: "term", value: "\(artist) \(splitTitle(baseTitle(title)).first ?? title)"),
		URLQueryItem(name: "media", value: "music"),
		URLQueryItem(name: "entity", value: "song"),
		URLQueryItem(name: "limit", value: "25"),
	]
	let response: Response = try await fetchJSON(address.url!.absoluteString)
	return pickGenre(from: response.results, title: title, artist: artist)
}

// The same song can be on many albums with different genres, so the most common one wins
func pickGenre(from songs: [AppleSong], title: String, artist: String) -> String? {
	let versions = songs.filter { isSameArtist($0.artistName, artist) && isRemix($0.trackName) == isRemix(title) }
	let same_song = versions.filter { matchKey(baseTitle($0.trackName)) == matchKey(baseTitle(title)) }
	let medleys = versions.filter { !songKeys($0.trackName).isDisjoint(with: songKeys(title)) }
	let names = (same_song.isEmpty ? medleys : same_song).compactMap(\.primaryGenreName).filter { !$0.isEmpty && $0 != "Music" }
	var counts: [String: Int] = [:]
	for name in names {
		counts[name, default: 0] += 1
	}
	let highest = counts.values.max()
	// ID3v2.3 separates values with a slash, so "Hip-Hop/Rap" could read as two genres
	return names.first { counts[$0] == highest }?.replacingOccurrences(of: "/", with: " & ")
}

private func isSameArtist(_ found: String, _ wanted: String) -> Bool {
	let wanted_key = matchKey(wanted)
	return matchKey(found) == wanted_key || splitArtists(found).contains { matchKey($0) == wanted_key }
}

// A remix is often in another genre than the song
private func isRemix(_ title: String) -> Bool {
	title.contains(/(?i)\b(re)?mix\b/)
}

private func songKeys(_ title: String) -> Set<String> {
	Set(splitTitle(baseTitle(title)).map(matchKey).filter { !$0.isEmpty })
}

// Drops version notes, such as "(feat. X)", "[Live]" and " - Remastered 2009"
private func baseTitle(_ title: String) -> String {
	let base = title
		.replacing(/\s*[\(\[][^\)\]]*[\)\]]/, with: "")
		.replacing(/\s+[-–—]\s+.*$/, with: "")
	return trimmed(base).isEmpty ? title : trimmed(base)
}

private func matchKey(_ text: String) -> String {
	text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
		.replacing(/^the\s+/, with: "")
		.replacingOccurrences(of: "&", with: "and")
		.filter { $0.isLetter || $0.isNumber }
}
