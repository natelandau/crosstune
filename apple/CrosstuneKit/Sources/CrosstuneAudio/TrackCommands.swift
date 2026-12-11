import MediaPlayer

/// The system's next and previous track commands: the lock screen, Control Center, headphone
/// buttons, CarPlay, and the Mac's media keys.
@MainActor
public protocol TrackCommands: AnyObject {
    /// Registers next and previous, replacing any handlers given before, and offers each one
    /// only where it is available, so neither shows as available for a moment it is not.
    func enable(
        nextAvailable: Bool, previousAvailable: Bool, next: @escaping @MainActor () -> Void,
        previous: @escaping @MainActor () -> Void)
    /// Offers or withholds each command, keeping its handler, as the queue's place changes.
    func setAvailable(next: Bool, previous: Bool)
    /// Stops offering them and drops the handlers.
    func disable()
}

/// ``TrackCommands`` on `MPRemoteCommandCenter`. It adds and removes only its own targets, so the
/// transport commands the player registers are never touched.
@MainActor
public final class RemoteTrackCommands: TrackCommands {
    private var registrations: [(command: MPRemoteCommand, target: Any)] = []

    public init() {}

    isolated deinit {
        disable()
    }

    public func enable(
        nextAvailable: Bool, previousAvailable: Bool, next: @escaping @MainActor () -> Void,
        previous: @escaping @MainActor () -> Void
    ) {
        disable()
        let center = MPRemoteCommandCenter.shared()
        register(center.nextTrackCommand, available: nextAvailable, next)
        register(center.previousTrackCommand, available: previousAvailable, previous)
    }

    public func setAvailable(next: Bool, previous: Bool) {
        guard !registrations.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = next
        center.previousTrackCommand.isEnabled = previous
    }

    public func disable() {
        for registration in registrations {
            registration.command.removeTarget(registration.target)
            registration.command.isEnabled = false
        }
        registrations = []
    }

    private func register(
        _ command: MPRemoteCommand, available: Bool, _ handle: @escaping @MainActor () -> Void
    ) {
        command.isEnabled = available
        // The system calls the handler on the main thread.
        let target = command.addTarget { _ in
            MainActor.assumeIsolated {
                handle()
                return .success
            }
        }
        registrations.append((command, target))
    }
}
