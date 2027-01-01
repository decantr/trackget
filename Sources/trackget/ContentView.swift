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
	@AppStorage("output_folder") private var output_folder = defaultFolder().path
	@AppStorage("audio_format") private var audio_format = AudioFormat.mp3

	init() {
		let genres = GenreList()
		let lock = WriteLock()
		let limit = AppleLimit()
		let cache = AppleCache(folder: AppleCache.app_folder, limit: limit)
		let model = Model(genres: genres, lock: lock, limit: limit, cache: cache)
		let editor = Editor(genres: genres, lock: lock, limit: limit, cache: cache)
		let library = Library(genres: genres, lock: lock, limit: limit, cache: cache)
		model.file_changed = { [weak editor, weak library] old_file, new_file in
			await editor?.followFile(old_file, to: new_file)
			await library?.fileChanged(old_file, to: new_file)
		}
		model.file_replaced = { [weak editor, weak library] old_file, new_file in
			await library?.fileChanged(old_file, to: new_file)
			await editor?.reopen(old_file, as: new_file)
		}
		library.file_changed = { [weak model, weak editor] old_file, new_file in
			model?.followFile(old_file, to: new_file)
			await editor?.followFile(old_file, to: new_file)
		}
		editor.file_changed = { [weak model, weak library] old_file, new_file in
			model?.followFile(old_file, to: new_file)
			await library?.fileChanged(old_file, to: new_file)
		}
		_model = State(initialValue: model)
		_editor = State(initialValue: editor)
		_library = State(initialValue: library)
	}

	var body: some View {
		ZStack {
			TabView(selection: $tab) {
				DownloadView(model: model, can_edit: !editor.busy, edit: edit)
					.tabItem { Text("Download") }
					.tag(AppTab.download)

				LibraryView(library: library, can_edit: !editor.busy, edit: edit)
					.tabItem { Text("Library") }
					.tag(AppTab.library)

				EditorView(editor: editor)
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
				if let ytdlp_action = model.ytdlp_action {
					Button {
						Task { await model.repairTools() }
					} label: {
						Label(ytdlp_action, systemImage: model.update_available ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath")
							.labelStyle(.titleAndIcon)
					}
					.help(model.installed_version.isEmpty ? "TrackGet cannot download without this" : "Installed: yt-dlp \(model.installed_version)")
					.disabled(model.busy)
				}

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
		.onChange(of: output_folder) { model.checkSkippedAgain() }
		.onChange(of: audio_format) { model.checkSkippedAgain() }
		.onDisappear { editor.close() }
	}

	private func edit(_ file: URL) {
		tab = .edit
		Task { await editor.open(file) }
	}
}
