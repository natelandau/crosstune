extension Duration {
    /// The duration in seconds, as an animation or a `TimeInterval` takes it.
    package var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
