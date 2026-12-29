import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
	@Bindable var editor: Editor
	let can_convert: Bool
	let converted: ([URL: URL]) -> Void
	let saved: (URL) -> Void
	@AppStorage("replace_thumbnails") private var replace_thumbnails = true
	@State private var drop_targeted = false
	@State private var show_help = false
	@AppStorage("output_folder") private var output_folder = defaultFolder().path

	var body: some View {
		VStack(spacing: 0) {
			if editor.file == nil {
				ContentUnavailableView {
					Label("No audio file", systemImage: "waveform")
				} description: {
					Text("Drop an audio file here, or open one.")
				} actions: {
					Button("Open…", action: openFile)
						.disabled(editor.busy)
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.background {
					RoundedRectangle(cornerRadius: 12)
						.strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
						.padding(16)
				}
			} else {
				Form {
					Section {
						VStack(spacing: 6) {
							WaveformView(editor: editor)
							OverviewBar(editor: editor)
						}
						controls
					} header: {
						HStack {
							Text(editor.file?.lastPathComponent ?? "")
								.lineLimit(1)
								.truncationMode(.middle)
							Spacer()
							suggestMenu
							ConvertMenu(files: [editor.file].compactMap(\.self)) { format in
								Task { converted(await editor.convert(to: format)) }
							}
							.menuStyle(.borderlessButton)
							.disabled(!can_convert)
							Button("Help", systemImage: "questionmark.circle") { show_help.toggle() }
								.labelStyle(.iconOnly)
								.buttonStyle(.borderless)
								.popover(isPresented: $show_help, arrowEdge: .bottom) { WaveformHelp() }
							Button("Open…", action: openFile)
								.buttonStyle(.borderless)
						}
					}

					Section {
						coverRow
						TextField("Title", text: $editor.title)
						TextField("Artist", text: $editor.artist)
						GenreField(genre: $editor.genre, genres: editor.genres)
						if !editor.album_choices.isEmpty {
							AlbumPicker(label: "Album from Apple", name: editor.apple_album?.name ?? "", cover: nil, albums: editor.album_choices, chosen: editor.apple_album, choose: editor.useAlbum)
						}
						TextField("Album", text: $editor.album)
						TextField("Album artist", text: $editor.album_artist)
						TextField("Year", text: $editor.year)
						if !editor.is_split {
							TextField("Track number", text: $editor.track_number)
						}
						TextField("Disc number", text: $editor.disc_number)
					} header: {
						HStack {
							Text("Details")
							Spacer()
							Button("Find Details") { Task { await editor.findDetails(replaces_thumbnail: replace_thumbnails) } }
								.disabled(trimmed(editor.title).isEmpty || trimmed(editor.artist).isEmpty)
								.help("Searches Apple's music catalogue by title and artist")
						}
					}

					if editor.is_split {
						partsSection
					}
				}
				.formStyle(.grouped)
				.disabled(editor.busy)
			}
			footer
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.contentShape(Rectangle())
		.dropDestination(for: URL.self) { urls, _ in
			guard let url = urls.first, isAudio(url) else {
				return false
			}
			Task { await editor.open(url) }
			return true
		} isTargeted: { targeted in
			drop_targeted = targeted
		}
		.overlay {
			if drop_targeted {
				RoundedRectangle(cornerRadius: 12)
					.strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
					.background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
					.padding(8)
					.allowsHitTesting(false)
			}
		}
	}

	private var coverRow: some View {
		LabeledContent("Cover") {
			HStack {
				AlbumCover(url: editor.cover, size: 64)
				Button("Choose…", action: chooseCover)
				if editor.new_cover != nil {
					Button("Keep Old") { editor.new_cover = nil }
				}
			}
		}
	}

	private var suggestMenu: some View {
		Menu("Suggest", systemImage: "wand.and.stars") {
			Button("Split at \(editor.chapter_cuts.count + 1) Chapters", action: editor.splitAtChapters)
				.disabled(editor.chapter_cuts.isEmpty)
			Button("Split at \(editor.silence_cuts.count) Silences", action: editor.splitAtSilences)
				.disabled(editor.silence_cuts.isEmpty)
			Divider()
			Button("Trim Non-Music Sections") { editor.trimTo(editor.non_music) }
				.disabled(!editor.canTrimTo(editor.non_music))
			Button("Trim Silence") { editor.trimTo(editor.silences) }
				.disabled(!editor.canTrimTo(editor.silences))
		}
		.menuStyle(.borderlessButton)
		.fixedSize()
		.help("Purple lines are chapters, red areas are non-music sections from SponsorBlock, grey areas are silence")
	}

	private var controls: some View {
		HStack {
			Button(editor.playing ? "Pause" : "Play", systemImage: editor.playing ? "pause.fill" : "play.fill") {
				editor.togglePlay()
			}
			.labelStyle(.iconOnly)
			.frame(width: 28)
			Text("\(preciseTime(editor.playhead)) / \(clockTime(editor.duration))")
				.monospacedDigit()
				.foregroundStyle(.secondary)
			Spacer()
			ControlGroup {
				Button("Zoom Out", systemImage: "minus.magnifyingglass") { editor.zoomAroundPlayhead(by: 0.5) }
					.keyboardShortcut("-", modifiers: .command)
					.disabled(!editor.is_zoomed)
				Button("Zoom In", systemImage: "plus.magnifyingglass") { editor.zoomAroundPlayhead(by: 2) }
					.keyboardShortcut("=", modifiers: .command)
					.disabled(editor.view_length <= Editor.shortest_view)
			}
			.fixedSize()
			Button("Set Start", action: editor.setStart)
				.help("Cut everything before the playhead")
			Button("Set End", action: editor.setEnd)
				.help("Cut everything after the playhead")
			Button("Split Here", action: editor.split)
				.help("Start a new track at the playhead")
				.disabled(!editor.can_split)
		}
	}

	private var partsSection: some View {
		Section {
			ForEach(editor.parts) { part in
				let index = editor.parts.firstIndex { $0.id == part.id } ?? 0
				let range = editor.boundaries.indices.contains(index + 1) ? "\(clockTime(editor.boundaries[index]))–\(clockTime(editor.boundaries[index + 1]))" : ""
				HStack {
					Toggle("Include", isOn: partBinding(part.id).include)
						.labelsHidden()
					Text(range)
						.monospacedDigit()
						.foregroundStyle(.secondary)
						.frame(width: 96, alignment: .leading)
					TextField("Track", text: partBinding(part.id).track, prompt: Text(editor.part_tracks[index]))
						.labelsHidden()
						.monospacedDigit()
						.frame(width: 44)
						.disabled(!part.include)
						.help("Track number, such as 3 or 3/9")
					TextField("Title", text: partBinding(part.id).title, prompt: Text("Title"))
						.labelsHidden()
						.disabled(!part.include)
					TextField("Artist", text: partBinding(part.id).artist, prompt: Text("Artist"))
						.labelsHidden()
						.disabled(!part.include)
					Button("Join with the part before", systemImage: "minus.circle") {
						if let index = editor.parts.firstIndex(where: { $0.id == part.id }) {
							editor.merge(index)
						}
					}
					.labelStyle(.iconOnly)
					.buttonStyle(.borderless)
					.disabled(index == 0)
				}
			}
		} header: {
			Text("Tracks")
		} footer: {
			Text("Album: \(editor.parts_album) by \(editor.parts_album_artist)")
				.foregroundStyle(.secondary)
		}
	}

	// Rows look parts up by id, because a row can still render once while a new file replaces the parts
	private func partBinding(_ id: EditPart.ID) -> Binding<EditPart> {
		Binding(
			get: { editor.parts.first { $0.id == id } ?? EditPart(title: "", artist: "") },
			set: { part in
				if let index = editor.parts.firstIndex(where: { $0.id == id }) {
					editor.parts[index] = part
				}
			}
		)
	}

	private var footer: some View {
		HStack(spacing: 12) {
			if editor.busy {
				ProgressView().controlSize(.small)
			}
			Text(editor.status)
				.foregroundStyle(.secondary)
				.lineLimit(1)
				.truncationMode(.middle)
			Spacer()
			if let saved_file = editor.saved_file {
				Button("Show in Finder") {
					NSWorkspace.shared.activateFileViewerSelecting([saved_file])
				}
			}
			if editor.can_save && trimmed(editor.genre).isEmpty {
				NoGenreWarning()
			}
			Button(editor.is_split ? "Save \(editor.parts.filter(\.include).count) Tracks" : "Save as New File") {
				Task { await editor.save(to: URL(fileURLWithPath: output_folder)) }
			}
			.keyboardShortcut(editor.changes_audio ? .defaultAction : nil)
			.disabled(!editor.can_save)
			.help("Saves to \(output_folder) and keeps this file as it is")
			if !editor.changes_audio {
				Button("Save", action: saveChanges)
					.keyboardShortcut(.defaultAction)
					.disabled(!editor.can_save_changes)
					.help("Changes the tags and cover of this file")
			}
		}
		.padding()
	}

	private func saveChanges() {
		Task {
			if let file = editor.file, await editor.saveChanges() {
				saved(file)
			}
		}
	}

	private func chooseCover() {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.image]
		if panel.runModal() == .OK, let picture = panel.url {
			editor.useCover(picture)
		}
	}

	private func openFile() {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.audio]
		panel.directoryURL = editor.file?.deletingLastPathComponent() ?? URL(fileURLWithPath: output_folder)
		if panel.runModal() == .OK, let url = panel.url {
			Task { await editor.open(url) }
		}
	}
}

