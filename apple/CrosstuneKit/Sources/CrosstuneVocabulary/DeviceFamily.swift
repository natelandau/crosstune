import Foundation

/// The kind of device the app runs on, named as people say it.
public enum DeviceFamily: Sendable {
    case phone
    case pad
    case mac

    /// The product name: iPhone, iPad, or Mac.
    public var name: String {
        switch self {
        case .phone: "iPhone"
        case .pad: "iPad"
        case .mac: "Mac"
        }
    }

    /// The device this process runs on, as the same hardware or simulator would answer on any
    /// thread, including the share extension.
    public static var current: DeviceFamily {
        #if os(macOS)
            .mac
        #else
            family(
                modelIdentifier: ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
                    ?? machineIdentifier(),
                isiOSAppOnMac: ProcessInfo.processInfo.isiOSAppOnMac)
        #endif
    }

    /// The family for an iOS process. `modelIdentifier` is the simulated model when running in a
    /// simulator, else the hardware identifier; a Mac running the iOS app is a Mac whatever the
    /// identifier says.
    public static func family(modelIdentifier: String, isiOSAppOnMac: Bool) -> DeviceFamily {
        if isiOSAppOnMac { return .mac }
        return modelIdentifier.hasPrefix("iPad") ? .pad : .phone
    }

    private static func machineIdentifier() -> String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
