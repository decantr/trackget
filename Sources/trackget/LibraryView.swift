import SwiftUI

struct LibraryView: View {
	@Bindable var library: Library
	@AppStorage("output_folder") private var output_folder = defaultFolder().path
	@AppStorage("library_folder") private var library_folder = ""
	@AppStorage("replace_thumbnails") private var replace_thumbnails = true

	private var all_selected: Bool { library.selection.count == library.songs.count }
	private var folder: String { library_folder.isEmpty ? output_folder : library_folder }

	var body: some View {
		VStack(spacing: 0) {
			HStack {
				Text(folder)
					.lineLimit(1)
					.truncationMode(.head)
				Spacer()
				Toggle("Replace video thumbnails", isOn: $replace_thumbnails)
					.help("Also lists songs with a wide cover, so an album cover can replace it. Search again after a change.")
				Button("Choose…", action: chooseFolder)
				Button("Find Songs with Missing Tags") {
					Task { await library.scan(URL(fileURLWithPath: folder), replace_thumbnails: replace_thumbnails) }
				}
			}
			.padding()
			.disabled(library.busy)

			if library.songs.isEmpty {
				ContentUnavailableView("No songs to tag", systemImage: "music.note.list", description: Text("Songs with missing tags are listed here after a search."))
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				Table(library.songs) {
					TableColumn("") { song in
						Toggle("Select \(song.title)", isOn: isSelected(song))
							.toggleStyle(.checkbox)
							.labelsHidden()
					}
					.width(18)
					TableColumn("Title") { song in
						Text(song.title).help(song.url.lastPathComponent)
					}
					.width(min: 100, ideal: 150)
					TableColumn("Artist", value: \.artist)
						.width(min: 80, ideal: 110)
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
					Toggle("Select all songs", sources: library.songs.map(isSelected), isOn: \.self)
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
					Button("Find Details (\(library.songs_to_search.count))") { Task { await library.findDetails() } }
						.disabled(library.songs_to_search.isEmpty)
						.help("Searches Apple's music catalogue for the selected songs, or for all songs if none is selected")
					Button(all_selected ? "Select None" : "Select All") {
						library.selection = all_selected ? [] : Set(library.songs.map(\.id))
					}
				}
				.padding([.horizontal, .top])
				.disabled(library.busy)
			}
			footer
		}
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
			if library.searching {
				Button("Stop", action: library.stopSearching)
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
