import Foundation
import Observation

struct UntaggedSong: Identifiable {
	let url: URL
	let title: String
	let artist: String
	var suggested_genre = ""

	var id: URL { url }
}

@MainActor
@Observable
final class Library {
	var songs: [UntaggedSong] = []
	var selection: Set<URL> = []
	var genre = ""
	var busy = false
	var progress: Double?
	var status = ""
	var suggesting = false
	let genres: GenreList
	@ObservationIgnored private let find_genre: (String, String) async throws -> String?
	@ObservationIgnored private let request_gap: Duration
	@ObservationIgnored private var stop_requested = false

	// Apple allows about 20 searches a minute
	init(
		genres: GenreList,
		request_gap: Duration = .seconds(3),
		find_genre: @escaping (String, String) async throws -> String? = { try await appleMatch(title: $0, artist: $1)?.genre }
	) {
		self.genres = genres
		self.request_gap = request_gap
		self.find_genre = find_genre
	}

	var can_tag: Bool { !busy && !selection.isEmpty && !trimmed(genre).isEmpty }

	var selected_suggestions: [UntaggedSong] {
		songs.filter { selection.contains($0.id) && !$0.suggested_genre.isEmpty }
	}

	func suggestGenres() async {
		let waiting = songs.filter { $0.suggested_genre.isEmpty }
		guard !busy, !waiting.isEmpty else {
			return
		}
		busy = true
		suggesting = true
		stop_requested = false
		selection = []
		var checked = 0
		var failure: String?
		for song in waiting {
			if checked > 0 {
				try? await Task.sleep(for: request_gap)
			}
			if stop_requested {
				break
			}
			status = "Finding genre \(checked + 1) of \(waiting.count)…"
			progress = Double(checked) / Double(waiting.count)
			do {
				let found = try await find_genre(song.title, song.artist)
				if let found, let index = songs.firstIndex(where: { $0.id == song.id }) {
					songs[index].suggested_genre = genres.matched(found)
				}
			} catch {
				failure = error.localizedDescription
				break
			}
			checked += 1
		}
		selection = Set(songs.filter { !$0.suggested_genre.isEmpty }.map(\.id))
		status = "Found a genre for \(selection.count) of \(songs.count) songs" + (failure.map { ". Stopped: \($0)" } ?? "")
		progress = nil
		suggesting = false
		busy = false
	}

	func stopSuggesting() {
		stop_requested = true
		status = "Stopping…"
	}

	func scan(_ folder: URL) async {
		busy = true
		progress = nil
		songs = []
		selection = []
		status = "Finding songs…"
		defer {
			busy = false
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
				let song_genre = trimmed(info.tags["genre"] ?? "")
				if song_genre.isEmpty {
					songs.append(UntaggedSong(
						url: file,
						title: info.tags["title"] ?? file.deletingPathExtension().lastPathComponent,
						artist: info.tags["artist"] ?? ""
					))
				} else {
					genres.remember(song_genre)
				}
			}
			progress = Double(start + batch.count) / Double(files.count)
			status = "Checked \(start + batch.count) of \(files.count) songs"
		}
		status = "\(songs.count) of \(files.count - unreadable) songs have no genre"
			+ (unreadable > 0 ? ", \(unreadable) could not be read" : "")
	}

	func tagSelected() async {
		guard can_tag else {
			return
		}
		genre = genres.matched(genre)
		await tag(songs.filter { selection.contains($0.id) }.map { ($0, genre) })
	}

	func applySuggestions() async {
		guard !busy else {
			return
		}
		await tag(selected_suggestions.map { ($0, genres.matched($0.suggested_genre)) })
	}

	private func tag(_ chosen: [(UntaggedSong, String)]) async {
		busy = true
		var tagged = 0
		var failure: String?
		for (index, (song, name)) in chosen.enumerated() {
			status = "Tagging \(index + 1) of \(chosen.count)…"
			progress = Double(index) / Double(chosen.count)
			do {
				try await setTags(["genre": name], of: song.url)
				songs.removeAll { $0.id == song.id }
				selection.remove(song.id)
				genres.remember(name)
				tagged += 1
			} catch {
				failure = "\(song.url.lastPathComponent): \(error.localizedDescription)"
			}
		}
		status = "Tagged \(tagged) of \(chosen.count) songs" + (failure.map { ". \($0)" } ?? "")
		progress = nil
		busy = false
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
