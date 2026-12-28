import Foundation
import FoundationModels

struct ResolvedTrack: Equatable {
	var guess: TrackGuess
	var genre: String?
	var albums: [AppleAlbum] = []
}

// The rules keep medleys and live notes that the model drops, so the model only helps when Apple does not know the rules' result
@MainActor
func resolveTrack(
	_ guess: TrackGuess,
	find_match: (_ title: String, _ artist: String) async throws -> AppleMatch?,
	ask_model: () async throws -> TrackGuess?
) async throws -> ResolvedTrack {
	var track = guess
	var match = try await find_match(guess.title, guess.artist)
	if match == nil, let named = try await ask_model() {
		track = named
		match = try await find_match(named.title, named.artist)
	}
	guard let match else {
		return ResolvedTrack(guess: guess)
	}
	track.artist = match.artist
	return ResolvedTrack(guess: track, genre: match.genre, albums: match.albums)
}

@Generable
private struct NamedSong {
	@Guide(description: "The performing artist or band, without guests")
	var artist: String
	@Guide(description: "The song title only, without notes such as Official Video, Live, year, place or Lyrics")
	var title: String
}

func modelGuess(videoTitle video_title: String, uploader: String) async throws -> TrackGuess? {
	guard SystemLanguageModel.default.isAvailable else {
		return nil
	}
	let session = LanguageModelSession(
		instructions: "Find the performing artist and the song title in the title of a music video. The channel name is only a hint and is often a fan."
	)
	let answer = try await session.respond(
		to: "Video title: \(video_title)\nChannel: \(uploader)",
		generating: NamedSong.self,
		options: GenerationOptions(temperature: 0)
	).content
	return trackFromModel(title: answer.title, artist: answer.artist, videoTitle: video_title)
}

func trackFromModel(title: String, artist: String, videoTitle video_title: String) -> TrackGuess? {
	// Without this word a cover or remix would match the original song
	guard versionWords(video_title).isSubset(of: versionWords("\(artist) \(title)")) else {
		return nil
	}
	let is_live = /(?i)\blive\b/
	let needs_live_note = video_title.contains(is_live) && !title.contains(is_live) && !artist.contains(is_live)
	return trackFromMetadata(
		track: trimmed(title) + (needs_live_note ? " (Live)" : ""),
		artists: [trimmed(artist)] + bracketedGuests(video_title)
	)
}

func versionWords(_ text: String) -> Set<String> {
	Set(text.lowercased().matches(of: /\b(cover|remix|mix|karaoke|instrumental)(s|ed|es)?\b/).map { String($0.1) })
}
