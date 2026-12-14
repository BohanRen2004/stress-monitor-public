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
                Text(tr("Lead I-like trace from Apple Watch. Grid lines are 1 second apart; scroll sideways to see the whole recording."))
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
                        Text("\(stressScore.value) · \(tr(stressScore.level.title))")
                            .foregroundStyle(stressScore.level.color)
                    }
                } else {
                    LabeledContent(tr("Stress at the time"), value: tr("No HRV reading within 2 hours"))
                }
            } footer: {
                Text(tr("The result is the classification from Apple's ECG app; StressMonitor does not analyze heart rhythm. If you have symptoms or feel unwell, contact a doctor."))
            }
        }
        .navigationTitle(tr("ECG"))
        .navigationBarTitleDisplayMode(.inline)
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
                .foregroundStyle(.red)
        }
        .chartXScale(domain: 0...(points.last?.time ?? 30))
        .chartXAxis {
            AxisMarks(values: .stride(by: 1.0)) { value in
                AxisGridLine().foregroundStyle(Color.red.opacity(0.25))
                AxisValueLabel {
                    if let seconds = value.as(Double.self) { Text("\(Int(seconds))s") }
                }
            }
        }
        .chartYAxis(.hidden)
    }
}
