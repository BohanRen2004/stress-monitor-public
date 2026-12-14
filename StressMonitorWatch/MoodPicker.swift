import StressCore
import SwiftUI

/// A one-tap check-in: how do you feel right now?
struct MoodPicker: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text(tr("How do you feel?"))
                    .font(.headline)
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
                        HStack(spacing: 10) {
                            Image(systemName: mood.systemImage)
                                .foregroundStyle(mood.tint)
                                .frame(width: 24)
                            Text(mood.title)
                            Spacer()
                        }
                    }
                    .tint(mood.tint)
                }
            }
        }
    }
}
