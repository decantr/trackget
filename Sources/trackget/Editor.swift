import AVFoundation
import Foundation
import Observation

struct EditPart: Identifiable {
	let id = UUID()
	var include = true
	var title: String
	var artist: String
	var track = ""
}

enum Marker: Equatable {
	case playhead
	case start
	case end
	case cut(Int)
}

@MainActor
@Observable
final class Editor {
	static let peaks_per_second = 50.0
	static let shortest_view = 2.0

	var file: URL?
	var duration = 0.0
	var peaks: [Float] = []
	var title = ""
	var artist = ""
	var album = ""
	var album_artist = ""
	var genre = ""
	var track_number = ""
	var disc_number = ""
	var year = ""
	var album_choices: [AppleAlbum] = []
	var apple_album: AppleAlbum?
	var new_cover: URL?
	private var old_cover: URL?
	private var has_video_thumbnail = false
	private var file_tags: [String: String] = [:]
	var trim_start = 0.0
	var trim_end = 0.0
	var cuts: [Double] = []
	var chapters: [Chapter] = []
	var non_music: [Span] = []
	var silences: [Span] = []
	var parts: [EditPart] = []
	var playhead = 0.0
	var view_start = 0.0
	var view_length = 0.0
	@ObservationIgnored private var last_manual_view = Date.distantPast
	var playing = false
	var busy = false
	private(set) var is_waiting = false
	private var stop_requested = false
	var status = ""
	var saved_file: URL?
	let genres: GenreList

	private let lock: WriteLock
	private let limit: AppleLimit
	private let cache: AppleCache
	@ObservationIgnored var file_changed: (URL, URL) async -> Void = { _, _ in }
	@ObservationIgnored private let find_match: (String, String) async throws -> AppleMatch?
	@ObservationIgnored private let fetch_cover: (URL) async throws -> Data
	@ObservationIgnored private let trash: (URL) throws -> Void

	init(
		genres: GenreList = GenreList(),
		lock: WriteLock = WriteLock(),
		limit: AppleLimit = AppleLimit(),
		cache: AppleCache = AppleCache(),
		find_match: @escaping (String, String) async throws -> AppleMatch? = { try await appleMatch(title: $0, artist: $1) },
		fetch_cover: @escaping (URL) async throws -> Data = fetchData,
		trash: @escaping (URL) throws -> Void = moveToTrash
	) {
		self.genres = genres
		self.lock = lock
		self.limit = limit
		self.cache = cache
		self.find_match = find_match
		self.fetch_cover = fetch_cover
		self.trash = trash
	}

	private static let fields: [(String, ReferenceWritableKeyPath<Editor, String>)] = [
		("title", \.title), ("artist", \.artist), ("genre", \.genre), ("album", \.album), ("album_artist", \.album_artist),
		("date", \.year), ("track", \.track_number), ("disc", \.disc_number),
	]

	@ObservationIgnored private var player: AVAudioPlayer?
	@ObservationIgnored private var temp_files: [URL] = []
	@ObservationIgnored private var ticker: Task<Void, Never>?

	var boundaries: [Double] { [trim_start] + cuts + [trim_end] }

	var is_split: Bool { parts.count > 1 }

	// Split parts belong to the release that Title and Artist name
	var parts_album: String { album.isEmpty ? title : album }
	var part_tracks: [String] { partTracks(parts.map { ($0.include, $0.title) }, of: title, track: track_number, album: apple_album) }
	var parts_album_artist: String { album_artist.isEmpty ? artist : album_artist }

	var can_save: Bool {
		guard can_write else {
			return false
		}
		if is_split {
			let included = parts.filter(\.include)
			return !included.isEmpty && included.allSatisfy { !$0.title.isEmpty && !$0.artist.isEmpty }
		}
		return !title.isEmpty && !artist.isEmpty
	}

	var cover: URL? { new_cover ?? old_cover }

	private var changed_tags: [String: String] {
		changedTags(from: file_tags, to: Dictionary(uniqueKeysWithValues: Self.fields.map { ($0, self[keyPath: $1]) }))
	}

	var changes_audio: Bool { is_split || trim_start > 0 || trim_end < duration - 0.01 }

