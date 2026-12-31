import Observation

// All tabs work on the same files, so only one of them can change a saved file at a time
@MainActor
@Observable
final class WriteLock {
	var is_held = false
}
