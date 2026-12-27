import Foundation
import Observation

struct UntaggedSong: Identifiable {
	let url: URL
	let title: String
	let artist: String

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
	let genres: GenreList

	init(genres: GenreList = GenreList()) {
		self.genres = genres
	}

	var can_tag: Bool { !busy && !selection.isEmpty && !trimmed(genre).isEmpty }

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
		busy = true
		let name = genres.matched(genre)
		genre = name
		let chosen = songs.filter { selection.contains($0.id) }
		var tagged = 0
		var failure: String?
		for (index, song) in chosen.enumerated() {
			status = "Tagging \(index + 1) of \(chosen.count)…"
			progress = Double(index) / Double(chosen.count)
			do {
				try await setGenre(name, of: song.url)
				songs.removeAll { $0.id == song.id }
				selection.remove(song.id)
				tagged += 1
			} catch {
				failure = "\(song.url.lastPathComponent): \(error.localizedDescription)"
			}
		}
		if tagged > 0 {
			genres.remember(name)
		}
		status = "Tagged \(tagged) of \(chosen.count) as \(name)" + (failure.map { ". \($0)" } ?? "")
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