	var can_write: Bool { file != nil && !busy && !lock.is_held }

	var can_save_changes: Bool {
		can_write && !changes_audio && !trimmed(title).isEmpty && (new_cover != nil || !changed_tags.isEmpty)
	}

	private func fill(_ tags: [String: String]) {
		for (key, field) in Self.fields {
			if let value = tags[key] {
				self[keyPath: field] = value
			}
		}
	}

	func open(_ url: URL) async {
		guard !busy else {
			return
		}
		stop()
		busy = true
		status = "Opening \(url.lastPathComponent)…"
		saved_file = nil
		do {
			let info = try await readAudioInfo(url)
			removeTempFiles()
			file = url
			duration = info.duration
			file_tags = info.tags
			for (key, field) in Self.fields {
				self[keyPath: field] = info.tags[key] ?? ""
			}
			if title.isEmpty {
				title = url.deletingPathExtension().lastPathComponent
			}
			album_choices = []
			apple_album = nil
			new_cover = nil
			await loadCover(of: url, info)
			trim_start = 0
			trim_end = duration
			view_start = 0
			view_length = duration
			cuts = []
			parts = [EditPart(title: title, artist: artist)]
			playhead = 0
			peaks = []
			player = try await makePlayer(url)
			setSuggestions(info.chapters)
			silences = []
			peaks = try await loadPeaks(url, duration: duration, count: max(1, Int(duration * Self.peaks_per_second)))
			status = "Finding silence…"
			silences = (try? await detectSilence(url)) ?? []
			status = "\(url.lastPathComponent), \(clockTime(duration))"
		} catch {
			status = error.localizedDescription
		}
		busy = false
	}

	// AVAudioPlayer can't read Ogg, so opus files get a temporary wav copy for listening only
	private func makePlayer(_ url: URL) async throws -> AVAudioPlayer {
		if let player = try? AVAudioPlayer(contentsOf: url) {
			return player
		}
		let preview = FileManager.default.temporaryDirectory.appendingPathComponent("trackget-preview-\(UUID().uuidString).wav")
		let status = try await runProcess(Tools.path("ffmpeg"), ["-nostdin", "-v", "error", "-i", url.path, "-map", "0:a:0", preview.path])
		if status != 0 {
			throw ShellError(message: "Could not prepare \(url.lastPathComponent) for playback")
		}
		temp_files.append(preview)
		return try AVAudioPlayer(contentsOf: preview)
	}

	private func removeTempFiles() {
		for file in temp_files {
			try? FileManager.default.removeItem(at: file)
		}
		temp_files = []
	}

	private func loadCover(of file: URL, _ info: AudioInfo) async {
		has_video_thumbnail = info.has_video_thumbnail
		old_cover = info.has_cover ? try? await extractCover(of: file) : nil
		temp_files += [old_cover].compactMap(\.self)
	}

	// The unsaved edits still fit the song, so only the other fields get the new tags
	func followFile(_ old_file: URL, to new_file: URL) async {
		guard let file, isSameFile(file, old_file) else {
			return
		}
		if old_file != new_file {
			self.file = new_file
			saved_file = nil
			status = "\(new_file.lastPathComponent), \(clockTime(duration))"
		}
		// Another file can be opened during the reading
		guard let info = try? await readAudioInfo(new_file), let file = self.file, isSameFile(file, new_file) else {
			return
		}
		let edits = changed_tags
		file_tags = info.tags
		for (key, field) in Self.fields where edits[key] == nil {
			self[keyPath: field] = info.tags[key] ?? ""
		}
		await loadCover(of: new_file, info)
	}

	// The new audio can have another length, so cuts and trims of the old one do not fit
	func reopen(_ old_file: URL, as new_file: URL) async {
		while busy {
			try? await Task.sleep(for: .milliseconds(100))
		}
		guard let file, isSameFile(file, old_file) else {
			return
		}
		let edits = changed_tags
		await open(new_file)
		fill(edits)
	}

	func convert(to format: AudioFormat) async {
		guard let file, can_write else {
			return
		}
		busy = true
		lock.is_held = true
		defer {
			lock.is_held = false
			busy = false
		}
		status = "Converting to \(format.name)…"
		do {
			let new_file = try await convertSong(file, to: format, trash: trash)
			await followFile(file, to: new_file)
			await file_changed(file, new_file)
			status = "Converted to \(new_file.lastPathComponent)"
		} catch {
			status = error.localizedDescription
		}
	}

