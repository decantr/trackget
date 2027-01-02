import AppKit
import SwiftUI

struct DownloadView: View {
	@Bindable var model: Model
	let can_edit: Bool
	let edit: (URL) -> Void
	@State private var show_more = false
	@State private var show_log = false
	@State private var show_update_prompt = false
	@State private var show_replace_prompt = false
	@State private var replace_question = ""
	@AppStorage("output_folder") private var output_folder = defaultFolder().path
	@AppStorage("audio_format") private var audio_format = AudioFormat.mp3
	@AppStorage("remove_non_music") private var remove_non_music = true

	var body: some View {
		VStack(spacing: 0) {
			ScrollViewReader { page in
				Form {
					Section {
						HStack {
							TextField("URL", text: $model.url, prompt: Text("https://…"))
							Button("Paste", systemImage: "doc.on.clipboard", action: pasteURL)
								.help("Paste URL from clipboard")
							Button("Look Up") { Task { await model.lookUp() } }
								.disabled(model.url.isEmpty)
						}
					}
					.disabled(model.busy)

					if let list = model.list {
						SongListView(model: model, list: list) { showLog(on: page) }
					} else {
						Group {
							if let stage = model.lookup_stage {
								loadingSection(stage)
							} else {
								songSection
								if !model.track.title.isEmpty || !model.track.parts.isEmpty {
									partsSection
								}
							}
						}
						.disabled(model.busy)
					}

					logSection
				}
				.formStyle(.grouped)
			}

			footer
		}
		.alert("Replace this song?", isPresented: $show_replace_prompt) {
			Button("Replace", role: .destructive) { startDownload() }
			Button("Keep Current", role: .cancel) {}
		} message: {
			Text(replace_question)
		}
		.alert("Update before you download?", isPresented: $show_update_prompt) {
			if model.update_available {
				Button("Update yt-dlp and Download") { Task { await updateAndDownload() } }
			}
			if model.app_update != nil {
				Button("Update TrackGet") { Task { await model.installAppUpdate() } }
			}
			Button("Download Without Updating") {
				model.update_declined = true
				Task { await download() }
			}
			Button("Cancel", role: .cancel) {}
		} message: {
			Text(update_message)
		}
	}

