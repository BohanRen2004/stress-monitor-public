import StressCore
import SwiftUI

extension WatchModel {
    func hrvStatus(at now: Date) -> HRVStatus {
        var daysLeft: Int?
        if case .collecting(let days, let needed) = phase { daysLeft = needed - days }
        return HRVStatus(score: analysis?.current, baseline: analysis?.baseline, daysLeft: daysLeft, now: now)
    }
}

/// The last HRV as one number and where it lies next to what is usual.
struct HRVPage: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        TimelineView(.everyMinute) { context in
            let status = model.hrvStatus(at: model.demoClock ?? context.date)
            ScrollView {
                VStack(spacing: 2) {
                    Buddy(mood: status.mood, face: status.face).frame(width: 58, height: 58)
                    Text(status.headline)
                        .font(.headline.weight(.heavy))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if let milliseconds = status.milliseconds, let range = status.usualRange {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(milliseconds)").font(.system(size: 42, weight: .heavy)).monospacedDigit()
                            Text(tr("milliseconds")).font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        RangeBar(value: milliseconds, range: range, isFresh: status.isFresh)
                            .padding(.horizontal, 4)
                            .padding(.bottom, 6)
                        small(tr("Usually %@ to %@. Higher is more relaxed.", "\(range.lowerBound)", "\(range.upperBound)"))
                        if let measured = status.measured { small(tr("Measured %@", measured)) }
                    }
                    small(status.advice).padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 6)
            }
        }
        .navigationTitle("HRV")
    }

    private func small(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The usual range as a blue stretch and the reading as a dot.
private struct RangeBar: View {
    let value: Int
    let range: ClosedRange<Int>
    let isFresh: Bool

    var body: some View {
        // As much room outside the usual range and the reading as the range is wide.
        let room = Double(max(range.upperBound - range.lowerBound, 4))
        let start = Double(min(value, range.lowerBound)) - room
        let length = Double(max(value, range.upperBound)) + room - start
        GeometryReader { proxy in
            let width = proxy.size.width
            let place = { (number: Int) in width * (Double(number) - start) / length }
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.fixed(0x333333)).frame(height: 9)
                Capsule().fill(Palette.fixed(0x5B8DF5))
                    .frame(width: place(range.upperBound) - place(range.lowerBound), height: 9)
                    .offset(x: place(range.lowerBound))
                Circle()
                    .fill(dot)
                    .overlay(Circle().stroke(.black, lineWidth: 2))
                    .frame(width: 18, height: 18)
                    .offset(x: place(value) - 9)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }

    private var dot: Color {
        guard isFresh else { return Palette.fixed(0xB0B0B8) }
        return value < range.lowerBound ? Palette.fixed(0xF4683F) : .white
    }
}
