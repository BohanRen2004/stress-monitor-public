import Foundation

/// "7h 15m", for sleep and other durations. Shared by iPhone and Watch.
func formatDuration(_ interval: TimeInterval) -> String {
    let minutes = Int((interval / 60).rounded())
    return tr("%@h %@m", "\(minutes / 60)", String(format: "%02d", minutes % 60))
}
