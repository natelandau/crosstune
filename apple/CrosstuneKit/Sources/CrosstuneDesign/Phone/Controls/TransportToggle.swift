import SwiftUI

/// A play control that holds a state, such as shuffle or repeat: a glyph drawn on, with a dot
/// under it, while `isOn`, so the state reads without color alone.
package struct TransportToggle: View {
    private let title: String
    private let symbol: String
    private let isOn: Bool
    private let value: String?
    private let scale: Image.Scale
    private let action: () -> Void

    /// - Parameters:
    ///   - value: What VoiceOver reads after `title`, for a title that does not already say the
    ///     state.
    ///   - scale: The glyph's scale, smaller where the control sits in a denser bar such as the
    ///     Mac dock.
    package init(
        _ title: String, symbol: String, isOn: Bool, value: String? = nil, scale: Image.Scale = .large,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.isOn = isOn
        self.value = value
        self.scale = scale
        self.action = action
    }

    package var body: some View {
        Button(action: action) {
            Image(systemName: symbol).imageScale(scale)
        }
        .buttonStyle(.icon(isOn: isOn))
        .onDot(isOn)
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "")
        .help(title)
    }
}
