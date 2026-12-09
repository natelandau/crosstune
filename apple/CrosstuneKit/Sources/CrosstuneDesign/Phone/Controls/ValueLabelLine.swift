import SwiftUI

/// A value control's label line: the title leading, then an optional quiet action such as Reset
/// and the control trailing. At accessibility sizes the title takes its own line and the action
/// and control go under it, so neither clips. The control carries the name for VoiceOver. On the
/// Mac the title is the small secondary label, an empty title draws none, and the action and
/// control are Small.
package struct ValueLabelLine<Action: View, Control: View>: View {
    private let title: String
    private let action: Action
    private let control: Control

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    package init(_ title: String, @ViewBuilder action: () -> Action, @ViewBuilder control: () -> Control) {
        self.title = title
        self.action = action()
        self.control = control()
    }

    package var body: some View {
        #if os(macOS)
            HStack(spacing: 8) {
                if !title.isEmpty {
                    Text(title)
                        .font(MacStyle.label)
                        .foregroundStyle(Palette.textSecondary)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                action
                control
            }
            .controlSize(.small)
            .frame(minHeight: MacControl.smallHeight)
        #else
            phoneBody
        #endif
    }

    @ViewBuilder private var phoneBody: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                titleText
                // In a narrow container, such as a popover, the control takes a line of its own
                // rather than running past the edge beside the action.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        action
                        Spacer(minLength: 0)
                        control
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        action
                        control
                    }
                }
            }
        } else {
            HStack(spacing: 12) {
                titleText
                Spacer(minLength: 0)
                action
                control
            }
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.body)
            .foregroundStyle(Palette.textPrimary)
            .accessibilityHidden(true)
    }
}

extension ValueLabelLine where Action == EmptyView {
    package init(_ title: String, @ViewBuilder control: () -> Control) {
        self.init(title, action: { EmptyView() }, control: control)
    }
}

#Preview("Label line") {
    @Previewable @State var semitones = 2
    ValueLabelLine("Semitones") {
        ValueStepper("Semitones", value: $semitones, in: -12...12) { "\($0)" }
    }
    .padding()
}
