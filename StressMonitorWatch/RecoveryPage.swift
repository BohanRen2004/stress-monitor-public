import StressCore
import SwiftUI

/// The second page: how rested you are and how hard to go today, with the load
/// so far. Tapping it opens the reasons.
struct RecoveryPage: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchRouter.self) private var router

    var body: some View {
        Group {
            if let plan = model.report?.plan {
                Button { router.path.append(.plan) } label: { page(plan) }.buttonStyle(.plain)
            } else if model.report == nil, model.phase == .idle || model.phase == .loading || model.isRefreshing {
                empty(tr("One moment…"), detail: "")
            } else {
                empty(tr("I can’t tell how rested you are"), detail: missingNight(model.report))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(.black, for: .tabView)
    }

    private func page(_ plan: DayPlan) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Buddy(mood: .rested, face: plan.recovery.zone.face, isLively: true).frame(width: 52, height: 52)
                Text(plan.recovery.zone.headline).font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            Text(plan.headline)
                .font(.system(size: 24, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            LoadBar(plan: plan).padding(.vertical, 3)
            Text(plan.nextStep)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .minimumScaleFactor(0.75)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
    }

    private func empty(_ title: String, detail: String) -> some View {
        VStack(spacing: 4) {
            Buddy(mood: .unsure, isLively: true).frame(maxWidth: 100, maxHeight: 100)
            Text(title).font(.system(size: 22, weight: .heavy)).lineLimit(3).minimumScaleFactor(0.6)
            Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(3).minimumScaleFactor(0.8)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 4)
    }
}

/// The load so far on the way to today's target, the lighter stretch.
private struct LoadBar: View {
    let plan: DayPlan

    var body: some View {
        GeometryReader { proxy in
            let place = { (strain: Double) in proxy.size.width * min(max(strain / 21, 0), 1) }
            let target = plan.targetStrain
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.fixed(0x333333))
                Capsule().fill(Palette.fixed(0x5B8DF5).opacity(0.45))
                    .frame(width: max(8, place(target.upperBound) - place(target.lowerBound)))
                    .offset(x: place(target.lowerBound))
                Capsule().fill(Palette.fixed(0x5B8DF5)).frame(width: max(9, place(plan.strain)))
            }
        }
        .frame(height: 9)
        .accessibilityHidden(true)
    }
}

/// Recovery, sleep and load behind the page, one row each.
struct PlanDetailView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        ScrollView {
            if let report = model.report, let plan = report.plan {
                VStack(spacing: 0) {
                    WatchRow(title: tr("Recovery"), value: plan.recovery.zone.headline, number: "\(plan.recovery.value)")
                    if let sleep = report.today?.sleep {
                        WatchRow(title: tr("Slept"), value: tr("%@, %@", formatDuration(sleep.asleep),
                                                               sleepAnswer(report.today?.sleepPerformance ?? 1)))
                    }
                    WatchRow(title: tr("HRV asleep"), value: tr("%@ ms", "\(Int(plan.recovery.nightlyHRVMs.rounded()))"))
                    WatchRow(title: tr("How much you’ve done"), value: plan.soFar)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(plan.headline).font(.body.weight(.bold))
                        LoadBar(plan: plan)
                        HStack {
                            Text(tr("Barely moved"))
                            Spacer()
                            Text(tr("All out"))
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        Text(plan.nextStep).font(.footnote).foregroundStyle(.secondary)
                        if let reservation = plan.reservation {
                            Text(reservation).font(.footnote).foregroundStyle(.secondary)
                        }
                        if plan.status != .tooMuch {
                            Text(tr("The lighter part is a good target for today."))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(tr("An estimate, not medical advice.")).font(.caption2).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 9)
                }
                .padding(.horizontal, 6)
            }
        }
        .navigationTitle(tr("Recovery"))
    }
}
