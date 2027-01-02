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

enum LookupStage {
	case list, song, details
}

// YouTube refuses some downloads at random, and the same one often works moments later
struct DownloadRefused: LocalizedError {
	var errorDescription: String? { "Download refused (403). Try again in a few seconds" }
}

struct AgeRestricted: LocalizedError {
	static let label = "Age-restricted"
	var errorDescription: String? { "Age-restricted: YouTube plays this only when signed in, so a retry does not help" }
}

@MainActor
@Observable
final class Model {
	typealias RunYtDlp = @MainActor ([String], (String) -> Void) async throws -> Int32

	var url = "" {
		didSet {
			if url != oldValue {
				existing_file = nil
			}
			if url != oldValue && (saved_file != nil || list != nil) {
				clearTrack()
			}
		}
	}
	// For an album, this holds the details that all its songs share
	var track = Track() {
		didSet {
			if track.album != oldValue.album || track.parts_album_artist != oldValue.parts_album_artist {
				list?.checkSkippedAgain()
			}
			if track.title != oldValue.title || track.artist != oldValue.artist || track.split_parts != oldValue.split_parts {
				existing_file = nil
			}
		}
	}
	var list: SongList?
	var lookup_stage: LookupStage?

	var busy = false
	var can_stop = false
	var progress: Double?
	var status = ""
	var log = ""
	var saved_file: URL?
	// A single song that the folder already has, so the app offers to replace it
	var existing_file: URL?
	var installed_version = ""
	var latest_version: String?
	var was_ytdlp_checked = false
	var has_missing_tools = false
	var app_update: AppRelease?
	var update_declined = false
	let genres: GenreList
	private let lock: WriteLock
	@ObservationIgnored var file_changed: (URL, URL) async -> Void = { _, _ in }
	@ObservationIgnored var file_replaced: (URL, URL) async -> Void = { _, _ in }
	@ObservationIgnored private var stop_requested = false
	@ObservationIgnored private var search_failed = false
	@ObservationIgnored private var failed_covers = 0
	private let limit: AppleLimit
	private let cache: AppleCache
	@ObservationIgnored private let retry_waits: [Duration]
	@ObservationIgnored private let run_ytdlp: RunYtDlp
	@ObservationIgnored private let find_match: (String, String) async throws -> AppleMatch?
	@ObservationIgnored private let find_tracks: (Int) async throws -> [AppleSong]
	@ObservationIgnored private let fetch_cover: (URL) async throws -> Data
	@ObservationIgnored private let trash: (URL) throws -> Void

	init(
		genres: GenreList,
		lock: WriteLock = WriteLock(),
		limit: AppleLimit = AppleLimit(),
		cache: AppleCache = AppleCache(),
		retry_waits: [Duration] = [.seconds(2), .seconds(5), .seconds(10)],
		run_ytdlp: @escaping RunYtDlp = { try await runProcess(Tools.path("yt-dlp"), $0, onLine: $1) },
		find_match: @escaping (String, String) async throws -> AppleMatch? = { try await appleMatch(title: $0, artist: $1) },
		find_tracks: @escaping (Int) async throws -> [AppleSong] = appleAlbumTracks,
		fetch_cover: @escaping (URL) async throws -> Data = fetchData,
		trash: @escaping (URL) throws -> Void = moveToTrash
	) {
		self.genres = genres
		self.lock = lock
		self.limit = limit
		self.cache = cache
		self.retry_waits = retry_waits
		self.run_ytdlp = run_ytdlp
		self.find_match = find_match
		self.find_tracks = find_tracks
		self.fetch_cover = fetch_cover
		self.trash = trash
	}

	func followFile(_ old_file: URL, to new_file: URL) {
		if let saved_file, isSameFile(saved_file, old_file) {
			self.saved_file = new_file
		}
		if let existing_file, old_file != new_file, isSameFile(existing_file, old_file) {
			self.existing_file = nil
		}
		for index in list?.songs.indices ?? 0..<0 {
			if let file = list?.songs[index].saved?.file, isSameFile(file, old_file) {
				list?.songs[index].saved?.file = new_file
			}
		}
	}

	var can_change_files: Bool { !busy && !lock.is_held }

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

	var can_download: Bool {
		guard !busy, !trimmed(url).isEmpty else {
			return false
		}
		guard let list else {
			return track.is_complete && !isListAddress(url)
		}
		return list.is_complete && (list.kind == .playlist || !trimmed(track.album).isEmpty)
	}

