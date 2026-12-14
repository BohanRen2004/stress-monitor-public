import Charts
import StressCore
import SwiftUI

struct HeartView: View {
    @Environment(HeartViewModel.self) private var heart
    @Environment(StressViewModel.self) private var stress

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ScreenSubtitle(isDemo: heart.isDemo)
                    BetaNotice()
                    switch heart.phase {
                    case .idle, .loading:
                        ProgressView().padding(.top, 60)
                    case .unavailable:
                        MessageCard(title: tr("Health data unavailable"), message: tr("Health data is not available on this device."))
                    case .failed(let message):
                        MessageCard(title: tr("Could not read Health data"), message: message)
                    case .loaded:
                        ecgCard
                        bloodPressureCard
                    }
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .screenBackground()
            .navigationTitle(tr("Heart"))
            .refreshable { await heart.load(baseline: stress.baseline) }
            .task {
                #if DEBUG
                if DemoLaunch.isEnabled {
                    if stress.baseline == nil { stress.loadDemo() }
                    heart.loadDemo(baseline: stress.baseline)
                    return
                }
                #endif
                if heart.phase == .idle { await heart.load(baseline: stress.baseline) }
            }
            #if DEBUG
            .toolbar {
                if !DemoLaunch.isEnabled {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(tr("Demo data")) { heart.loadDemo(baseline: stress.baseline) }
                    }
                }
            }
            #endif
        }
    }

    private var ecgCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: tr("ECG"), systemImage: "waveform.path.ecg.rectangle.fill", tint: Palette.heart,
                          trailing: heart.ecgs.isEmpty ? nil : "\(heart.ecgs.count)")
            if heart.ecgs.isEmpty {
                Text(tr("No ECG recordings yet. Take one with the ECG app on Apple Watch Series 4 or later (not SE): hold your finger on the Digital Crown for 30 seconds."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(heart.ecgs) { ecg in
                    NavigationLink {
                        ECGDetailView(recording: ecg, stressScore: heart.stressNearECG[ecg.id])
                    } label: {
                        ECGRow(recording: ecg, stressScore: heart.stressNearECG[ecg.id])
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .card()
    }

    private var bloodPressureCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: tr("Blood pressure · last 90 days"), systemImage: "heart.text.square.fill", tint: Palette.strain)
            if let latest = heart.bloodPressure.last {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Int(latest.systolic.rounded()))/\(Int(latest.diastolic.rounded()))")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(tr("mmHg")).foregroundStyle(.secondary)
                    Spacer()
                    Text(latest.date.formatted(.dateTime.month().day().locale(L10n.locale)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                BloodPressureChart(readings: heart.bloodPressure)
            } else {
                Text(tr("No blood pressure readings. Apple Watch does not measure blood pressure values; readings from a cuff that syncs to Apple Health (such as Omron or Withings) will appear here."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

/// The "experimental, no diagnosis" note at the top of the Heart tab.
private struct BetaNotice: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(systemImage: "flask.fill", tint: Palette.fair, size: 36)
            VStack(alignment: .leading, spacing: 6) {
                Pill(text: tr("Beta"), tint: Palette.fair)
                Text(tr("Experimental. Shows ECG recordings from Apple's ECG app and blood pressure from a cuff synced to Apple Health. StressMonitor does not diagnose any heart condition."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

private struct ECGRow: View {
    let recording: ECGRecording
    let stressScore: StressScore?

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemImage: "waveform.path.ecg", tint: recording.classification.color, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(recording.classification.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(recording.classification.color)
                Text(recording.date.formatted(.dateTime.month().day().hour().minute().locale(L10n.locale)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if let bpm = recording.averageHeartRate {
                        Label(tr("%@ bpm", "\(Int(bpm.rounded()))"), systemImage: "heart.fill")
                            .foregroundStyle(.secondary)
                    }
                    if let stressScore {
                        Label(tr("Stress %@", "\(stressScore.value)"), systemImage: "gauge.with.dots.needle.33percent")
                            .foregroundStyle(stressScore.level.color)
                    }
                }
                .font(.caption.weight(.medium))
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }
}

private struct BloodPressureChart: View {
    let readings: [BloodPressureReading]

    var body: some View {
        Chart {
            ForEach(readings) { reading in
                LineMark(x: .value("Date", reading.date), y: .value("mmHg", reading.systolic),
                         series: .value("Type", tr("Systolic")))
                    .foregroundStyle(by: .value("Type", tr("Systolic")))
                PointMark(x: .value("Date", reading.date), y: .value("mmHg", reading.systolic))
                    .foregroundStyle(by: .value("Type", tr("Systolic")))
                LineMark(x: .value("Date", reading.date), y: .value("mmHg", reading.diastolic),
                         series: .value("Type", tr("Diastolic")))
                    .foregroundStyle(by: .value("Type", tr("Diastolic")))
                PointMark(x: .value("Date", reading.date), y: .value("mmHg", reading.diastolic))
                    .foregroundStyle(by: .value("Type", tr("Diastolic")))
            }
        }
        .chartForegroundStyleScale([tr("Systolic"): Palette.heart, tr("Diastolic"): Palette.strain])
        .chartYScale(domain: 40...180)
        .frame(height: 180)
    }
}
