import StressCore
import SwiftUI

/// A one-tap check-in: how do you feel right now?
struct MoodPicker: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                Text(tr("How do you feel?"))
                    .font(.system(size: 20, weight: .heavy))
                    .padding(.bottom, 4)
                ForEach(Array(Mood.allCases.reversed())) { mood in
                    Button {
                        // Only a current score is worth comparing with the feeling.
                        let now = model.demoClock ?? .now
                        let isFresh = model.phase == .ready && model.freshness(at: now) == .fresh
                        let stress = isFresh ? model.analysis?.current?.value : nil
                        WellbeingLog.shared.log(mood, stress: stress, at: now)
                        Haptics.success()
                        dismiss()
                    } label: {
                        HStack(spacing: 14) {
                            Buddy(mood: BuddyMood(mood)).frame(width: 46, height: 46)
                            Text(mood.title).font(.system(.title3).weight(.heavy))
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
