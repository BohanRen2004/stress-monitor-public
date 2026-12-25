import Foundation

/// "7h 15m", for sleep and other durations. Shared by iPhone and Watch.
func formatDuration(_ interval: TimeInterval) -> String {
    let minutes = Int((interval / 60).rounded())
    return tr("%@h %@m", "\(minutes / 60)", String(format: "%02d", minutes % 60))
}

/// "just now", "12 min ago", "3 h ago".
func timeAgo(_ date: Date, now: Date) -> String {
    let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
    if minutes < 1 { return tr("just now") }
    if minutes < 60 { return tr("%@ min ago", "\(minutes)") }
    return tr("%@ h ago", "\(minutes / 60)")
}
