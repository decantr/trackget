import AppKit
import Foundation
import Observation

enum AudioFormat: String, CaseIterable, Identifiable {
	case opus, m4a, mp3
	var id: String { rawValue }

	var label: String {
		switch self {
		case .opus: "Opus"
		case .m4a: "M4A"
		case .mp3: "MP3 (re-encode)"
		}
	}

	// Picks the stream that already has the wanted codec, so yt-dlp copies the audio instead of re-encoding it
	var arguments: [String] {
		switch self {
		case .opus: ["-f", "ba[acodec^=opus]/ba/b", "--audio-format", "best"]
		case .m4a: ["-f", "ba[acodec^=mp4a]/ba/b", "--audio-format", "aac>m4a/mp3>mp3/m4a"]
		case .mp3: ["-f", "ba[acodec^=mp3]/ba/b", "--audio-format", "mp3"]
		}
	}
}

@MainActor
@Observable
final class Model {
	var url = "" {
		didSet {
			if saved_file != nil && url != oldValue {
				clearTrack()
			}
		}
	}
	var track = Track()

	var busy = false
	var progress: Double?
	var status = ""
	var log = ""
	var saved_file: URL?
	var installed_version = ""
	var latest_version: String?
	var was_ytdlp_checked = false
	var has_missing_tools = false
	var app_update: AppRelease?
	var update_declined = false
	let genres: GenreList

	init(genres: GenreList) {
		self.genres = genres
	}

	func followFile(_ old_file: URL, to new_file: URL) {
		if let saved_file, isSameFile(saved_file, old_file) {
			self.saved_file = new_file
		}
	}

	var update_available: Bool {
		guard let latest_version, !installed_version.isEmpty else {
			return false
		}
		return installed_version.compare(latest_version, options: .numeric) == .orderedAscending
	}

	var is_ytdlp_ready: Bool { !installed_version.isEmpty && !update_available }

	var ytdlp_action: String? {
		guard was_ytdlp_checked else {
			return nil
		}
		if has_missing_tools {
			return "Install missing tools"
		}
		if installed_version.isEmpty {
			return "Reinstall yt-dlp"
		}
		guard let latest_version else {
			return "Update yt-dlp"
		}
		return update_available ? "Update yt-dlp to \(latest_version)" : nil
	}

	var should_offer_update: Bool { !update_declined && (update_available || app_update != nil) }

	var can_download: Bool { !busy && !trimmed(url).isEmpty && track.is_complete }

	private func clearTrack() {
		track = Track()
		saved_file = nil
		status = ""
	}

	func prepareTools() async {
		do {
			try Tools.checkLayout()
		} catch {
			appendLog("!! Could not check the tools folder: \(error.localizedDescription)")
		}
		let missing = Tools.missing
		guard !missing.isEmpty else {
			return
		}
		await work("Installing tools") {
			for tool in missing {
				self.status = "Installing \(tool.name)…"
				if tool.name == Tools.ytdlp.name {
					try await Tools.install(Tools.ytDlpRelease(Tools.latestYtDlpVersion()))
				} else {
					try await Tools.install(tool)
				}
			}
			self.status = "Tools installed"
		}
	}

	func repairTools() async {
		if has_missing_tools {
			await prepareTools()
			await checkYtDlpVersion()
		} else {
			await updateYtDlp()
		}
	}

	func checkAppUpdate() async {
		do {
			app_update = try await Updater.latestRelease()
			if let app_update {
				appendLog("== TrackGet \(app_update.version) is available (installed \(Updater.current_version))")
			}
		} catch {
			appendLog("!! TrackGet update check failed: \(error.localizedDescription)")
		}
	}

	func installAppUpdate() async {
		guard let app_update else {
			return
		}
		var staged = false
		await work("Updating TrackGet to \(app_update.version)") {
			try await Updater.stage(app_update, log: self.appendLog)
			staged = true
		}
		if staged {
			NSApplication.shared.terminate(nil)
		}
	}

