import CrosstuneAnalytics

extension WalkthroughPage {
    var analyticsName: WalkthroughPageName {
        switch self {
        case .opening: .catalog
        case .keyAndTuning: .keyAndTuning
        case .everything: .tune
        case .recording: .recording
        case .practice: .practice
        case .start: .start
        }
    }
}
