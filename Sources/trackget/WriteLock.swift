import Observation

// The Library and the Edit tab work on the same files, so only one of them can write at a time
@MainActor
@Observable
final class WriteLock {
	var is_held = false
}
