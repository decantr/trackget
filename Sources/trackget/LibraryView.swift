import SwiftUI

struct LibraryView: View {
	@Bindable var library: Library
	let can_edit: Bool
	let edit: (URL) -> Void
	let converted: ([URL: URL]) -> Void
	@AppStorage("output_folder") private var output_folder = defaultFolder().path
	@AppStorage("library_folder") private var library_folder = ""
	@AppStorage("replace_thumbnails") private var replace_thumbnails = true

	private var all_selected: Bool { library.selected.count == library.shown.count }
	private var folder: String { library_folder.isEmpty ? output_folder : library_folder }

	var body: some View {
		VStack(spacing: 0) {
			HStack {
				Button(action: chooseFolder) {
					HStack {
						Image(systemName: "folder")
						Text(folder)
							.lineLimit(1)
							.truncationMode(.head)
						Spacer(minLength: 0)
						Image(systemName: "chevron.up.chevron.down")
							.foregroundStyle(.secondary)
					}
				}
				.help("Choose another folder")
				Button("Find Songs", action: findSongs)
			}
			.padding()
			.disabled(library.busy)

			if !library.songs.isEmpty {
				HStack {
					Picker("Songs", selection: $library.lists_all) {
						Text("Missing Tags (\(library.songs.count { !$0.missing.isEmpty }))").tag(false)
						Text("All Songs (\(library.songs.count))").tag(true)
					}
					.pickerStyle(.segmented)
					.labelsHidden()
					.fixedSize()
					Spacer()
					Toggle("Replace video thumbnails", isOn: $replace_thumbnails)
						.help("Counts a wide cover as missing, so an album cover can replace it")
				}
				.padding([.horizontal, .bottom])
				.disabled(library.busy)
			}

			if library.shown.isEmpty {
				ContentUnavailableView(
					library.songs.isEmpty ? "No songs" : "No missing tags",
					systemImage: "music.note.list",
					description: Text(library.songs.isEmpty ? "Find the songs in this folder to fill or edit their tags." : "Choose All Songs to edit the others.")
				)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				Table(library.shown) {
					TableColumn("") { song in
						Toggle("Select \(song.title)", isOn: isSelected(song))
							.toggleStyle(.checkbox)
							.labelsHidden()
					}
					.width(18)
					TableColumn("") { song in
						Button("Edit") { edit(song.url) }
							.buttonStyle(.bordered)
							.controlSize(.small)
							.disabled(!can_edit)
							.accessibilityLabel("Edit tags of \(song.title)")
					}
					.width(46)
					TableColumn("Title") { song in
						Text(song.title).help(song.url.lastPathComponent)
					}
					.width(min: 100, ideal: 150)
					TableColumn("Artist", value: \.artist)
						.width(min: 80, ideal: 110)
					TableColumn("Type", value: \.type)
						.width(40)
					TableColumn("Missing") { song in
						Text(song.missing_text).help(song.missing_text)
					}
					.width(min: 80, ideal: 110)
					TableColumn("New genre", value: \.new_genre)
						.width(min: 70, ideal: 80)
					TableColumn("New album details") { song in
						LibraryAlbumPicker(song: song) { library.useAlbum($0, for: song) }
					}
					.width(min: 140, ideal: 220)
				}
				// A column header can only hold text
				.overlay(alignment: .topLeading) {
					Toggle("Select all songs", sources: library.shown.map(isSelected), isOn: \.self)
						.toggleStyle(.checkbox)
						.labelsHidden()
						.help("Select all songs")
						.frame(height: 28)
						.padding(.leading, 16)
				}
				.disabled(library.busy)
				HStack {
					GenreField(genre: $library.genre, genres: library.genres)
						.textFieldStyle(.roundedBorder)
					Button(library.songs_to_search.isEmpty ? "Find Details" : "Find Details (\(library.songs_to_search.count))") { Task { await library.findDetails() } }
						.disabled(library.songs_to_search.isEmpty)
						.help("Searches Apple's music catalogue for the selected songs")
					ConvertMenu(files: library.selected.map(\.url)) { format in
						Task { converted(await library.convertSelected(to: format)) }
					}
					.disabled(!can_edit || library.selected.isEmpty)
					Button(all_selected ? "Select None" : "Select All") {
						library.selection = all_selected ? [] : Set(library.shown.map(\.id))
					}
				}
				.padding([.horizontal, .top])
				.disabled(library.busy)
			}
			footer
		}
		.onChange(of: replace_thumbnails, initial: true) { library.replaces_thumbnails = replace_thumbnails }
	}

	private var footer: some View {
		HStack(spacing: 12) {
			if library.busy {
				BusyIndicator(progress: library.progress)
			}
			Text(library.status)
				.foregroundStyle(.secondary)
				.lineLimit(2)
				.truncationMode(.middle)
				.help(library.status)
			Spacer()
			if library.can_stop {
				Button("Stop", action: library.stop)
			}
			if !library.selected_details.isEmpty {
				Button("Apply Details (\(library.selected_details.count))") {
					Task { await library.applyDetails() }
				}
				.disabled(library.busy)
			}
			Button(library.selected_without_genre.isEmpty ? "Set Genre" : "Set Genre (\(library.selected_without_genre.count))") {
				Task { await library.setGenre() }
			}
			.keyboardShortcut(.defaultAction)
			.disabled(!library.can_set_genre)
		}
		.padding()
	}

	private func isSelected(_ song: LibrarySong) -> Binding<Bool> {
		Binding {
			library.selection.contains(song.id)
		} set: { is_on in
			if is_on {
				library.selection.insert(song.id)
			} else {
				library.selection.remove(song.id)
			}
		}
	}

	private func findSongs() {
		Task { await library.scan(URL(fileURLWithPath: folder)) }
	}

	private func chooseFolder() {
		library_folder = pickFolder(startingAt: folder) ?? library_folder
	}
}

private struct LibraryAlbumPicker: View {
	let song: LibrarySong
	let choose: (AppleAlbum?) -> Void
	@State private var show_choices = false

	var body: some View {
		if !song.album_choices.isEmpty {
			Button { show_choices = true } label: {
				HStack {
					Text(song.album_summary.isEmpty ? "Choose from \(song.album_choices.count)…" : song.album_summary)
						.foregroundStyle(song.needs_album_choice ? .orange : .primary)
					Image(systemName: "chevron.up.chevron.down")
						.foregroundStyle(.secondary)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.help(song.album_summary)
			.popover(isPresented: $show_choices, arrowEdge: .trailing) {
				AlbumChoices(albums: song.album_choices, chosen: song.chosen_album) { album in
					choose(album)
					show_choices = false
				}
			}
		}
	}
}