	func close() {
		stop()
		removeTempFiles()
		player = nil
	}

	func togglePlay() {
		guard let player else {
			return
		}
		if playing {
			stop()
			return
		}
		player.currentTime = playhead >= trim_end ? trim_start : playhead
		player.play()
		playing = true
		ticker = Task { [weak self] in
			while let self, self.playing, let player = self.player {
				self.playhead = player.currentTime
				self.follow()
				if !player.isPlaying || player.currentTime >= self.trim_end {
					self.stop()
					break
				}
				try? await Task.sleep(for: .milliseconds(30))
			}
		}
	}

	func stop() {
		player?.pause()
		playing = false
		ticker?.cancel()
		ticker = nil
	}

	var is_zoomed: Bool { view_length < duration }

	// Keeps the time under the pointer in the same place on screen
	func zoom(by factor: Double, around time: Double) {
		guard duration > 0 else {
			return
		}
		let length = min(max(view_length / factor, min(Self.shortest_view, duration)), duration)
		let fraction = view_length > 0 ? (time - view_start) / view_length : 0.5
		view_length = length
		pan(to: time - fraction * length)
	}

	func zoomAroundPlayhead(by factor: Double) {
		let visible = playhead >= view_start && playhead <= view_start + view_length
		zoom(by: factor, around: visible ? playhead : view_start + view_length / 2)
	}

	func pan(to start: Double) {
		last_manual_view = .now
		view_start = clampedStart(start)
	}

	private func clampedStart(_ start: Double) -> Double {
		min(max(start, 0), max(0, duration - view_length))
	}

	// Brings the playhead back into view during playback, unless the view moved by hand a moment ago
	private func follow() {
		let visible = playhead >= view_start && playhead <= view_start + view_length
		if !visible && Date.now.timeIntervalSince(last_manual_view) > 1.5 {
			view_start = clampedStart(playhead - view_length * 0.1)
		}
	}

	func seek(_ time: Double) {
		playhead = min(max(time, 0), duration)
		player?.currentTime = playhead
	}

	func markerTime(_ marker: Marker) -> Double {
		switch marker {
		case .playhead: playhead
		case .start: trim_start
		case .end: trim_end
		case .cut(let index): cuts.indices.contains(index) ? cuts[index] : 0
		}
	}

	// Markers keep their order, with at least half a second between neighbours
	func move(_ marker: Marker, to time: Double) {
		let gap = 0.5
		let points = boundaries
		switch marker {
		case .playhead:
			seek(time)
		case .start:
			trim_start = min(max(time, 0), points[1] - gap)
		case .end:
			trim_end = max(min(time, duration), points[points.count - 2] + gap)
		case .cut(let index):
			guard cuts.indices.contains(index) else {
				return
			}
			cuts[index] = min(max(time, points[index] + gap), points[index + 2] - gap)
		}
	}

	func setStart() {
		move(.start, to: playhead)
	}

	func setEnd() {
		move(.end, to: playhead)
	}

	var can_split: Bool {
		playhead > trim_start + 0.5 && playhead < trim_end - 0.5 && !cuts.contains { abs($0 - playhead) < 0.5 }
	}

	func split() {
		guard can_split else {
			return
		}
		let index = cuts.firstIndex { $0 > playhead } ?? cuts.count
		cuts.insert(playhead, at: index)
		let names = splitTitle(title)
		if parts.count == 1 && names.count > 1 {
			parts[0].title = names[0]
		}
		let new_title = index + 1 < names.count && parts.count < names.count ? names[index + 1] : ""
		parts.insert(EditPart(title: new_title, artist: artist), at: index + 1)
	}

	// SponsorBlock marks arrive as chapters; the chapter yt-dlp adds for the rest of the video is not a song
	private func setSuggestions(_ file_chapters: [Chapter]) {
		let is_marked = { (chapter: Chapter) in chapter.title?.hasPrefix("[SponsorBlock]") == true }
		non_music = file_chapters.filter(is_marked).map { Span(start: $0.start_time, end: $0.end_time) }
		chapters = file_chapters.filter { !is_marked($0) }
	}