private struct WaveformHelp: View {
	private let rows: [(String, String)] = [
		("Click", "Move the playhead"),
		("Space", "Play or pause from the playhead"),
		("Drag a white handle", "Trim the start or end"),
		("Split Here", "Start a new track at the playhead"),
		("Drag an orange line", "Move a split"),
		("Pinch, or ⌘ and scroll", "Zoom around the pointer"),
		("⌘= and ⌘−", "Zoom around the playhead"),
		("Swipe sideways", "Scroll when zoomed in"),
		("Drag the bar below", "Scroll to any part of the song"),
	]

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text("Waveform").font(.headline)
			Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
				ForEach(rows, id: \.0) { row in
					GridRow {
						Text(row.0).fontWeight(.medium)
						Text(row.1).foregroundStyle(.secondary)
					}
				}
			}
			Divider()
			Text("Markings").font(.headline)
			Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
				GridRow {
					Text("Purple line").foregroundStyle(.purple).fontWeight(.medium)
					Text("Chapter start").foregroundStyle(.secondary)
				}
				GridRow {
					Text("Red area").foregroundStyle(.red).fontWeight(.medium)
					Text("Non-music section, from SponsorBlock").foregroundStyle(.secondary)
				}
				GridRow {
					Text("Grey area").fontWeight(.medium)
					Text("Silence").foregroundStyle(.secondary)
				}
			}
			Text("Handles and splits snap to markings. The Suggest menu applies them all at once.")
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
		.padding()
		.frame(width: 380)
	}
}