	// yt-dlp -U refuses to update the folder build, so updates re-download the release instead
	func updateYtDlp() async {
		await work("Updating yt-dlp") {
			let version = try await Tools.latestYtDlpVersion()
			self.status = "Downloading yt-dlp \(version)…"
			try await Tools.install(Tools.ytDlpRelease(version))
			self.status = await self.readYtDlpVersions()
		}
	}

	// Background checks must not overwrite the status of a running look-up or download
	func checkYtDlpVersion() async {
		has_missing_tools = !Tools.missing.isEmpty
		// The status already says why the install failed
		guard !has_missing_tools else {
			was_ytdlp_checked = true
			return
		}
		was_ytdlp_checked = false
		let text = await readYtDlpVersions()
		if !busy {
			status = text
		}
	}

	private func readYtDlpVersions() async -> String {
		defer { was_ytdlp_checked = true }
		let version: String
		do {
			version = try await toolVersion(Tools.path("yt-dlp"))
		} catch {
			installed_version = ""
			appendLog("!! yt-dlp did not start: \(error.localizedDescription)")
			return "yt-dlp did not start, see log"
		}
		installed_version = version

		do {
			latest_version = try await Tools.latestYtDlpVersion()
		} catch {
			appendLog("!! Version check failed: \(error.localizedDescription)")
			return "yt-dlp \(version) (could not check for updates)"
		}

		return update_available
			? "yt-dlp \(latest_version ?? "") is available (installed \(version))"
			: "yt-dlp \(version) is up to date"
	}

	func lookUp() async {
		await work("Looking up") {
			let track = try await self.lookUpTrack(trimmed(self.url))
			self.track = track
			self.status = "Found \"\(track.artist) - \(track.title)\""
				+ (track.chapter_count > 1 ? ", \(track.chapter_count) chapters" : "")
		}
	}

	private func lookUpTrack(_ address: String) async throws -> Track {
		var fields: [String: String] = [:]
		let status = try await runProcess(
			Tools.path("yt-dlp"),
			[
				"--skip-download", "--no-playlist", "--no-warnings",
				"--print", "[track] %(track)s",
				"--print", "[artist] %(artist)s",
				"--print", "[artists] %(artists)j",
				"--print", "[video_title] %(title)s",
				"--print", "[uploader] %(uploader,channel)s",
				"--print", "[album] %(album)s",
				"--print", "[genre] %(genres.0,genre)s",
				"--print", "[year] %(release_year,upload_date>%Y)s",
				"--print", "[chapters] %(chapters)j",
				address,
			]
		) { line in
			if let match = line.firstMatch(of: /^\[(track|artist|artists|video_title|uploader|album|genre|year|chapters)\] (.*)$/) {
				fields[String(match.1)] = clean(String(match.2))
			} else {
				appendLog(line)
			}
		}

		guard status == 0, fields["video_title"]?.isEmpty == false else {
			throw ShellError(message: "Look up failed, see log")
		}

		let resolved = await findTrack(fields)
		let guess = resolved.guess
		var track = Track()
		track.title = guess.title
		track.artist = guess.artist
		track.artists = guess.artists.joined(separator: "; ")
		let site_album = fields["album"] ?? ""
		let found = site_album.isEmpty
			? await findAlbum(resolved, video_title: fields["video_title"] ?? "")
			: matchingAlbum(named: site_album, title: guess.title, in: resolved.albums)
		track.album_choices = resolved.albums
		track.year = fields["year"] ?? ""
		track.useAlbum(found, named: site_album.isEmpty ? nil : site_album)
		if !site_album.isEmpty {
			track.year = fields["year"] ?? ""
		}
		track.genre = genres.matched(resolved.genre ?? fields["genre"] ?? "")
		let chapters = decodeChapters(fields["chapters"] ?? "")
		track.chapter_count = chapters.count
		track.parts = chapters.count < 2 ? [] : chapters.map { chapter in
			let part = guessPart(chapterTitle: chapter.title ?? "", artist: guess.artist)
			return Part(start_text: clockTime(chapter.start_time), title: part.title, artist: part.artist, featured: part.featured)
		}
		return track
	}

