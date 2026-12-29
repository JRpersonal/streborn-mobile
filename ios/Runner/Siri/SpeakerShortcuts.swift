import AppIntents
import UIKit

/// What Siri understands right after the install, and what the Shortcuts app
/// shows under ST Reborn. iOS allows ten entries, so "previous track" is only
/// an action. A phrase must hold the app's name and at most one parameter.
/// The translations are in AppShortcuts.strings.
@available(iOS 16.0, *)
struct SpeakerShortcuts: AppShortcutsProvider {
  @AppShortcutsBuilder
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: PlayStationIntent(),
      phrases: [
        "Play \(\.$station) with \(.applicationName)",
        "Start \(\.$station) with \(.applicationName)",
        "Play a station with \(.applicationName)",
        "Start the radio with \(.applicationName)",
        "Start the radio station with \(.applicationName)",
      ],
      shortTitle: "Play station or playlist", systemImageName: "radio")
    AppShortcut(
      intent: PlayKeyIntent(),
      phrases: [
        "Play \(\.$number) with \(.applicationName)",
        "Play a key on \(\.$speaker) with \(.applicationName)",
      ],
      shortTitle: "Play a key", systemImageName: "square.grid.3x2")
    AppShortcut(
      intent: PauseIntent(),
      phrases: [
        "Pause \(\.$speaker) with \(.applicationName)",
        "Stop \(\.$speaker) with \(.applicationName)",
        "Stop the music with \(.applicationName)",
      ],
      shortTitle: "Pause or stop", systemImageName: "pause.fill")
    AppShortcut(
      intent: ResumeIntent(),
      phrases: [
        "Resume \(\.$speaker) with \(.applicationName)",
        "Resume the music with \(.applicationName)",
      ],
      shortTitle: "Resume", systemImageName: "play.fill")
    AppShortcut(
      intent: NextTrackIntent(),
      phrases: [
        "Next track on \(\.$speaker) with \(.applicationName)",
        "Next track with \(.applicationName)",
      ],
      shortTitle: "Next track", systemImageName: "forward.fill")
    AppShortcut(
      intent: SwitchOffIntent(),
      phrases: [
        "Switch off \(\.$speaker) with \(.applicationName)",
        "Switch off the speaker with \(.applicationName)",
      ],
      shortTitle: "Switch speaker off", systemImageName: "power")
    AppShortcut(
      intent: SwitchOnIntent(),
      phrases: [
        "Switch on \(\.$speaker) with \(.applicationName)",
        "Switch on the speaker with \(.applicationName)",
      ],
      shortTitle: "Switch speaker on", systemImageName: "power.circle")
    AppShortcut(
      intent: SetVolumeIntent(),
      phrases: [
        "Set the volume of \(\.$speaker) with \(.applicationName)",
        "Set the volume with \(.applicationName)",
      ],
      shortTitle: "Set volume", systemImageName: "speaker.wave.2")
    AppShortcut(
      intent: LouderIntent(),
      phrases: [
        "Make \(\.$speaker) louder with \(.applicationName)",
        "Make the music louder with \(.applicationName)",
      ],
      shortTitle: "Louder", systemImageName: "speaker.plus")
    AppShortcut(
      intent: QuieterIntent(),
      phrases: [
        "Make \(\.$speaker) quieter with \(.applicationName)",
        "Make the music quieter with \(.applicationName)",
      ],
      shortTitle: "Quieter", systemImageName: "speaker.minus")
  }
}

/// Tells Siri when the names it listens for have changed: another speaker
/// list, or (looked at when the app comes to the front) other stations on the
/// keys.
@available(iOS 16.0, *)
@MainActor
final class SiriNames {
  static let shared = SiriNames()
  static let minInterval: TimeInterval = 60

  private var raw: String?
  private var speakers: [String] = []
  private var lastUpdate = Date.distantPast
  private var observers: [NSObjectProtocol] = []

  func start() {
    guard observers.isEmpty else { return }
    let center = NotificationCenter.default
    observers = [
      center.addObserver(
        forName: UserDefaults.didChangeNotification, object: nil, queue: .main
      ) { _ in Task { @MainActor in SiriNames.shared.listChanged() } },
      center.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { _ in Task { @MainActor in SiriNames.shared.cameToFront() } },
    ]
  }

  private func listChanged() {
    let now = SpeakerBook.raw()
    guard now != raw else { return }
    raw = now
    // The list is saved often (when each speaker was last seen); only its
    // names matter here.
    let names = SpeakerBook.load().map { "\($0.key)|\($0.displayName)" }
    guard names != speakers else { return }
    speakers = names
    update()
  }

  private func cameToFront() {
    guard Date().timeIntervalSince(lastUpdate) > Self.minInterval else { return }
    update()
  }

  private func update() {
    lastUpdate = Date()
    SpeakerShortcuts.updateAppShortcutParameters()
  }
}