	var chapter_cuts: [Double] {
		let edges = non_music.flatMap { [$0.start, $0.end] }
		return chapters.map(\.start_time).filter { start in
			start > trim_start + 0.5 && start < trim_end - 0.5 && !edges.contains { abs($0 - start) < 0.5 }
		}
	}

	var silence_cuts: [Double] {
		silences.filter { $0.start > trim_start + 0.5 && $0.end < trim_end - 0.5 }.map(\.middle)
	}

	var snap_points: [Double] {
		chapters.map(\.start_time) + non_music.flatMap { [$0.start, $0.end] } + silences.flatMap { [$0.start, $0.middle, $0.end] }
	}

	func splitAtChapters() {
		let cuts = chapter_cuts
		let first = chapters.last { $0.start_time < (cuts.first ?? trim_end) - 0.5 }
		let named = ([first] + chapters.filter { cuts.contains($0.start_time) }).map { chapter in
			guessPart(chapterTitle: chapter?.title ?? "", artist: artist)
		}
		setCuts(cuts, names: named.map(\.title), artists: named.map { $0.artist.isEmpty ? artist : $0.artist })
	}

	func splitAtSilences() {
		let cuts = silence_cuts
		let names = splitTitle(title)
		setCuts(cuts, names: names.count == cuts.count + 1 ? names : [], artists: [])
	}

	private func setCuts(_ new_cuts: [Double], names: [String], artists: [String]) {
		cuts = new_cuts.sorted()
		parts = (0...cuts.count).map { index in
			EditPart(
				title: index < names.count ? names[index] : "",
				artist: index < artists.count ? artists[index] : artist
			)
		}
		if parts.count == 1 {
			parts[0].title = title
		}
	}

	func canTrimTo(_ spans: [Span]) -> Bool {
		spans.contains { $0.start < 0.5 || $0.end > duration - 0.5 }
	}

	// Only spans that touch the start or end of the file trim; ones in the middle are splits
	func trimTo(_ spans: [Span]) {
		if let leading = spans.first(where: { $0.start < 0.5 }) {
			move(.start, to: leading.end)
		}
		if let trailing = spans.last(where: { $0.end > duration - 0.5 }) {
			move(.end, to: trailing.start)
		}
	}

	// Removing the cut before a part merges that part into the one before it
	func merge(_ part_index: Int) {
		cuts.remove(at: part_index - 1)
		parts.remove(at: part_index)
		if parts.count == 1 {
			parts[0].title = title
		}
	}

	private var song: LibrarySong? {
		file.map { LibrarySong(url: $0, duration: duration, tags: Dictionary(uniqueKeysWithValues: Self.fields.map { ($0, self[keyPath: $1]) })) }
	}

	func findDetails(replaces_thumbnail: Bool = true) async {
		guard let old_song = song, !busy else {
			return
		}
		busy = true
		defer { busy = false }
		let is_cached = cache.hasMatch(title: old_song.search_title, artist: old_song.artist)
		guard is_cached ? true : await waitForApple() else {
			status = "Stopped"
			return
		}
		// Another tab can change the file during the wait
		guard let song else {
			return
		}
		status = "Finding details…"
		do {
			let match = try await cache.match(title: song.search_title, artist: song.artist, search: find_match)
			let albums = match?.albums ?? []
			let album = await findAlbum(for: song, in: albums)
			let found = newTags(for: song, genre: genres.matched(match?.genre ?? ""), album: album)
			let found_cover = old_cover == nil || (replaces_thumbnail && has_video_thumbnail) ? album?.cover_url : nil
			album_choices = albums
			apple_album = album
			fill(found)
			new_cover = new_cover ?? found_cover
			let has_found = !found.isEmpty || found_cover != nil
			status = has_found ? "Found details, save to keep them" : albums.isEmpty ? "Found no details" : "Found nothing to fill, choose an album to replace the details"
		} catch {
			status = error.localizedDescription
		}
	}

