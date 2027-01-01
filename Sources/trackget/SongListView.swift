import SwiftUI

struct SongListView: View {
	@Bindable var model: Model
	let list: SongList
	let showLog: () -> Void

	private var stage: LookupStage? { model.lookup_stage }

	var body: some View {
		Section {
			HStack {
				Text(list.title.isEmpty ? "Reading the song list…" : list.title)
					.fontWeight(.semibold)
				if !list.songs.isEmpty {
					Text("\(list.songs.count) songs")
						.foregroundStyle(.secondary)
				}
				Spacer()
				if stage == .list {
					ProgressView().controlSize(.small)
				} else {
					Picker("Type", selection: Binding(get: { list.kind }, set: { kind in Task { await model.setListKind(kind) } })) {
						Text("Album").tag(ListKind.album)
						Text("Playlist").tag(ListKind.playlist)
					}
					.pickerStyle(.segmented)
					.labelsHidden()
					.fixedSize()
					.help("An album shares its cover, year and genre. In a playlist, each song gets its own")
				}
			}
			if list.kind == .album {
				albumDetails
			}
			if stage == nil, !list.songs.isEmpty {
				Toggle("Replace existing songs", isOn: Binding(get: { list.replaces_files }, set: { model.list?.replaces_files = $0 }))
					.help("Off: downloads only the songs that are not in the folder yet. On: downloads all songs and moves the old files to the Trash")
			}
		}
		.disabled(model.busy)

		if !list.songs.isEmpty {
			Section {
				ForEach(Array(list.songs.enumerated()), id: \.element.id) { index, song in
					SongRow(song: song, number: list.numberLabel(at: index), kind: list.kind, is_busy: model.busy, can_choose: model.can_change_files, update: update, chooseAlbum: { album in
						Task { await model.useAlbum(album, for: song.id) }
					}, showLog: showLog)
						.equatable()
				}
			} footer: {
				if list.kind == .playlist {
					Text("Finds the album, year, genre and cover of each song during the download")
				} else if stage == nil {
					Text("Saves to \(model.track.parts_album_artist)/\(model.track.album) in your folder")
				}
			}
		}
	}

	@ViewBuilder
	private var albumDetails: some View {
		if stage != nil {
			LoadingRow(label: "Album", text: model.track.album)
		} else if model.track.album_choices.isEmpty {
			TextField("Album", text: $model.track.album)
		} else {
			AlbumPicker(name: model.track.album, cover: model.track.cover_url, albums: model.track.album_choices, chosen: model.track.apple_album) { album in
				Task { await model.useListAlbum(album) }
			}
			if model.track.apple_album == nil {
				TextField("Album name", text: $model.track.album)
			}
		}
		if stage != nil {
			LoadingRow(label: "Album artist", text: model.track.artist)
			LoadingRow(label: "Year", text: model.track.year)
			LoadingRow(label: "Genre")
		} else {
			TextField("Album artist", text: $model.track.album_artist)
			TextField("Year", text: $model.track.year)
			GenreField(genre: $model.track.genre, genres: model.genres)
		}
	}

	private func update(_ song: ListSong) {
		if let index = model.list?.songs.firstIndex(where: { $0.id == song.id }) {
			model.list?.songs[index] = song
		}
	}
}

// Equatable, so the progress of one song does not draw all the others again
private struct SongRow: View, Equatable {
	let song: ListSong
	let number: String
	let kind: ListKind
	let is_busy: Bool
	let can_choose: Bool
	let update: (ListSong) -> Void
	let chooseAlbum: (AppleAlbum?) -> Void
	let showLog: () -> Void

	nonisolated static func == (one: SongRow, other: SongRow) -> Bool {
		one.song == other.song && one.number == other.number && one.kind == other.kind && one.is_busy == other.is_busy && one.can_choose == other.can_choose
	}

