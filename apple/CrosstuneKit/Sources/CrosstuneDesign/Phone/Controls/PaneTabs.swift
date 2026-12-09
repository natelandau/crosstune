import SwiftUI

/// One tab: its value, and an icon over a caption.
package struct PaneTab<Value: Hashable>: Identifiable {
    package let value: Value
    package let title: String
    package let systemImage: String

    package var id: Value { value }

    package init(_ value: Value, title: String, systemImage: String) {
        self.value = value
        self.title = title
        self.systemImage = systemImage
    }
}

/// Equal-width tabs, an icon over a caption, with the current one on an accent-tinted pill that
/// slides to the choice. Arrow keys move the choice while the row holds focus. On the Mac it
/// draws the Mac tab bar.
package struct PaneTabs<Value: Hashable>: View {
    @Binding private var selection: Value
    private let tabs: [PaneTab<Value>]
    private let title: String

    /// - Parameter title: What VoiceOver names the row of tabs.
    package init(selection: Binding<Value>, tabs: [PaneTab<Value>], title: String = "") {
        _selection = selection
        self.tabs = tabs
        self.title = title
    }

    package var body: some View {
        #if os(macOS)
            MacTabBar(
                selection: $selection,
                tabs: tabs.map {
                    MacTabBar.Tab(value: $0.value, title: $0.title, systemImage: $0.systemImage)
                },
                title: title)
        #else
            PhonePaneTabs(selection: $selection, tabs: tabs, title: title)
        #endif
    }
}

#if !os(macOS)
    private struct PhonePaneTabs<Value: Hashable>: View {
        @Binding var selection: Value
        let tabs: [PaneTab<Value>]
        let title: String

        @Namespace private var pill
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @FocusState private var containerFocused: Bool
        @State private var bounces: [Value: Int] = [:]

        var body: some View {
            HStack(spacing: 4) {
                ForEach(tabs.enumerated(), id: \.element.id) { index, tab in
                    button(tab, index: index)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.large)
            .phoneAnimation(Motion.spring, reduced: nil, value: selection)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(ifSet: title)
            // Arrows move only while the row itself holds focus; a focused tab keeps the
            // system's focus movement.
            .focusable()
            .focused($containerFocused)
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) { move(by: -1) }
            .onKeyPress(.rightArrow) { move(by: 1) }
            .onChange(of: selection) { _, new in
                guard !reduceMotion else { return }
                bounces[new, default: 0] += 1
            }
        }

        private func move(by step: Int) -> KeyPress.Result {
            guard containerFocused, let index = tabs.firstIndex(where: { $0.value == selection }) else {
                return .ignored
            }
            let next = min(max(index + step, 0), tabs.count - 1)
            guard next != index else { return .handled }
            selection = tabs[next].value
            return .handled
        }

        private func button(_ tab: PaneTab<Value>, index: Int) -> some View {
            let isCurrent = tab.value == selection
            return Button {
                selection = tab.value
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: tab.systemImage)
                        .font(.title3)
                        .symbolEffect(.bounce, options: .nonRepeating, value: bounces[tab.value, default: 0])
                        .frame(height: 22)
                    caption(tab)
                }
                .foregroundStyle(isCurrent ? Palette.accent : Palette.textSecondary)
                .phoneAnimation(Motion.state, value: isCurrent)
                .frame(maxWidth: .infinity, minHeight: ControlMetrics.tabHeight)
                .background {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: ControlMetrics.containerRadius)
                            .fill(Palette.tint(colorScheme))
                            .matchedGeometryEffect(id: "pill", in: pill)
                    }
                }
                .libraryFocusRing(
                    isCurrent && containerFocused, shape: RoundedRectangle(cornerRadius: ControlMetrics.containerRadius)
                )
                .contentShape(.rect(cornerRadius: ControlMetrics.containerRadius))
            }
            .buttonStyle(PaneTabButtonStyle())
            .libraryHover(.rect(cornerRadius: ControlMetrics.containerRadius))
            .accessibilityLabel(tab.title)
            .accessibilityHint("Tab \(index + 1) of \(tabs.count)")
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .accessibilityShowsLargeContentViewer {
                Label(tab.title, systemImage: tab.systemImage).contentMask()
            }
        }

        private func caption(_ tab: PaneTab<Value>) -> some View {
            Text(tab.title)
                .font(.caption.weight(.semibold))
                .tracking(0.12)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentMask()
        }
    }

    extension View {
        /// Names the view for VoiceOver unless `label` is empty, which leaves the system's name.
        @ViewBuilder fileprivate func accessibilityLabel(ifSet label: String) -> some View {
            if label.isEmpty { self } else { accessibilityLabel(label) }
        }
    }

    /// Scales to 0.94 the moment a press starts and springs back on release. Reduce Motion
    /// leaves the tab still.
    private struct PaneTabButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.pressScale(configuration.isPressed, to: 0.94)
        }
    }
#endif

#Preview("Pane tabs") {
    @Previewable @State var tab = 0
    PaneTabs(
        selection: $tab,
        tabs: [
            PaneTab(0, title: "Listen", systemImage: "waveform"),
            PaneTab(1, title: "Details", systemImage: "info.circle"),
        ]
    )
    .padding()
}
