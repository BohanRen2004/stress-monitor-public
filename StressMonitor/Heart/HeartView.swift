import Charts
import StressCore
import SwiftUI

/// ECG recordings from Apple's ECG app and blood pressure from a cuff. Shown
/// as they are: this app reads no diagnosis into either.
struct HeartView: View {
    @Environment(HeartViewModel.self) private var heart
    @Environment(StressViewModel.self) private var stress

    private let theme = Theme.rested

    var body: some View {
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                Buddy(mood: .rested, isLively: true).frame(width: 130, height: 130)
                switch heart.phase {
                case .idle, .loading:
                    Headline(title: tr("One moment…"), detail: tr("Looking for your recordings"), theme: theme)
                case .unavailable:
                    Headline(title: tr("I need an iPhone with an Apple Watch"), detail: tr("This device has no health data."), theme: theme)
                case .failed(let message):
                    Headline(title: tr("I couldn’t read your health data"), detail: message, theme: theme).padding(.bottom, 20)
                    MainButton(title: tr("Try again"), theme: theme) { Task { await heart.load(baseline: stress.baseline) } }
                case .loaded:
                    Headline(title: tr("Your heart records"),
                             detail: tr("ECGs from your watch, blood pressure from your cuff"), theme: theme)
                        .padding(.bottom, 24)
                    section(tr("ECG"))
                    ecgs
                    section(tr("Blood pressure"))
                    bloodPressure
                }
                SmallPrint(text: tr("Beta. I only show your recordings. I can’t diagnose heart conditions. If you feel unwell, see a doctor."), theme: theme)
                    .padding(.top, 24)
            }
        }
        .refreshable { await heart.load(baseline: stress.baseline) }
        .task {
            guard !DemoLaunch.isEnabled else { return }
            if heart.phase == .idle { await heart.load(baseline: stress.baseline) }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.title2.weight(.heavy))
            .foregroundStyle(theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
    }

    @ViewBuilder
    private var ecgs: some View {
        if heart.ecgs.isEmpty {
            Text(tr("None yet. Open the ECG app on your watch and rest a finger on the Digital Crown for 30 seconds. You need Series 4 or later (not SE)."))
                .font(.body)
                .foregroundStyle(theme.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
        } else {
            ForEach(Array(heart.ecgs.enumerated()), id: \.element.id) { index, ecg in
                if index > 0 { RowLine(theme: theme) }
                NavigationLink {
                    ECGDetailView(recording: ecg, stressScore: heart.stressNearECG[ecg.id])
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ecg.classification.title).font(.body.weight(.bold)).foregroundStyle(ecg.classification.color)
                            Text(ecg.date.formatted(.dateTime.month().day().hour().minute().locale(L10n.locale)))
                                .font(.subheadline)
                                .foregroundStyle(theme.sub)
                        }
                        Spacer(minLength: 8)
                        if let bpm = ecg.averageHeartRate {
                            Text(tr("%@ bpm", "\(Int(bpm.rounded()))")).font(.callout).foregroundStyle(theme.sub)
                        }
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(theme.ink.opacity(0.6))
                    }
                    .frame(minHeight: 66)
                    .contentShape(Rectangle())
                }
                .buttonStyle(Press())
            }
        }
    }

    @ViewBuilder
    private var bloodPressure: some View {
        if let latest = heart.bloodPressure.last {
            FactRow(
                title: "\(Int(latest.systolic.rounded())) / \(Int(latest.diastolic.rounded()))",
                value: latest.date.formatted(.dateTime.month().day().locale(L10n.locale)),
                detail: tr("Latest reading, in mmHg. Below: the last 90 days."), theme: theme
            )
            BloodPressureChart(readings: heart.bloodPressure)
        } else {
            Text(tr("None yet. Your watch can’t take blood pressure readings. If your cuff syncs with Apple Health, they’ll show up here."))
                .font(.body)
                .foregroundStyle(theme.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
        }
    }
}

private struct BloodPressureChart: View {
    let readings: [BloodPressureReading]

    var body: some View {
        Chart {
            ForEach(readings) { reading in
                LineMark(x: .value("Date", reading.date), y: .value("mmHg", reading.systolic),
                         series: .value("Type", tr("Systolic (upper)")))
                    .foregroundStyle(by: .value("Type", tr("Systolic (upper)")))
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                LineMark(x: .value("Date", reading.date), y: .value("mmHg", reading.diastolic),
                         series: .value("Type", tr("Diastolic (lower)")))
                    .foregroundStyle(by: .value("Type", tr("Diastolic (lower)")))
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
        .chartForegroundStyleScale([tr("Systolic (upper)"): Palette.fixed(0x3F74E3), tr("Diastolic (lower)"): Palette.fixed(0x807CE6)])
        .chartYScale(domain: 40...180)
        // Room for the last date, which starts at the newest reading.
        .chartXScale(range: .plotDimension(endPadding: 32))
        .chartXAxis {
            AxisMarks { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.defaultDigits).day().locale(L10n.locale))
            }
        }
        .frame(height: 180)
    }
}