	private func waitForApple() async -> Bool {
		stop_requested = false
		defer { is_waiting = false }
		return await limit.waitForTurn(shouldStop: { stop_requested }) { reason in
			is_waiting = true
			status = reason
		}
	}

	func stopWaiting() {
		stop_requested = true
	}

	func useAlbum(_ album: AppleAlbum?) {
		apple_album = album
		guard let album, var song else {
			let album_keys = ["album", "album_artist", "date", "track", "disc"]
			fill(Dictionary(uniqueKeysWithValues: album_keys.map { ($0, file_tags[$0] ?? "") }))
			new_cover = nil
			return
		}
		song.replaces_tags = true
		fill(newTags(for: song, genre: "", album: album))
		new_cover = album.cover_url ?? new_cover
	}

	func useCover(_ picture: URL) {
		do {
			let cover = try coverFile(Data(contentsOf: picture))
			temp_files.append(cover)
			new_cover = cover
		} catch {
			status = error.localizedDescription
		}
	}

	private func newCoverFile() async throws -> URL? {
		guard let new_cover, !new_cover.isFileURL else {
			return new_cover
		}
		let cover = try await downloadCover(new_cover, fetch: fetch_cover)
		cover.map { temp_files.append($0) }
		return cover
	}

	func saveChanges() async {
		guard let file, can_save_changes else {
			return
		}
		stop()
		busy = true
		lock.is_held = true
		defer {
			lock.is_held = false
			busy = false
		}
		saved_file = nil
		genre = genres.matched(genre)
		let changed = changed_tags
		status = "Saving…"
		do {
			let cover = try await newCoverFile()
			try await setTags(changed, cover: cover, of: file)
			genres.remember(genre)
			file_tags.merge(changed) { $1 }
			if let cover {
				old_cover = cover
				has_video_thumbnail = false
			}
			new_cover = nil
			album_choices = []
			apple_album = nil
			saved_file = file
			await file_changed(file, file)
			status = "Saved \(file.lastPathComponent)"
		} catch {
			status = error.localizedDescription
		}
	}

	func save(to folder: URL) async {
		guard let file, can_write else {
			return
		}
		stop()
		busy = true
		lock.is_held = true
		saved_file = nil
		genre = genres.matched(genre)
		do {
			try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
			let points = boundaries
			let included = parts.indices.filter { parts[$0].include }
			let ext = file.pathExtension
			let cover = try await newCoverFile()
			for (number, index) in included.enumerated() {
				let part = parts[index]
				status = "Saving \(number + 1) of \(included.count)…"
				let name = is_split ? "\(part.artist) - \(part.title)" : "\(artist) - \(title)"
				let target = uniqueFile(in: folder, name: name, ext: ext)
				let end = points[index + 1] < duration - 0.01 ? points[index + 1] : nil
				let range: (Double, Double?)? = points[index] > 0 || end != nil ? (points[index], end) : nil
				try await writeAudio(from: file, to: target, tags: tags(for: part, track: part_tracks[index], ext: ext), cover: cover, range: range, log: { _ in })
				saved_file = target
			}
			genres.remember(genre)
			status = included.count == 1 ? "Saved \(saved_file?.lastPathComponent ?? "")" : "Saved \(included.count) tracks"
		} catch {
			status = error.localizedDescription
		}
		lock.is_held = false
		busy = false
	}

	private func tags(for part: EditPart, track: String, ext: String) -> [(String, String)] {
		guard is_split else {
			let old_artists = changed_tags.filter { $0.key == "artists" && ext != "m4a" }
			return Self.fields.map { ($0, self[keyPath: $1]) } + old_artists.map { ($0, $1) }
		}
		var tags = [
			("title", part.title),
			("artist", part.artist),
			("album", parts_album),
			("album_artist", parts_album_artist),
			("genre", genre),
			("date", year),
			("disc", disc_number),
			("track", part.track.isEmpty ? track : part.track),
		]
		// The source's ARTISTS lists every artist in the whole file, which is wrong for one part
		if ext != "m4a" {
			tags.append(("ARTISTS", ""))
		}
		return tags
	}
}

func preciseTime(_ seconds: Double) -> String {
	let minutes = Int(seconds) / 60
	return String(format: "%d:%04.1f", minutes, seconds - Double(minutes * 60))
}
