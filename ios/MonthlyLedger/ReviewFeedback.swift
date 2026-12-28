import AVFAudio
import SwiftUI

// Confine the player and session setup to one queue so a cue never blocks navigation.
private final class ReviewAudio: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "MonthlyLedger.ReviewAudio", qos: .userInitiated)
    static let shared = ReviewAudio()
    private var player: AVAudioPlayer?

    func stop() { queue.async { self.stopCurrent() } }

    func play(_ name: String) { queue.async { self.start(name) } }

    private func stopCurrent() {
        player?.stop()
        player = nil
    }

    private func start(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else { return }
        stopCurrent()
        do {
            // Ambient mixes with other apps and follows the Ring/Silent switch.
            try AVAudioSession.sharedInstance().setCategory(.ambient)
            let next = try AVAudioPlayer(contentsOf: url)
            next.delegate = self
            player = next
            if next.play() {
                #if targetEnvironment(simulator)
                NSLog("Ledger reward started %@ %.2f", name, next.duration)
                #endif
            }
        } catch { stopCurrent() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        #if targetEnvironment(simulator)
        NSLog("Ledger reward ended %@", flag ? "success" : "interrupted")
        #endif
    }
}

@MainActor
struct ReviewFeedback: DynamicProperty {
    @AppStorage("reviewSoundEffects") private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Action { case skip, confirm, milestone, finish }

    var control: some View {
        Button {
            enabled.toggle()
            if !enabled { ReviewAudio.shared.stop() }
        } label: {
            Image(systemName: enabled ? "bell" : "bell.slash")
        }
        .accessibilityLabel("Confirmation sound")
        .accessibilityValue(enabled ? "On" : "Off")
        .accessibilityIdentifier("review.effects")
    }

    func advance(_ action: Action, update: () -> Void) {
        if enabled {
            switch action {
            case .skip: break
            case .confirm: ReviewAudio.shared.play("ReviewReveal")
            case .milestone: ReviewAudio.shared.play("ReviewMilestone")
            case .finish: ReviewAudio.shared.play("ReviewComplete")
            }
        }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.34), update)
    }
}