func isAudio(_ url: URL) -> Bool {
	UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true
}

struct WaveformView: View {
	@Bindable var editor: Editor
	@State private var dragging: Marker?
	@State private var pinch_scale = 1.0
	@State private var pointer = PointerState()
	@FocusState private var focused: Bool

	var body: some View {
		GeometryReader { geometry in
			let width = geometry.size.width
			Canvas { context, size in
				draw(in: &context, size: size)
			}
			.contentShape(Rectangle())
			.gesture(
				DragGesture(minimumDistance: 0)
					.onChanged { value in
						let marker = dragging ?? nearestMarker(x: value.startLocation.x, width: width)
						dragging = marker
						editor.move(marker, to: snapped(time(x: value.location.x, width: width), width: width))
						focused = true
					}
					.onEnded { _ in dragging = nil }
			)
			.simultaneousGesture(
				MagnifyGesture()
					.onChanged { value in
						editor.zoom(by: value.magnification / pinch_scale, around: time(x: value.startLocation.x, width: width))
						pinch_scale = value.magnification
					}
					.onEnded { _ in pinch_scale = 1 }
			)
			.onContinuousHover { phase in
				pointer.width = width
				if case .active(let location) = phase {
					pointer.x = location.x
				} else {
					pointer.x = nil
				}
			}
		}
		.frame(height: 140)
		.focusable()
		.focused($focused)
		.focusEffectDisabled()
		.onKeyPress(.space) {
			editor.togglePlay()
			return .handled
		}
		.onAppear {
			pointer.start(editor)
			focused = true
		}
		// Space only reaches a focused view, so a newly opened file takes focus
		.onChange(of: editor.file) { focused = true }
		.onDisappear { pointer.stop() }
		.help("Click to move the playhead and drag the handles. Pinch or ⌘-scroll to zoom, swipe sideways to scroll. Space plays and pauses.")
	}

