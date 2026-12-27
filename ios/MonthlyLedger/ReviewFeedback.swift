import AudioToolbox
import SwiftUI

struct ReviewFeedback: DynamicProperty {
    @AppStorage("reviewSoundEffects") private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Two short bubble pops. System Sound Services honours silent mode.
    private static let completion: SystemSoundID = {
        guard let url = Bundle.main.url(forResource: "ReviewComplete", withExtension: "wav") else { return 1057 }
        var sound: SystemSoundID = 0
        return AudioServicesCreateSystemSoundID(url as CFURL, &sound) == 0 ? sound : 1057
    }()

    enum Action { case skip, confirm, complete }

    var control: some View {
        Button { enabled.toggle() } label: {
            Image(systemName: enabled ? "bell" : "bell.slash")
        }
        .accessibilityLabel("Confirmation sound")
        .accessibilityValue(enabled ? "On" : "Off")
        .accessibilityIdentifier("review.effects")
    }

    func advance(_ action: Action, update: () -> Void) {
        if enabled && action != .skip {
            AudioServicesPlaySystemSound(action == .complete ? Self.completion : 1057)
        }
        let animation = Animation.smooth(duration: 0.26)
        withAnimation(reduceMotion ? nil : animation, update)
    }
}