	private func clearTrack() {
		track = Track()
		list = nil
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
			let address = trimmed(self.url)
			let old_track = self.track
			let old_list = self.list
			defer { self.lookup_stage = nil }
			do {
				if isListAddress(address) {
					try await self.lookUpList(address)
				} else {
					self.list = nil
					try await self.lookUpTrack(address)
					self.status = "Found \"\(self.track.artist) - \(self.track.title)\""
						+ (self.track.chapter_count > 1 ? ", \(self.track.chapter_count) chapters" : "")
						+ self.missing_details
				}
			} catch {
				self.track = old_track
				self.list = old_list
				throw error
			}
		}
	}

	private func lookUpList(_ address: String) async throws {
		lookup_stage = .list
		status = "Reading the song list…"
		track = Track()
		list = SongList(kind: listKind(of: address))
		let arguments = [
			"--flat-playlist", "--lazy-playlist", "--no-warnings",
			"--print", "[song] %(.{url,title,uploader,channel,duration,playlist_title,playlist_id})j",
			address,
		]
		var found = SongList(kind: .playlist)
		let exit_code = try await run_ytdlp(arguments) { line in
			if line.hasPrefix("[song] "), let entry = try? JSONDecoder().decode(ListEntry.self, from: Data(line.dropFirst(7).utf8)) {
				found.add(entry)
				// Drawing the list after each song makes a long list slow
				if found.songs.count.isMultiple(of: 100) {
					list = found
				}
			} else {
				appendLog(line)
			}
		}
		guard !found.songs.isEmpty else {
			throw ShellError(message: "No songs found in this list, see log")
		}
		found.is_incomplete = exit_code != 0
		list = found
		if found.kind == .album {
			await lookUpAlbum()
		}
		status = "Found \"\(found.title)\", \(found.songs.count) songs"
			+ (found.is_incomplete ? ". Some songs can be missing, see log" : "")
			+ missing_details
	}

	private var missing_details: String {
		if stop_requested {
			return ". Stopped before all details were found"
		}
		let is_album_incomplete = list?.kind == .album && list?.has_details == false
		return search_failed || is_album_incomplete ? ". Some details did not load, see log" : ""
	}

	func checkSkippedAgain() {
		existing_file = nil
		list?.checkSkippedAgain()
	}

	func setListKind(_ kind: ListKind) async {
		list?.setKind(kind)
		guard kind == .album else {
			return
		}
		if list?.has_details == true {
			list?.useSpelling(of: track.artist)
			return
		}
		await work("Finding album details") {
			await self.lookUpAlbum()
			self.lookup_stage = nil
			self.status = "Found \"\(self.track.album)\"" + self.missing_details
		}
	}

	// The songs can still download when the first one does not open
	private func lookUpAlbum() async {
		guard let list, list.songs.contains(where: \.include) else {
			return
		}
		let old_track = track
		do {
			try await lookUpFirstSong(of: list)
			self.list?.useSpelling(of: track.artist)
			fillAlbumNames()
			let found = track
			track.keepEdits(of: old_track, since: list.found_details)
			self.list?.found_details = found
		} catch {
			search_failed = true
			appendLog("!! Album look up failed: \(error.localizedDescription)")
			fillAlbumNames()
			if list.found_details.album.isEmpty {
				self.list?.found_details = track
			}
		}
		await findPlaces()
		self.list?.has_details = !search_failed
	}

	private func lookUpFirstSong(of list: SongList) async throws {
		// Each song page takes seconds, so an album with many restricted songs must not try them all
		for song in list.songs.filter(\.include).prefix(3) {
			do {
				try await lookUpTrack(song.entry.url)
				return
			} catch is AgeRestricted {
				markAgeRestricted(song)
			}
		}
		throw AgeRestricted()
	}

	private func fillAlbumNames() {
		if trimmed(track.album).isEmpty {
			track.useAlbum(nil, named: list?.title)
		}
		if trimmed(track.album_artist).isEmpty {
			track.album_artist = trimmed(track.artist).isEmpty ? list?.songs.first(where: \.include)?.artist ?? "" : track.artist
		}
	}

	func useListAlbum(_ choice: AppleAlbum?) async {
		track.useAlbum(choice)
		fillAlbumNames()
		await work("Finding track numbers") {
			await self.findPlaces()
			self.list?.has_details = !self.search_failed
			self.status = (self.list?.has_places == true ? "Track numbers from \"\(self.track.album)\"" : "Track numbers follow the list")
				+ self.missing_details
		}
	}

	private func findPlaces() async {
		list?.setPlaces(nil)
		guard let album = track.apple_album, let id = album.collection_id, let titles = list?.songs.map(\.title) else {
			return
		}
		do {
			if !cache.hasTracks(of: id) {
				try await waitForApple()
			}
			let tracks = try await cache.tracks(of: id, find: find_tracks)
			let places = albumPlaces(of: titles, in: tracks, album: album.name)
			if places == nil {
				appendLog("!! The songs do not fit Apple's \"\(album.name)\", so track numbers follow the list")
			}
			list?.setPlaces(places)
		} catch {
			search_failed = true
			appendLog("!! Track number search failed: \(error.localizedDescription)")
		}
	}

	private func lookUpTrack(_ address: String) async throws {
		lookup_stage = .song
		status = "Reading the song page…"
		var fields: [String: String] = [:]
		let arguments = ["--skip-download", "--no-playlist", "--no-warnings"] + metadataArguments() + [
			"--print", "[duration] %(duration)s",
			"--print", "[formats] %(formats.:.{acodec,vcodec,asr,filesize,filesize_approx})j",
			address,
		]
		var reason: String?
		let exit_code = try await run_ytdlp(arguments) { line in
			if !readField(line, into: &fields) {
				reason = ytdlpError(line) ?? reason
				appendLog(line)
			}
		}

		guard exit_code == 0, fields["video_title"]?.isEmpty == false else {
			if isAgeRestricted(reason) {
				throw AgeRestricted()
			}
			throw ShellError(message: "Look up failed, see log")
		}

		lookup_stage = .details
		status = "Searching for album and genre…"
		track = pageTrack(fields, guess: pageGuess(fields))
		track = await detailedTrack(fields)
	}

	private func detailedTrack(_ fields: [String: String], named: TrackGuess? = nil) async -> Track {
		let resolved = await findTrack(fields, named: named)
		let guess = resolved.guess
		var track = pageTrack(fields, guess: guess)
		let site_album = fields["album"] ?? ""
		let found = site_album.isEmpty
			? await findAlbum(resolved, video_title: fields["video_title"] ?? "")
			: matchingAlbum(named: site_album, title: guess.title, in: resolved.albums)
		track.album_choices = resolved.albums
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
	private func findTrack(_ fields: [String: String], named: TrackGuess?) async -> ResolvedTrack {
		let video_title = fields["video_title"] ?? ""
		let uploader = fields["uploader"] ?? ""
		let guess = named ?? pageGuess(fields)
		do {
			if named != nil || metadataTrack(fields) != nil {
				let match = try await searchApple(title: guess.title, artist: guess.artist)
				return ResolvedTrack(guess: guess, genre: match?.genre, albums: match?.albums ?? [])
			}
			return try await resolveTrack(guess, find_match: searchApple) {
				try await modelGuess(videoTitle: video_title, uploader: uploader)
			}
		} catch {
			search_failed = true
			appendLog("!! Song search failed: \(error.localizedDescription)")
			return ResolvedTrack(guess: guess)
		}
	}

	private func searchApple(title: String, artist: String) async throws -> AppleMatch? {
		if !cache.hasMatch(title: title, artist: artist) {
			try await waitForApple()
		}
		return try await cache.match(title: title, artist: artist, search: find_match)
	}

	private func waitForApple() async throws {
		let old_status = status
		let could_stop = can_stop
		defer { can_stop = could_stop }
		let has_turn = await limit.waitForTurn(shouldStop: { stop_requested }) { reason in
			status = reason
			can_stop = true
		}
		guard has_turn else {
			throw ShellError(message: "Stopped before the search")
		}
		status = old_status
	}

	private func findAlbum(_ track: ResolvedTrack, video_title: String) async -> AppleAlbum? {
		do {
			return try await originalAlbum(from: track.albums, videoTitle: video_title, title: track.guess.title, artist: track.guess.artist)
		} catch {
			search_failed = true
			appendLog("!! Album search failed: \(error.localizedDescription)")
			return nil
		}
	}

	func download(to folder: URL, format: AudioFormat, remove_non_music: Bool, replaces_file: Bool = false) async {
		guard !busy else {
			return
		}
		track.genre = genres.matched(track.genre)
		if list != nil {
			await work("Downloading the list") {
				await self.saveList(to: folder, format: format, remove_non_music: remove_non_music)
			}
			return
		}
		saved_file = nil
		await work("Downloading") {
			if !replaces_file, self.findSavedSong(in: folder, ext: format.rawValue) {
				return
			}
			let temp_dir = makeTempFolder()
			defer { try? FileManager.default.removeItem(at: temp_dir) }
			let audio = try await self.fetchAudio(from: trimmed(self.url), into: temp_dir, format: format, remove_non_music: remove_non_music) { state in
				switch state {
				case .downloading(let value):
					self.progress = value
					self.status = "Downloading… \(Int(value * 100))%"
				case .working(let text):
					self.progress = nil
					self.status = text
				default:
					break
				}
			}
			// The download can have another file type than the chosen format
			if !replaces_file, self.findSavedSong(in: folder, ext: audio.file.pathExtension) {
				return
			}
			let old_file = replaces_file ? self.savedSong(in: folder, ext: audio.file.pathExtension) : nil
			self.failed_covers = 0
			let cover = await self.fetchCover(self.track.cover_url)
			defer { cover.map { try? FileManager.default.removeItem(at: $0) } }
			if old_file != nil, cover == nil, self.track.cover_url != nil {
				throw ShellError(message: "Not replaced, because the album cover did not load")
			}
			try await self.saveTrack(self.track, from: audio, cover: cover, to: folder)
			if let old_file, let new_file = self.saved_file {
				let name = songFileName(artist: self.track.artist, title: self.track.title)
				let target = try await self.replaceFile(old_file, with: new_file, name: name)
				self.saved_file = target
				self.status = "Replaced \(target.lastPathComponent)"
			}
			self.existing_file = nil
			if self.failed_covers > 0 {
				self.status += ", no album cover"
			}
		}
	}

	func replaceQuestion(for old_file: URL, format: AudioFormat) async -> String {
		let stream = format.stream(in: track.streams)
		let size = stream.flatMap { format.expectedSize(of: $0, duration: track.duration) }
		let new_details = audioDetails(date: .now, size: size.map { "about \(fileSize($0))" }, sample_rate: stream?.asr)
		return await """
			Current
			\(old_file.lastPathComponent)
			\(fileDetails(old_file))

			New
			\(songFileName(artist: track.artist, title: track.title)).\(old_file.pathExtension)
			\(new_details)

			The current file moves to the Trash when the new one is ready.
			"""
	}

	private func listFolder(_ list: SongList, in folder: URL) -> URL {
		list.kind == .album ? albumFolder(in: folder, artist: track.parts_album_artist, album: track.album) : folder
	}

	func checkSaved(in folder: URL, format: AudioFormat) {
		guard !busy else {
			return
		}
		guard let list else {
			// The last download can have found a file of another type than the chosen format
			existing_file = savedSong(in: folder, ext: format.rawValue) ?? existing_file
			return
		}
		existing_file = nil
		let song_folder = SongFolder(listFolder(list, in: folder), ext: format.rawValue)
		let names = list.songs.map { songFileName(artist: $0.artist, title: $0.title) }
		let own_files = list.songs.compactMap(\.saved?.file)
		for (index, song) in list.songs.enumerated() where song.state == .waiting {
			if song_folder.existingSong(name: names[index], other_names: names, own_files: own_files) != nil {
				setState(.skipped, of: song.id)
			}
		}
	}

	// Parts have their own names, so the name of the whole song says nothing about them
	private func savedSong(in folder: URL, ext: String) -> URL? {
		let file = folder.appendingPathComponent("\(songFileName(artist: track.artist, title: track.title)).\(ext)")
		return !track.split_parts && FileManager.default.fileExists(atPath: file.path) ? file : nil
	}

	private func findSavedSong(in folder: URL, ext: String) -> Bool {
		guard let file = savedSong(in: folder, ext: ext) else {
			return false
		}
		saved_file = file
		existing_file = file
		progress = nil
		status = "Already saved: \(file.lastPathComponent)"
		return true
	}

	var is_saving_list: Bool { progress != nil && list != nil }

	func stop() {
		stop_requested = true
		status = is_saving_list ? "Stopping after this song…" : "Stopping…"
	}

	private func saveList(to folder: URL, format: AudioFormat, remove_non_music: Bool) async {
		can_stop = true
		defer {
			can_stop = false
			progress = nil
		}
		let waiting = list?.waiting ?? []
		failed_covers = 0
		var album_cover: URL?
		defer { album_cover.map { try? FileManager.default.removeItem(at: $0) } }
		var saved = 0
		var skipped = 0
		for (number, song) in waiting.enumerated() where !stop_requested {
			progress = Double(number) / Double(waiting.count)
			status = "Downloading \(number + 1) of \(waiting.count): \(song.title)…"
			do {
				if try await saveSong(song, album_cover: &album_cover, to: folder, format: format, remove_non_music: remove_non_music) {
					setState(.saved, of: song.id)
					saved += 1
				} else {
					setState(.skipped, of: song.id)
					skipped += 1
				}
			} catch is AgeRestricted {
				markAgeRestricted(song)
			} catch {
				appendLog("!! \(song.title): \(error.localizedDescription)")
				setState(.failed(error is DownloadRefused ? "Refused (403)" : error.localizedDescription), of: song.id)
			}
		}
		let undecided = list?.kind == .playlist ? list?.songs.count(where: \.needs_album_choice) ?? 0 : 0
		status = "Saved \(saved) of \(waiting.count) songs"
			+ (skipped > 0 ? ", \(skipped) already in the folder" : "")
			+ (stop_requested ? ", stopped" : "")
			+ (undecided > 0 ? ", choose an album for \(undecided)" : "")
			+ (failed_covers > 0 ? ", no album cover for \(failed_covers)" : "")
			+ (search_failed && !stop_requested ? ". Some details did not load, see log" : "")
	}

	// Returns false when the folder already has the song
	private func saveSong(_ song: ListSong, album_cover: inout URL?, to folder: URL, format: AudioFormat, remove_non_music: Bool) async throws -> Bool {
		guard let list, let index = list.songs.firstIndex(where: { $0.id == song.id }) else {
			return false
		}
		let target_folder = listFolder(list, in: folder)
		let own_files = list.songs.compactMap(\.saved?.file)
		let other_names = list.songs.filter { $0.id != song.id }.map { songFileName(artist: $0.artist, title: $0.title) }
		let list_name = songFileName(artist: song.artist, title: song.title)
		if !list.replaces_files, SongFolder(target_folder, ext: format.rawValue).existingSong(name: list_name, other_names: other_names, own_files: own_files) != nil {
			return false
		}
		let temp_dir = makeTempFolder()
		defer { try? FileManager.default.removeItem(at: temp_dir) }
		setState(.downloading(0), of: song.id)
		let audio = try await fetchAudio(from: song.entry.url, into: temp_dir, format: format, remove_non_music: remove_non_music) { state in
			setState(state, of: song.id)
		}

		setState(.working("Tagging…"), of: song.id)
		let named = song.is_edited ? TrackGuess(artist: trimmed(song.artist), title: trimmed(song.title)) : nil
		let song_track: Track
		var has_details = true
		if list.kind == .album {
			let guess = named ?? metadataTrack(audio.fields) ?? TrackGuess(artist: song.artist, title: song.title)
			song_track = list.albumTrack(at: index, guess: guess, details: track)
			has_details = list.has_details
		} else {
			let had_failed_search = search_failed
			search_failed = false
			song_track = await detailedTrack(audio.fields, named: named)
			has_details = !search_failed
			search_failed = search_failed || had_failed_search
		}
		// The song page can have other names than the list
		let name = songFileName(artist: song_track.artist, title: song_track.title)
		let old_file = SongFolder(target_folder, ext: audio.file.pathExtension).existingSong(name: name, other_names: other_names, own_files: own_files)
		if old_file != nil, !list.replaces_files {
			return false
		}
		if list.kind == .album, album_cover == nil {
			album_cover = await fetchCover(track.cover_url)
		}
		let song_cover = list.kind == .playlist ? await fetchCover(song_track.cover_url) : nil
		defer { song_cover.map { try? FileManager.default.removeItem(at: $0) } }
		let new_cover = album_cover ?? song_cover
		let has_cover = new_cover != nil || song_track.cover_url == nil
		if old_file != nil, !has_details || !has_cover {
			throw ShellError(message: "Not replaced, because some details did not load")
		}
		try await saveTrack(song_track, from: audio, cover: new_cover, to: target_folder)
		if let old_file, let new_file = saved_file {
			saved_file = try await replaceFile(old_file, with: new_file, name: name)
		}
		self.list?.songs[index].title = song_track.title
		self.list?.songs[index].artist = song_track.artist
		self.list?.songs[index].album = song_track.album
		self.list?.songs[index].saved = saved_file.map {
			// The choices of an album have the track number of its first song
			SavedSong(file: $0, album_choices: list.kind == .playlist ? song_track.album_choices : [], apple_album: song_track.apple_album)
		}
		return true
	}

	private func replaceFile(_ old_file: URL, with new_file: URL, name: String) async throws -> URL {
		do {
			guard !lock.is_held else {
				throw ShellError(message: "Not replaced, because another tab is changing a file")
			}
			try trash(old_file)
		} catch {
			try? FileManager.default.removeItem(at: new_file)
			saved_file = nil
			throw error
		}
		let target = uniqueFile(in: new_file.deletingLastPathComponent(), name: name, ext: new_file.pathExtension, current: new_file)
		if target != new_file {
			try FileManager.default.moveItem(at: new_file, to: target)
		}
		await file_replaced(old_file, target)
		return target
	}

	func useAlbum(_ choice: AppleAlbum?, for id: ListSong.ID) async {
		guard can_change_files, let song = list?.songs.first(where: { $0.id == id }), let file = song.saved?.file else {
			return
		}
		lock.is_held = true
		defer { lock.is_held = false }
		await work("Changing the album of \(song.title)") {
			let cover = try await downloadCover(choice?.cover_url, fetch: self.fetch_cover)
			defer { cover.map { try? FileManager.default.removeItem(at: $0) } }
			try await setTags(albumTags(choice, title: song.title), cover: cover, of: file)
			if let index = self.list?.songs.firstIndex(where: { $0.id == id }) {
				self.list?.songs[index].album = choice?.name ?? ""
				self.list?.songs[index].saved?.apple_album = choice
			}
			self.status = choice.map { "The album of \"\(song.title)\" is now \"\($0.name)\"" } ?? "Removed the album of \"\(song.title)\""
			await self.file_changed(file, file)
		}
	}

	private func markAgeRestricted(_ song: ListSong) {
		appendLog("!! \(song.title): \(AgeRestricted().localizedDescription)")
		setState(.failed(AgeRestricted.label), of: song.id)
		// Retry Failed must not try this song again
		if let index = list?.songs.firstIndex(where: { $0.id == song.id }) {
			list?.songs[index].include = false
		}
	}

	private func setState(_ state: SongState, of id: ListSong.ID) {
		guard let index = list?.songs.firstIndex(where: { $0.id == id }) else {
			return
		}
		list?.songs[index].state = state
	}

	private func saveTrack(_ track: Track, from audio: FetchedAudio, cover: URL?, to folder: URL) async throws {
		let source = audio.file
		if list == nil {
			status = "Tagging…"
			progress = nil
		}
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

		if track.split_parts {
			try await saveParts(of: track, from: source, cover: cover, removed: audio.removed, to: folder)
			genres.remember(track.genre)
			return
		}
		let target = uniqueFile(in: folder, name: songFileName(artist: track.artist, title: track.title), ext: source.pathExtension)
		try await writeAudio(from: source, to: target, tags: track.tags(ext: target.pathExtension), cover: cover, log: appendLog)
		saved_file = target
		genres.remember(track.genre)
		if list == nil {
			status = "Saved \(target.lastPathComponent)"
		}
	}

	private func fetchCover(_ cover_url: URL?) async -> URL? {
		do {
			return try await downloadCover(cover_url, fetch: fetch_cover)
		} catch {
			failed_covers += 1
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
			let target = uniqueFile(in: folder, name: songFileName(artist: part.artist, title: part.title), ext: source.pathExtension)
			let tags = track.partTags(part, track: track.part_tracks[index], ext: target.pathExtension)
			try await writeAudio(from: source, to: target, tags: tags, cover: cover, range: (start, end), log: appendLog)
			saved_file = target
			saved += 1
		}
		status = "Saved \(saved) of \(included.count) tracks"
	}

	private func fetchAudio(
		from address: String,
		into temp_dir: URL,
		format: AudioFormat,
		remove_non_music: Bool,
		on_change: (SongState) -> Void
	) async throws -> FetchedAudio {
		try await retrying(
			after: retry_waits,
			when: { $0 is DownloadRefused && !stop_requested },
			willRetry: {
				appendLog("!! Download refused (403), trying again")
				on_change(.working("Refused, retrying…"))
			}
		) {
			try await fetchAudioOnce(from: address, into: temp_dir, format: format, remove_non_music: remove_non_music, on_change: on_change)
		}
	}

	private func fetchAudioOnce(
		from address: String,
		into temp_dir: URL,
		format: AudioFormat,
		remove_non_music: Bool,
		on_change: (SongState) -> Void
	) async throws -> FetchedAudio {
		var fields: [String: String] = [:]
		var file_path: String?
		var refused = false
		var reason: String?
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
		arguments += metadataArguments(when: "after_move:") + format.arguments
		if remove_non_music {
			arguments += ["--sponsorblock-remove", "music_offtopic"]
		}
		arguments.append(address)

		let exit_code = try await run_ytdlp(arguments) { line in
			if line.hasPrefix("[progress] ") {
				let percent = line.dropFirst(11).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
				if let value = Double(percent) {
					on_change(.downloading(value / 100))
				}
			} else if line.hasPrefix("[file] ") {
				file_path = String(line.dropFirst(7))
			} else if line.hasPrefix("[removed] ") {
				removed = decodeChapters(String(line.dropFirst(10)))
			} else if !readField(line, into: &fields) {
				refused = refused || line.contains("HTTP Error 403")
				reason = ytdlpError(line) ?? reason
				appendLog(line)
			}
		}

		guard exit_code == 0, let file_path else {
			if isAgeRestricted(reason) {
				throw AgeRestricted()
			}
			if refused {
				throw DownloadRefused()
			}
			throw ShellError(message: reason ?? "yt-dlp failed, see log")
		}
		return FetchedAudio(file: URL(fileURLWithPath: file_path), removed: removed, fields: fields)
	}

	private func work(_ label: String, _ body: @MainActor () async throws -> Void) async {
		busy = true
		stop_requested = false
		search_failed = false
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

// "ERROR: [youtube] dQw4w9WgXcQ: Video unavailable" gives "Video unavailable"
func ytdlpError(_ line: String) -> String? {
	guard line.hasPrefix("ERROR: ") else {
		return nil
	}
	return String(line.dropFirst(7)).replacing(/^\[[^\]]+\]\s+([\w\-]{11}:\s+)?/, with: "")
}

func isAgeRestricted(_ reason: String?) -> Bool {
	reason?.contains("confirm your age") == true
}

private struct FetchedAudio {
	let file: URL
	let removed: [Chapter]
	let fields: [String: String]
}

private func makeTempFolder() -> URL {
	FileManager.default.temporaryDirectory.appendingPathComponent("trackget-\(UUID().uuidString)", isDirectory: true)
}

private func metadataArguments(when moment: String = "") -> [String] {
	[
		"[track] %(track)s",
		"[artist] %(artist)s",
		"[artists] %(artists)j",
		"[video_title] %(title)s",
		"[uploader] %(uploader,channel)s",
		"[album] %(album)s",
		"[genre] %(genres.0,genre)s",
		"[year] %(release_year,upload_date>%Y)s",
		"[chapters] %(chapters)j",
	].flatMap { ["--print", moment + $0] }
}

private func readField(_ line: String, into fields: inout [String: String]) -> Bool {
	guard let match = line.firstMatch(of: /^\[(track|artist|artists|video_title|uploader|album|genre|year|chapters|duration|formats)\] (.*)$/) else {
		return false
	}
	fields[String(match.1)] = clean(String(match.2))
	return true
}

private func pageGuess(_ fields: [String: String]) -> TrackGuess {
	metadataTrack(fields) ?? guessTrack(videoTitle: fields["video_title"] ?? "", uploader: fields["uploader"] ?? "")
}

private func pageTrack(_ fields: [String: String], guess: TrackGuess) -> Track {
	var track = Track()
	track.title = guess.title
	track.artist = guess.artist
	track.artists = guess.artists.joined(separator: "; ")
	track.album = fields["album"] ?? ""
	track.year = fields["year"] ?? ""
	track.duration = Double(fields["duration"] ?? "") ?? 0
	track.streams = decodeStreams(fields["formats"] ?? "")
	return track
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