	// A failed search must not fail the look-up
	private func findTrack(_ fields: [String: String]) async -> ResolvedTrack {
		let video_title = fields["video_title"] ?? ""
		let uploader = fields["uploader"] ?? ""
		let metadata = metadataTrack(fields)
		let guess = metadata ?? guessTrack(videoTitle: video_title, uploader: uploader)
		do {
			if metadata != nil {
				let match = try await appleMatch(title: guess.title, artist: guess.artist)
				return ResolvedTrack(guess: guess, genre: match?.genre, albums: match?.albums ?? [])
			}
			return try await resolveTrack(guess, find_match: appleMatch) {
				try await modelGuess(videoTitle: video_title, uploader: uploader)
			}
		} catch {
			appendLog("!! Song search failed: \(error.localizedDescription)")
			return ResolvedTrack(guess: guess)
		}
	}

	private func findAlbum(_ track: ResolvedTrack, video_title: String) async -> AppleAlbum? {
		do {
			return try await originalAlbum(from: track.albums, videoTitle: video_title, title: track.guess.title, artist: track.guess.artist)
		} catch {
			appendLog("!! Album search failed: \(error.localizedDescription)")
			return nil
		}
	}

	func download(to folder: URL, format: AudioFormat, remove_non_music: Bool) async {
		guard !busy else {
			return
		}
		saved_file = nil
		track.genre = genres.matched(track.genre)
		await work("Downloading") {
			try await self.saveTrack(self.track, from: trimmed(self.url), to: folder, format: format, remove_non_music: remove_non_music)
		}
	}

	private func saveTrack(_ track: Track, from address: String, to folder: URL, format: AudioFormat, remove_non_music: Bool) async throws {
		let temp_dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("trackget-\(UUID().uuidString)", isDirectory: true)
		defer { try? FileManager.default.removeItem(at: temp_dir) }

		let (source, removed) = try await fetchAudio(from: address, into: temp_dir, format: format, remove_non_music: remove_non_music)
		status = "Tagging…"
		progress = nil
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

		let cover = await fetchCover(track.cover_url, into: temp_dir)
		if track.split_parts {
			try await saveParts(of: track, from: source, cover: cover, removed: removed, to: folder)
			genres.remember(track.genre)
			return
		}
		let target = uniqueFile(in: folder, name: "\(trimmed(track.artist)) - \(trimmed(track.title))", ext: source.pathExtension)
		try await writeAudio(from: source, to: target, tags: track.tags(ext: target.pathExtension), cover: cover, log: appendLog)
		saved_file = target
		genres.remember(track.genre)
		status = "Saved \(target.lastPathComponent)"
	}

	private func fetchCover(_ cover_url: URL?, into folder: URL) async -> URL? {
		guard let cover_url else {
			return nil
		}
		do {
			let file = folder.appendingPathComponent("apple-cover.jpg")
			try await fetchData(cover_url).write(to: file)
			return file
		} catch {
			appendLog("!! Kept the video thumbnail, because the album cover failed: \(error.localizedDescription)")
			return nil
		}
	}

