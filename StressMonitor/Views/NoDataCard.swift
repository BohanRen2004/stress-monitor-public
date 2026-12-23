import SwiftUI

/// Shown when Health returned no HRV at all. iOS never tells an app whether
/// reading was denied, so the card names both possible reasons and what to do
/// about each, instead of letting someone wait for days that never count.
struct NoDataCard: View {
    let retry: () async -> Void
    @Environment(\.openURL) private var openURL
    @State private var isRetrying = false

    /// The name iOS lists the app under, which follows the system language.
    private var appName: String {
        Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String
            ?? Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String
            ?? "StressMonitor"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("No stress data yet")).font(.title2.weight(.bold))
                Text(tr("It is usually one of these two things:"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            reason(
                number: 1,
                title: tr("Access is not turned on"),
                detail: tr("In the Health app, tap your picture at the top right, then Apps, then %@, and turn everything on.", appName)
            )
            reason(
                number: 2,
                title: tr("Your Apple Watch has not measured yet"),
                detail: tr("Wear it and sit still for a few minutes. The first measurement can take a few hours to show up here.")
            )
            VStack(spacing: 10) {
                Button {
                    if let url = URL(string: "x-apple-health://") { openURL(url) }
                } label: {
                    Text(tr("Open the Health app")).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    isRetrying = true
                    Task {
                        await retry()
                        isRetrying = false
                    }
                } label: {
                    Text(isRetrying ? tr("Checking…") : tr("Check again")).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderless)
                .disabled(isRetrying)
            }
            .controlSize(.large)
        }
        .card()
    }

    private func reason(number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Palette.accent)
                .frame(width: 28, height: 28)
                .background(Palette.accent.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