	private var logSection: some View {
		Section {
			ClickableDisclosure(title: "Log", is_expanded: $show_log) {
				ScrollView {
					Text(model.log)
						.font(.system(.caption, design: .monospaced))
						.textSelection(.enabled)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
				.defaultScrollAnchor(.bottom)
				.frame(height: 160)
				.id("log")
			}
		}
	}

	private func showLog(on page: ScrollViewProxy) {
		show_log = true
		Task {
			// The page can only scroll to the log after it is drawn
			try? await Task.sleep(for: .milliseconds(100))
			withAnimation { page.scrollTo("log", anchor: .bottom) }
		}
	}

	private var update_message: String {
		var lines: [String] = []
		if model.update_available, let version = model.latest_version {
			lines.append("yt-dlp \(version) is available. An old version can make downloads fail.")
		}
		if let app_update = model.app_update {
			lines.append("TrackGet \(app_update.version) is available. TrackGet restarts after the update, so you must enter the song again.")
		}
		return lines.joined(separator: "\n\n")
	}

	private func loadingSection(_ stage: LookupStage) -> some View {
		Section {
			LoadingRow(label: "Title", text: stage == .details ? model.track.title : "")
			LoadingRow(label: "Artist", text: stage == .details ? model.track.artist : "")
			LoadingRow(label: "Genre")
			LoadingRow(label: "Album", text: stage == .details ? model.track.album : "")
		}
	}

	private var songSection: some View {
		Section {
			TextField("Title", text: $model.track.title)
			TextField("Artist", text: $model.track.artist)
			GenreField(genre: $model.track.genre, genres: model.genres)
			if !model.track.album_choices.isEmpty {
				AlbumPicker(name: model.track.album, cover: model.track.cover_url, albums: model.track.album_choices, chosen: model.track.apple_album) { model.track.useAlbum($0) }
			}
			ClickableDisclosure(title: "More details", is_expanded: $show_more) {
				TextField("Album", text: $model.track.album)
				TextField("All artists", text: $model.track.artists, prompt: Text("Artist; Featured artist"))
				TextField("Album artist", text: $model.track.album_artist)
				TextField("Year", text: $model.track.year)
				TextField("Track number", text: $model.track.track_number)
				TextField("Disc number", text: $model.track.disc_number)
			}
		} footer: {
			if let existing_file = model.existing_file, model.saved_file == nil {
				Label("Already saved: \(existing_file.lastPathComponent)", systemImage: "checkmark")
					.foregroundStyle(.secondary)
			}
		}
	}

	private var download_label: String {
		guard let list = model.list else {
			return model.existing_file == nil ? "Download" : "Replace"
		}
		let count = list.waiting.count
		if count == 0 {
			return "Download"
		}
		if list.has_only_failed {
			return "Retry Failed (\(count))"
		}
		return count == 1 ? "Download 1 Song" : "Download \(count) Songs"
	}

	private var partsSection: some View {
		Section {
			Toggle(
				model.track.chapter_count > 1 ? "Split into \(model.track.chapter_count) tracks by chapter" : "Split into tracks",
				isOn: Binding(get: { model.track.split_parts }, set: { model.track.setSplit($0) })
			)
			if model.track.split_parts {
				ForEach($model.track.parts) { $part in
					let index = model.track.parts.firstIndex { $0.id == part.id } ?? 0
					HStack {
						Toggle("Include", isOn: $part.include)
							.labelsHidden()
						TextField("Start", text: $part.start_text, prompt: Text("m:ss"))
							.labelsHidden()
							.monospacedDigit()
							.frame(width: 64)
							.foregroundStyle(part.start == nil ? .red : .primary)
						TextField("Track", text: $part.track, prompt: Text(model.track.part_tracks[index]))
							.labelsHidden()
							.monospacedDigit()
							.frame(width: 44)
							.disabled(!part.include)
							.help("Track number, such as 3 or 3/9")
						TextField("Title", text: $part.title, prompt: Text("Title"))
							.labelsHidden()
							.disabled(!part.include)
						TextField("Artist", text: $part.artist, prompt: Text("Artist"))
							.labelsHidden()
							.disabled(!part.include)
						Button("Remove part", systemImage: "minus.circle") {
							model.track.removePart(part.id)
						}
						.labelStyle(.iconOnly)
						.buttonStyle(.borderless)
						.disabled(model.track.parts.count <= 2)
					}
				}
				Button("Add part", systemImage: "plus.circle") { model.track.addPart() }
					.buttonStyle(.borderless)
			}
		} footer: {
			if model.track.split_parts {
				Text(
					model.track.parts_valid
						? "Album: \(model.track.parts_album) by \(model.track.parts_album_artist)"
						: "Start times must be m:ss, in order"
				)
				.foregroundStyle(model.track.parts_valid ? .secondary : Color.red)
			}
		}
	}

	private var footer: some View {
		HStack(spacing: 12) {
			if model.busy {
				BusyIndicator(progress: model.progress)
			}
			Text(model.status)
				.foregroundStyle(.secondary)
				.lineLimit(1)
				.truncationMode(.middle)
			Spacer()
			if let saved_file = model.saved_file ?? model.existing_file {
				Button("Show in Finder") {
					NSWorkspace.shared.activateFileViewerSelecting([saved_file])
				}
				if model.list == nil {
					Button("Edit") { edit(saved_file) }
						.disabled(!can_edit)
						.help("Trim or split this file in the Edit tab")
				}
			}
			if model.can_stop {
				Button("Stop", action: model.stop)
					.help(model.is_saving_list ? "Finishes the current song first" : "Continues without the details from Apple")
			}
			if model.can_download && model.list?.kind != .playlist && trimmed(model.track.genre).isEmpty {
				NoGenreWarning()
			}
			Button(download_label) {
				if let existing_file = model.existing_file {
					Task { await askToReplace(existing_file) }
				} else {
					startDownload()
				}
			}
			.keyboardShortcut(.defaultAction)
			.disabled(!model.can_download)
			.help(model.existing_file == nil ? "Saves \(audio_format.rawValue.uppercased()) to \(output_folder)" : "Compares both files before it replaces yours")
		}
		.padding()
	}

	private func askToReplace(_ file: URL) async {
		replace_question = await model.replaceQuestion(for: file, format: audio_format)
		show_replace_prompt = true
	}

	private func startDownload() {
		if model.should_offer_update {
			show_update_prompt = true
		} else {
			Task { await download() }
		}
	}

	private func download() async {
		await model.download(to: URL(fileURLWithPath: output_folder), format: audio_format, remove_non_music: remove_non_music, replaces_file: model.existing_file != nil)
	}

	private func updateAndDownload() async {
		await model.updateYtDlp()
		if model.is_ytdlp_ready && model.can_download {
			await download()
		}
	}

	private func pasteURL() {
		guard let text = NSPasteboard.general.string(forType: .string) else {
			return
		}
		model.url = trimmed(text)
		if isWebAddress(model.url) {
			Task { await model.lookUp() }
		}
	}
}

struct BusyIndicator: View {
	let progress: Double?

	var body: some View {
		if let progress {
			ProgressView(value: progress).frame(width: 120)
		} else {
			ProgressView().controlSize(.small)
		}
	}
}

@MainActor
func pickFolder(startingAt path: String) -> String? {
	let panel = NSOpenPanel()
	panel.canChooseDirectories = true
	panel.canChooseFiles = false
	panel.canCreateDirectories = true
	panel.directoryURL = URL(fileURLWithPath: path)
	return panel.runModal() == .OK ? panel.url?.path : nil
}

// Only a single web address looks up straight away, so pasting other text by mistake starts nothing
func isWebAddress(_ text: String) -> Bool {
	guard !text.contains(where: \.isWhitespace), let url = URL(string: text), let host = url.host(), host.contains(".") else {
		return false
	}
	return url.scheme == "https" || url.scheme == "http"
}

func defaultFolder() -> URL {
	FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
		.appendingPathComponent("trackget", isDirectory: true)
}

// The built-in macOS DisclosureGroup only toggles from the chevron
struct ClickableDisclosure<Content: View>: View {
	let title: String
	@Binding var is_expanded: Bool
	@ViewBuilder let content: () -> Content

	var body: some View {
		DisclosureGroup(isExpanded: $is_expanded, content: content) {
			Text(title)
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
				.onTapGesture {
					withAnimation { is_expanded.toggle() }
				}
		}
	}
}