	private func time(x: Double, width: Double) -> Double {
		guard width > 0 else {
			return 0
		}
		return editor.view_start + min(max(x / width, 0), 1) * editor.view_length
	}

	private func position(_ time: Double, width: Double) -> Double {
		editor.view_length > 0 ? (time - editor.view_start) / editor.view_length * width : 0
	}

	// Pulls a dragged marker onto a nearby suggestion, so splits land exactly on a chapter or silence
	private func snapped(_ time: Double, width: Double) -> Double {
		let reach = 6 * editor.view_length / max(width, 1)
		let nearest = editor.snap_points.min { abs($0 - time) < abs($1 - time) }
		if let nearest, abs(nearest - time) < reach {
			return nearest
		}
		return time
	}

	// Grabs a marker within a few points of the click, otherwise the click moves the playhead
	private func nearestMarker(x: Double, width: Double) -> Marker {
		let candidates = editor.cuts.indices.map { Marker.cut($0) } + [.start, .end]
		let nearest = candidates.min { abs(position(editor.markerTime($0), width: width) - x) < abs(position(editor.markerTime($1), width: width) - x) }
		if let nearest, abs(position(editor.markerTime(nearest), width: width) - x) < 8 {
			return nearest
		}
		return .playhead
	}

	private func band(_ span: Span, width: Double, height: Double) -> CGRect {
		let start = position(span.start, width: width)
		return CGRect(x: start, y: 0, width: max(1, position(span.end, width: width) - start), height: height)
	}

	private func draw(in context: inout GraphicsContext, size: CGSize) {
		let width = size.width
		let wave_height = size.height
		let middle = wave_height / 2

		context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6), with: .color(.secondary.opacity(0.08)))
		for span in editor.silences {
			context.fill(Path(band(span, width: width, height: wave_height)), with: .color(.secondary.opacity(0.15)))
		}
		for span in editor.non_music {
			context.fill(Path(band(span, width: width, height: wave_height)), with: .color(.red.opacity(0.15)))
		}
		for chapter in editor.chapters {
			let x = position(chapter.start_time, width: width)
			var line = Path()
			line.move(to: CGPoint(x: x, y: 0))
			line.addLine(to: CGPoint(x: x, y: wave_height))
			context.stroke(line, with: .color(.purple), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
		}

		// Each column shows the loudest peak in its time span, so detail survives at every zoom level
		let peaks = editor.peaks
		if !peaks.isEmpty && editor.duration > 0 {
			let peaks_per_second = Double(peaks.count) / editor.duration
			let column = 2.0
			var inside = Path()
			var outside = Path()
			var x = 0.0
			while x < width {
				let from_time = time(x: x, width: width)
				let first = min(Int(from_time * peaks_per_second), peaks.count - 1)
				let last = min(max(first + 1, Int(time(x: x + column, width: width) * peaks_per_second)), peaks.count)
				let peak = peaks[first..<last].max() ?? 0
				let height = max(1, Double(peak) * (wave_height - 12))
				let bar = CGRect(x: x, y: middle - height / 2, width: column - 0.5, height: height)
				if from_time >= editor.trim_start && from_time <= editor.trim_end {
					inside.addRect(bar)
				} else {
					outside.addRect(bar)
				}
				x += column
			}
			context.fill(outside, with: .color(.secondary.opacity(0.35)))
			context.fill(inside, with: .color(.accentColor))
		}

		for x in [position(editor.trim_start, width: width), position(editor.trim_end, width: width)] {
			context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: wave_height)), with: .color(.primary))
			context.fill(Path(ellipseIn: CGRect(x: x - 5, y: 0, width: 10, height: 10)), with: .color(.primary))
		}
		for cut in editor.cuts {
			let x = position(cut, width: width)
			context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: wave_height)), with: .color(.orange))
			context.fill(Path(ellipseIn: CGRect(x: x - 5, y: wave_height - 10, width: 10, height: 10)), with: .color(.orange))
		}
		let playhead_x = position(editor.playhead, width: width)
		context.fill(Path(CGRect(x: playhead_x - 0.75, y: 0, width: 1.5, height: wave_height)), with: .color(.red))

	}
}