	private func saveParts(of track: Track, from source: URL, cover: URL?, removed: [Chapter], to folder: URL) async throws {
		let starts = track.parts.compactMap(\.start)
		let included = track.parts.indices.filter { track.parts[$0].include }
		var saved = 0
		for (number, index) in included.enumerated() {
			let part = track.parts[index]
			let start = shiftTime(starts[index], removed: removed)
			let end = index + 1 < starts.count ? shiftTime(starts[index + 1], removed: removed) : nil
			if let end, end - start < 1 {
				appendLog("!! Skipped \"\(part.title)\": SponsorBlock removed all of it")
				continue
			}
			status = "Saving part \(number + 1) of \(included.count)…"
			let target = uniqueFile(in: folder, name: "\(trimmed(part.artist)) - \(trimmed(part.title))", ext: source.pathExtension)
			let tags = track.partTags(part, track: track.part_tracks[index], ext: target.pathExtension)
			try await writeAudio(from: source, to: target, tags: tags, cover: cover, range: (start, end), log: appendLog)
			saved_file = target
			saved += 1
		}
		status = "Saved \(saved) of \(included.count) tracks"
	}

	private func fetchAudio(from address: String, into temp_dir: URL, format: AudioFormat, remove_non_music: Bool) async throws -> (URL, [Chapter]) {
		var file_path: String?
		var refused = false
		var removed: [Chapter] = []
		var arguments = [
			"--no-playlist", "--newline", "--progress", "--no-simulate",
			"--progress-template", "download:[progress] %(progress._percent_str)s",
			"--print", "after_move:[file] %(filepath)s",
			"--print", "after_move:[removed] %(sponsorblock_chapters)j",
			"-x", "--audio-quality", "0",
			"--embed-thumbnail", "--convert-thumbnails", "jpg",
			// Chapters and marked non-music sections become suggestions in the Edit tab
			"--embed-chapters", "--sponsorblock-mark", "music_offtopic",
			"-P", temp_dir.path,
			"-o", "audio.%(ext)s",
		]
		arguments += format.arguments
		if remove_non_music {
			arguments += ["--sponsorblock-remove", "music_offtopic"]
		}
		arguments.append(address)

		let status = try await runProcess(Tools.path("yt-dlp"), arguments) { line in
			if line.hasPrefix("[progress] ") {
				let percent = line.dropFirst(11).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
				if let value = Double(percent) {
					self.progress = value / 100
					self.status = "Downloading… \(Int(value))%"
				}
			} else if line.hasPrefix("[file] ") {
				file_path = String(line.dropFirst(7))
			} else if line.hasPrefix("[removed] ") {
				removed = decodeChapters(String(line.dropFirst(10)))
			} else {
				refused = refused || line.contains("HTTP Error 403")
				self.appendLog(line)
			}
		}

		guard status == 0, let file_path else {
			// YouTube refuses some downloads at random, and the same one often works moments later
			throw ShellError(message: refused ? "Download refused (403). Try again in a few seconds" : "yt-dlp failed, see log")
		}
		return (URL(fileURLWithPath: file_path), removed)
	}

	private func work(_ label: String, _ body: @MainActor () async throws -> Void) async {
		busy = true
		progress = nil
		status = "\(label)…"
		appendLog("== \(label)")
		do {
			try await body()
		} catch {
			status = error.localizedDescription
			appendLog("!! \(error.localizedDescription)")
			has_missing_tools = !Tools.missing.isEmpty
		}
		busy = false
	}

	func appendLog(_ line: String) {
		log += line + "\n"
	}
}

func trimmed(_ value: String) -> String {
	value.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func clean(_ value: String) -> String {
	value == "NA" ? "" : trimmed(value)
}

private func metadataTrack(_ fields: [String: String]) -> TrackGuess? {
	let track = fields["track"] ?? ""
	var artists = decodeArtists(fields["artists"] ?? "")
	if artists.isEmpty, let artist = fields["artist"], !artist.isEmpty {
		artists = [artist]
	}
	return track.isEmpty || artists.isEmpty ? nil : trackFromMetadata(track: track, artists: artists)
}

private func decodeArtists(_ json: String) -> [String] {
	guard let list = try? JSONDecoder().decode([String].self, from: Data(json.utf8)) else {
		return []
	}
	return list.filter { !$0.isEmpty }
}
