import Charts
import StressCore
import SwiftUI

struct ECGDetailView: View {
    @Environment(HeartViewModel.self) private var heart
    let recording: ECGRecording
    let stressScore: StressScore?

    @State private var points: [ECGPoint] = []
    @State private var error: String?

    /// Horizontal space per second of recording, like ECG paper.
    private let pointsPerSecond: CGFloat = 90

    private let theme = Theme.rested

    var body: some View {
        List {
            Section {
                if let error {
                    Text(error).foregroundStyle(.secondary)
                } else if points.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    ScrollView(.horizontal) {
                        waveform
                            .frame(width: pointsPerSecond * CGFloat(points.last?.time ?? 30), height: 220)
                            .padding(.vertical, 8)
                    }
                }
            } footer: {
                Text(tr("Swipe sideways to see the whole recording. One gap between lines is 1 second."))
            }

            Section {
                LabeledContent(tr("Result (from Apple)")) {
                    Text(recording.classification.title).foregroundStyle(recording.classification.color)
                }
                LabeledContent(tr("Recorded"), value: recording.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.locale)))
                if let bpm = recording.averageHeartRate {
                    LabeledContent(tr("Average heart rate"), value: tr("%@ bpm", "\(Int(bpm.rounded()))"))
                }
                if let stressScore {
                    LabeledContent(tr("Stress at the time")) {
                        Text(stressScore.level.headline)
                    }
                } else {
                    LabeledContent(tr("Stress at the time"), value: tr("Not measured"))
                }
            } footer: {
                Text(tr("The result comes from Apple's ECG app. I do not analyze your heart rhythm. If you feel unwell, see a doctor."))
            }
        }
        .scrollContentBackground(.hidden)
        .foregroundStyle(theme.ink)
        .navigationTitle(tr("ECG"))
        .detailBar(theme)
        .task {
            do {
                points = try await heart.waveform(for: recording)
                if points.isEmpty { error = tr("This recording has no waveform data.") }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private var waveform: some View {
        Chart(points) { point in
            LineMark(x: .value("Seconds", point.time), y: .value("µV", point.microvolts))
                .lineStyle(StrokeStyle(lineWidth: 1.2))
                .foregroundStyle(Palette.fixed(0xF4683F))
        }
        .chartXScale(domain: 0...(points.last?.time ?? 30))
        .chartXAxis {
            AxisMarks(values: .stride(by: 1.0)) { value in
                AxisGridLine().foregroundStyle(theme.line)
                AxisValueLabel {
                    if let seconds = value.as(Double.self) { Text("\(Int(seconds))s") }
                }
            }
        }
        .chartYAxis(.hidden)
    }
}
