import SwiftUI

enum AppTab: Hashable {
	case download
	case library
	case edit
}

struct ContentView: View {
	@State private var model: Model
	@State private var editor: Editor
	@State private var library: Library
	@State private var tab = AppTab.download
	@State private var show_settings = false

	init() {
		let genres = GenreList()
		_model = State(initialValue: Model(genres: genres))
		_editor = State(initialValue: Editor(genres: genres))
		_library = State(initialValue: Library(genres: genres))
	}

	var body: some View {
		ZStack {
			TabView(selection: $tab) {
				DownloadView(model: model, can_edit: !editor.busy, edit: edit)
					.tabItem { Text("Download") }
					.tag(AppTab.download)

				LibraryView(library: library, can_edit: !editor.busy, edit: edit, converted: followFiles)
					.tabItem { Text("Library") }
					.tag(AppTab.library)

				EditorView(editor: editor, can_convert: !library.busy, converted: followFiles) { file in Task { await library.reload(file) } }
					.tabItem { Text("Edit") }
					.tag(AppTab.edit)
			}
			.opacity(show_settings ? 0 : 1)
			// Otherwise Return would press Download behind the settings
			.disabled(show_settings)

			if show_settings {
				SettingsView { show_settings = false }
			}
		}
		.frame(minWidth: 560, minHeight: 560)
		.toolbar {
			ToolbarItemGroup {
				Button {
					Task { await model.updateYtDlp() }
				} label: {
					Label(
						model.update_available ? "Update yt-dlp to \(model.latest_version ?? "")" : "Update yt-dlp",
						systemImage: model.update_available ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath"
					)
					.labelStyle(.titleAndIcon)
				}
				.help(model.installed_version.isEmpty ? "Update yt-dlp" : "Installed: yt-dlp \(model.installed_version)")
				.disabled(model.busy)

				if let app_update = model.app_update {
					Button {
						Task { await model.installAppUpdate() }
					} label: {
						Label("Update TrackGet to \(app_update.version)", systemImage: "sparkles")
							.labelStyle(.titleAndIcon)
					}
					.help("Installed: TrackGet \(Updater.current_version). TrackGet restarts after the update.")
					.disabled(model.busy)
				}
			}
			ToolbarSpacer(.fixed)
			// Last, so it stays at the window edge when an update button appears
			ToolbarItem {
				Toggle("Settings", systemImage: "gearshape", isOn: $show_settings)
					.keyboardShortcut(",", modifiers: .command)
					.help("Folder, format and non-music parts")
			}
		}
		.task {
			await model.prepareTools()
			async let ytdlp_check: Void = model.checkYtDlpVersion()
			async let app_check: Void = model.checkAppUpdate()
			_ = await (ytdlp_check, app_check)
		}
		.onDisappear { editor.close() }
	}

	private func followFiles(_ converted: [URL: URL]) {
		editor.followFile(converted)
		for (old_file, new_file) in converted {
			library.followFile(old_file, to: new_file)
		}
		if let saved_file = model.saved_file, let new_file = converted[saved_file] {
			model.saved_file = new_file
		}
	}

	private func edit(_ file: URL) {
		tab = .edit
		Task { await editor.open(file) }
	}
}
