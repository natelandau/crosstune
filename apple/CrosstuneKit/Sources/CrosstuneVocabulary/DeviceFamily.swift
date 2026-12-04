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

    /// The device this process runs on. Read from the hardware identifier rather than UIKit, so
    /// the share extension and any thread can ask.
    public static var current: DeviceFamily {
        #if os(macOS)
            .mac
        #else
            // The simulator reports its host's machine, so it names the device it stands in for.
            let identifier =
                ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machineIdentifier()
            return identifier.hasPrefix("iPad") ? .pad : .phone
        #endif
    }

    #if !os(macOS)
        private static func machineIdentifier() -> String {
            var system = utsname()
            uname(&system)
            return withUnsafeBytes(of: &system.machine) { buffer in
                String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
            }
        }
    #endif
}
