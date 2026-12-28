import AppKit
import SwiftUI

struct DownloadView: View {
	@Bindable var model: Model
	let edit: (URL) -> Void
	@State private var show_more = false
	@State private var show_log = false
	@State private var show_update_prompt = false
	@AppStorage("output_folder") private var output_folder = defaultFolder().path
	@AppStorage("audio_format") private var audio_format = AudioFormat.mp3
	@AppStorage("remove_non_music") private var remove_non_music = true

	var body: some View {
		VStack(spacing: 0) {
			Form {
				Section {
					HStack {
						TextField("URL", text: $model.url, prompt: Text("https://…"))
						Button("Paste", systemImage: "doc.on.clipboard", action: pasteURL)
							.help("Paste URL from clipboard")
							.disabled(model.busy)
						Button("Look Up") { Task { await model.lookUp() } }
							.disabled(model.busy || model.url.isEmpty)
					}
				}

				Section {
					TextField("Title", text: $model.title)
					TextField("Artist", text: $model.artist)
					GenreField(genre: $model.genre, genres: model.genres)
					if let cover_url = model.cover_url {
						LabeledContent("Album cover") {
							AsyncImage(url: cover_url) { $0.resizable() } placeholder: { ProgressView().controlSize(.small) }
								.frame(width: 64, height: 64)
								.clipShape(.rect(cornerRadius: 4))
						}
					}
					ClickableDisclosure(title: "More details", is_expanded: $show_more) {
						TextField("Album", text: $model.album)
						TextField("All artists", text: $model.artists, prompt: Text("Artist; Featured artist"))
						TextField("Album artist", text: $model.album_artist)
						TextField("Year", text: $model.year)
						TextField("Track number", text: $model.track_number)
					}
				}

				if !model.title.isEmpty || !model.parts.isEmpty {
					partsSection
				}

				Section {
					HStack {
						LabeledContent("Folder") {
							Text(output_folder)
								.lineLimit(1)
								.truncationMode(.head)
						}
						Button("Choose…", action: chooseFolder)
					}
					Picker("Format", selection: $audio_format) {
						ForEach(AudioFormat.allCases) { format in
							Text(format.label).tag(format)
						}
					}
					Toggle("Remove non-music parts", isOn: $remove_non_music)
						.help("Cuts intros, skits and outros that SponsorBlock users have marked in music videos")
				}

				Section {
					ClickableDisclosure(title: "Log", is_expanded: $show_log) {
						ScrollView {
							Text(model.log)
								.font(.system(.caption, design: .monospaced))
								.textSelection(.enabled)
								.frame(maxWidth: .infinity, alignment: .leading)
						}
						.frame(height: 160)
					}
				}
			}
			.formStyle(.grouped)
			.disabled(model.busy)

			footer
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

	private var partsSection: some View {
		Section {
			Toggle(
				model.chapter_count > 1 ? "Split into \(model.chapter_count) tracks by chapter" : "Split into tracks",
				isOn: Binding(get: { model.split_parts }, set: { model.setSplit($0) })
			)
			if model.split_parts {
				ForEach($model.parts) { $part in
					let index = model.parts.firstIndex { $0.id == part.id } ?? 0
					HStack {
						Toggle("Include", isOn: $part.include)
							.labelsHidden()
						TextField("Start", text: $part.start_text, prompt: Text("m:ss"))
							.labelsHidden()
							.monospacedDigit()
							.frame(width: 64)
							.foregroundStyle(part.start == nil ? .red : .primary)
						TextField("Track", text: $part.track, prompt: Text(defaultTrackNumbers(model.parts.map(\.include))[index]))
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
							model.removePart(part.id)
						}
						.labelStyle(.iconOnly)
						.buttonStyle(.borderless)
						.disabled(model.parts.count <= 2)
					}
				}
				Button("Add part", systemImage: "plus.circle") { model.addPart() }
					.buttonStyle(.borderless)
			}
		} footer: {
			if model.split_parts {
				Text(
					model.parts_valid
						? "Album: \(model.parts_album) by \(model.parts_album_artist)"
						: "Start times must be m:ss, in order"
				)
				.foregroundStyle(model.parts_valid ? .secondary : Color.red)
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
			if let saved_file = model.saved_file {
				Button("Show in Finder") {
					NSWorkspace.shared.activateFileViewerSelecting([saved_file])
				}
				Button("Edit") { edit(saved_file) }
					.help("Trim or split this file in the Edit tab")
			}
			if model.can_download && trimmed(model.genre).isEmpty {
				NoGenreWarning()
			}
			Button("Download") {
				if model.should_offer_update {
					show_update_prompt = true
				} else {
					Task { await download() }
				}
			}
			.keyboardShortcut(.defaultAction)
			.disabled(!model.can_download)
		}
		.padding()
	}

	private func download() async {
		await model.download(to: URL(fileURLWithPath: output_folder), format: audio_format, remove_non_music: remove_non_music)
	}

	private func updateAndDownload() async {
		await model.updateYtDlp()
		if !model.update_available && model.can_download {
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

	private func chooseFolder() {
		output_folder = pickFolder(startingAt: output_folder) ?? output_folder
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