	var body: some View {
		HStack {
			Group {
				Toggle("Include \(song.title)", isOn: binding(\.include))
					.toggleStyle(.checkbox)
					.labelsHidden()
				fields
			}
			.disabled(is_busy || song.state == .saved)
			Group {
				if kind == .playlist, song.state == .saved, let saved = song.saved, !saved.album_choices.isEmpty {
					SongAlbumPicker(song: song, saved: saved, choose: chooseAlbum)
						.disabled(!can_choose)
				} else {
					SongStateLabel(song: song, kind: kind, showLog: showLog)
				}
			}
			.frame(width: 130, alignment: .trailing)
		}
	}

	@ViewBuilder
	private var fields: some View {
		if kind == .album {
			Text(number)
				.monospacedDigit()
				.foregroundStyle(.secondary)
				.frame(width: 34, alignment: .trailing)
				.help(number == "–" ? "Apple's album does not have this song, so it gets no track number" : "")
		}
		TextField("Title", text: binding(\.title), prompt: Text("Title"))
			.labelsHidden()
			.multilineTextAlignment(.leading)
		TextField("Artist", text: binding(\.artist), prompt: Text("Artist"))
			.labelsHidden()
			.multilineTextAlignment(.leading)
			.frame(width: 130)
	}

	private func binding<Value>(_ key: WritableKeyPath<ListSong, Value>) -> Binding<Value> {
		Binding {
			song[keyPath: key]
		} set: { value in
			var changed = song
			changed[keyPath: key] = value
			if changed.state == .skipped {
				changed.state = .waiting
			}
			update(changed)
		}
	}
}

private struct SongAlbumPicker: View {
	let song: ListSong
	let saved: SavedSong
	let choose: (AppleAlbum?) -> Void

	var body: some View {
		AlbumMenu(albums: saved.album_choices, chosen: saved.apple_album, choose: choose) {
			if !song.album.isEmpty {
				Image(systemName: "checkmark")
			}
			Text(song.album.isEmpty ? "Choose album…" : song.album)
				.lineLimit(1)
		}
		.foregroundStyle(song.album.isEmpty ? .orange : .green)
		.help(song.album.isEmpty ? "Saved without an album. Choose one to add it to the file" : "\(song.album). Choose another album to change the file")
	}
}

struct LoadingRow: View {
	let label: String
	var text = ""

	var body: some View {
		LabeledContent(label) {
			if text.isEmpty {
				ProgressView().controlSize(.small)
			} else {
				Text(text)
			}
		}
	}
}

private struct SongStateLabel: View {
	let song: ListSong
	let kind: ListKind
	let showLog: () -> Void

	var body: some View {
		switch song.state {
		case .waiting:
			Text(song.entry.duration.map(clockTime) ?? (song.entry.is_unavailable ? "Not available" : ""))
				.monospacedDigit()
				.foregroundStyle(.secondary)
		case .downloading(let value):
			ProgressView(value: value)
		case .working(let text):
			Text(text)
				.foregroundStyle(.secondary)
				.lineLimit(1)
		case .saved:
			if kind == .playlist && song.album.isEmpty {
				Label("No album", systemImage: "checkmark")
					.foregroundStyle(.orange)
					.help("Saved without an album. You can type one in the Edit tab")
			} else {
				Label(kind == .playlist ? song.album : "Saved", systemImage: "checkmark")
					.foregroundStyle(.green)
					.lineLimit(1)
					.help(song.album)
			}
		case .skipped:
			Label("Already saved", systemImage: "checkmark")
				.foregroundStyle(.secondary)
				.lineLimit(1)
				.help("The folder already has this song. Turn on Replace existing songs to download it again")
		case .failed(let reason):
			Button(action: showLog) {
				Text(reason)
					.underline()
					.lineLimit(1)
			}
			.buttonStyle(.plain)
			.foregroundStyle(.red)
			.help("\(reason == AgeRestricted.label ? AgeRestricted().localizedDescription : reason). Click to open the log")
		}
	}
}