// Shows the whole song: the visible part as a thumb to drag, plus the playhead and split points
struct OverviewBar: View {
	@Bindable var editor: Editor
	@State private var grab_offset: Double?

	var body: some View {
		GeometryReader { geometry in
			let width = geometry.size.width
			Canvas { context, size in
				draw(in: &context, size: size)
			}
			.contentShape(Rectangle())
			.gesture(
				DragGesture(minimumDistance: 0)
					.onChanged { value in
						let time = time(x: value.location.x, width: width)
						if grab_offset == nil {
							let start_time = self.time(x: value.startLocation.x, width: width)
							let on_thumb = start_time >= editor.view_start && start_time <= editor.view_start + editor.view_length
							grab_offset = on_thumb ? start_time - editor.view_start : editor.view_length / 2
						}
						editor.pan(to: time - (grab_offset ?? 0))
					}
					.onEnded { _ in grab_offset = nil }
			)
		}
		.frame(height: 14)
		.help("Drag to scroll the waveform")
	}

	private func time(x: Double, width: Double) -> Double {
		width > 0 ? min(max(x / width, 0), 1) * editor.duration : 0
	}

	private func draw(in context: inout GraphicsContext, size: CGSize) {
		guard editor.duration > 0 else {
			return
		}
		let scale = size.width / editor.duration
		let track = CGRect(x: 0, y: 4, width: size.width, height: size.height - 8)
		context.fill(Path(roundedRect: track, cornerRadius: 3), with: .color(.secondary.opacity(0.15)))
		let thumb = CGRect(x: editor.view_start * scale, y: 2, width: max(8, editor.view_length * scale), height: size.height - 4)
		context.fill(Path(roundedRect: thumb, cornerRadius: 4), with: .color(.secondary.opacity(editor.is_zoomed ? 0.45 : 0.2)))
		for cut in editor.cuts {
			context.fill(Path(CGRect(x: cut * scale - 1, y: 0, width: 2, height: size.height)), with: .color(.orange))
		}
		context.fill(Path(CGRect(x: editor.playhead * scale - 1, y: 0, width: 2, height: size.height)), with: .color(.red))
	}
}

// SwiftUI has no scroll wheel events on macOS, so a local event monitor handles them while the pointer is over the waveform
@MainActor
final class PointerState {
	var x: Double?
	var width = 0.0
	private var monitor: Any?

	func start(_ editor: Editor) {
		stop()
		monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
			let delta_x = Double(event.scrollingDeltaX)
			let delta_y = Double(event.scrollingDeltaY)
			let zooming = event.modifierFlags.contains(.command)
			let handled = MainActor.assumeIsolated {
				self?.scroll(editor, delta_x: delta_x, delta_y: delta_y, zooming: zooming) ?? false
			}
			return handled ? nil : event
		}
	}

	private func scroll(_ editor: Editor, delta_x: Double, delta_y: Double, zooming: Bool) -> Bool {
		guard let x, width > 0, editor.view_length > 0 else {
			return false
		}
		let seconds_per_point = editor.view_length / width
		if zooming {
			editor.zoom(by: exp(delta_y * 0.01), around: editor.view_start + x * seconds_per_point)
			return true
		}
		// Vertical scrolling without ⌘ still scrolls the page
		guard abs(delta_x) > abs(delta_y) else {
			return false
		}
		editor.pan(to: editor.view_start - delta_x * seconds_per_point)
		return true
	}

	func stop() {
		if let monitor {
			NSEvent.removeMonitor(monitor)
		}
		monitor = nil
	}
}
