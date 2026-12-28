#if DEBUG
    import SwiftUI

    /// Every library control in every state it can hold at rest, grouped as the design groups
    /// them, with placeholder content only. Pressed, working, and motion states show on a press.
    /// `-ControlGalleryScroll <heading>` in the launch arguments opens scrolled to the section or
    /// item with that heading, so a capture reaches it without a swipe. Debug builds only.
    package struct ControlGallery: View {
        @State private var scheme: ColorScheme?
        @State private var textSize: DynamicTypeSize?
        @Environment(\.colorScheme) private var systemScheme
        @Environment(\.dynamicTypeSize) private var systemTextSize

        package init() {}

        package var body: some View {
            NavigationStack {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 40) {
                            GallerySettings(scheme: $scheme, textSize: $textSize)
                            ActionsSection()
                            AudioSection()
                            NavigationSection()
                            ChoicesSection()
                            ValuesSection()
                            FormsSection()
                            StatusSection()
                            MotionSection()
                            #if os(macOS)
                                MacOnlySection()
                            #endif
                        }
                        .padding(16)
                        .frame(maxWidth: 680)
                        .frame(maxWidth: .infinity)
                    }
                    .onAppear {
                        if let heading = UserDefaults.standard.string(forKey: "ControlGalleryScroll") {
                            proxy.scrollTo(heading, anchor: .top)
                        }
                    }
                }
                .background(Palette.pageBackground.ignoresSafeArea())
                .navigationTitle("Controls")
            }
            .environment(\.colorScheme, scheme ?? systemScheme)
            .dynamicTypeSize(textSize ?? systemTextSize)
        }
    }

    // MARK: - Layout

    private struct GallerySection<Content: View>: View {
        let heading: String
        @ViewBuilder let content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: 24) {
                Text(heading)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Palette.textPrimary)
                    .id(heading)
                content
            }
        }
    }

    private struct GalleryItem<Content: View>: View {
        let heading: String
        @ViewBuilder let content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(heading)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.textSecondary)
                    .id(heading)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A row that stacks its items at the accessibility text sizes, where side by side they
    /// would truncate.
    private struct AdaptiveStack<Content: View>: View {
        @ViewBuilder let content: Content
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        var body: some View {
            let layout =
                dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            layout { content }
        }
    }

    private struct GallerySettings: View {
        @Binding var scheme: ColorScheme?
        @Binding var textSize: DynamicTypeSize?

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Appearance", selection: $scheme) {
                    Text("System").tag(ColorScheme?.none)
                    Text("Light").tag(ColorScheme?.some(.light))
                    Text("Dark").tag(ColorScheme?.some(.dark))
                }
                .pickerStyle(.segmented)
                Picker("Text Size", selection: $textSize) {
                    Text("System").tag(DynamicTypeSize?.none)
                    ForEach(DynamicTypeSize.allCases, id: \.self) { size in
                        Text(verbatim: "\(size)").tag(DynamicTypeSize?.some(size))
                    }
                }
                .pickerStyle(.menu)
            }
        }
    }

    // MARK: - Actions

    private struct ActionsSection: View {
        @State private var failure: String?
        @State private var shuffles = false
        @State private var repeats = true

        var body: some View {
            GallerySection(heading: "Actions") {
                GalleryItem(heading: "Button: LibraryButtonStyle") {
                    FlowLayout(spacing: 12) {
                        Button {
                        } label: {
                            Label("Play", systemImage: "play.fill")
                        }
                        .buttonStyle(.filled)
                        Button {
                        } label: {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.tinted)
                        Button("Edit") {}.buttonStyle(.text)
                    }
                    FlowLayout(spacing: 12) {
                        Button("Add") {}.buttonStyle(.filled).controlSize(.small)
                        Button("Options") {}.buttonStyle(.tinted).controlSize(.small)
                        Button("Delete", role: .destructive) {}.buttonStyle(.tinted)
                        Button("Remove", role: .destructive) {}.buttonStyle(.text)
                    }
                    Button("Continue") {}.buttonStyle(.filled).controlSize(.large)
                    ActionButtonRow {
                        Button("Play", systemImage: "play.fill") {}.buttonStyle(.filled)
                        Button("Practice", systemImage: "gauge.with.needle") {}.buttonStyle(.tinted)
                    }
                    .heroActionButtons()
                    Text("Disabled")
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                    FlowLayout(spacing: 12) {
                        Button("Save") {}.buttonStyle(.filled)
                        Button("Share") {}.buttonStyle(.tinted)
                        Button("Edit") {}.buttonStyle(.text)
                    }
                    .disabled(true)
                }
                GalleryItem(heading: "Working, then done: AsyncButton") {
                    FlowLayout(spacing: 12) {
                        AsyncButton("Sync Now", action: { try await Task.sleep(for: .milliseconds(1800)) }) { _ in }
                            .buttonStyle(.tinted)
                        AsyncButton("Save", action: { try await Task.sleep(for: .milliseconds(150)) }) { _ in }
                            .buttonStyle(.filled)
                        AsyncButton(
                            "Restore Purchases",
                            action: {
                                failure = nil
                                try await Task.sleep(for: .milliseconds(2400))
                                throw GalleryFailure()
                            },
                            onFailure: { _ in failure = "The action did not finish." }
                        )
                        .buttonStyle(.text)
                    }
                    if let failure {
                        Text(failure)
                            .font(.footnote)
                            .foregroundStyle(Palette.danger)
                    }
                }
                GalleryItem(heading: "Working, for work after a question: WorkingLabel") {
                    Button {
                    } label: {
                        WorkingLabel(phase: .working) { Text("Save") }
                    }
                    .buttonStyle(.filled)
                }
                GalleryItem(heading: "Icon button: IconButtonStyle") {
                    FlowLayout(spacing: 12) {
                        Button {
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .buttonStyle(.icon)
                        .accessibilityLabel("Next")
                        Button {
                        } label: {
                            Image(systemName: "minus")
                        }
                        .buttonStyle(.icon(.circled))
                        .accessibilityLabel("Decrease")
                        Button {
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.icon(.circled))
                        .accessibilityLabel("Increase")
                        Button {
                            shuffles.toggle()
                        } label: {
                            Image(systemName: "shuffle")
                        }
                        .buttonStyle(.icon(isOn: shuffles))
                        .accessibilityLabel("Shuffle")
                        Button {
                            repeats.toggle()
                        } label: {
                            Image(systemName: "repeat")
                        }
                        .buttonStyle(.icon(isOn: repeats))
                        .accessibilityLabel("Repeat")
                        Button {
                        } label: {
                            Text("AB")
                        }
                        .buttonStyle(.icon(.tintDisc))
                        .accessibilityLabel("Account")
                        Button {
                        } label: {
                            Image(systemName: "person.fill")
                        }
                        .buttonStyle(.icon(.tintDisc))
                        .accessibilityLabel("Account")
                        Button {
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.icon(.circled))
                        .disabled(true)
                        .accessibilityLabel("Increase")
                    }
                }
                GalleryItem(heading: "Row buttons: RowButtonStyle") {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                        } label: {
                            Text("Opens an editor")
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.rowHighlight(radius: 8))
                        Button("A line that opens a tune") {}
                            .buttonStyle(.rowLine)
                        Button {
                        } label: {
                            Text("A row that picks a value").frame(
                                maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.pickRow)
                        Button {
                        } label: {
                            Text("A form row that picks a value")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.formPickRow)
                        Button("Accent words") {}
                            .buttonStyle(.accentWords)
                    }
                }
                GalleryItem(heading: "Label only: LabelOnlyButtonStyle") {
                    HStack(spacing: 16) {
                        Button {
                        } label: {
                            Image(systemName: "play.circle").font(.title2).frame(width: 44, height: 44)
                        }
                        .buttonStyle(.labelOnly)
                        .accessibilityLabel("Play")
                        Button {
                        } label: {
                            Text("Tile")
                                // A fixed tile's type stops growing, as the key tile's does.
                                .dynamicTypeSize(...DynamicTypeSize.large)
                                .frame(width: 64, height: 64)
                                .background(Palette.field, in: .rect(cornerRadius: ControlMetrics.containerRadius))
                        }
                        .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.tilePressedOpacity))
                        .accessibilityShowsLargeContentViewer()
                        Button {
                        } label: {
                            Image(systemName: "person.fill")
                                .font(.footnote)
                                .frame(width: 32, height: 32)
                                .background(Palette.field, in: .circle)
                        }
                        .buttonStyle(.labelOnly(hoverShape: .circle))
                        .accessibilityLabel("Account")
                    }
                }
                #if os(iOS)
                    GalleryItem(heading: "Selection action: SelectionActionButtonStyle") {
                        HStack(spacing: 16) {
                            Button("Action") {}
                                .buttonStyle(.selectionAction)
                            Button("Disabled") {}
                                .buttonStyle(.selectionAction)
                                .disabled(true)
                            Button("Delete", role: .destructive) {}
                                .buttonStyle(.selectionAction)
                        }
                    }
                #endif
                GalleryItem(heading: "Swipe action: SwipeBlock") {
                    HStack(spacing: 0) {
                        ForEach(GallerySwipe.trailing) { SwipeBlock(action: $0) }
                        SwipeBlock(action: GallerySwipe.disabled)
                        SwipeBlock(action: GallerySwipe.longWord)
                    }
                    .frame(height: 64)
                }
                #if os(iOS)
                    GalleryItem(heading: "Swipe row: swipeRow") {
                        VStack(spacing: 0) {
                            ForEach(["First", "Second"], id: \.self) { name in
                                Text(verbatim: "\(name) row")
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, Spacing.rowSideInset)
                                    .swipeRow(
                                        id: name, leading: [GallerySwipe.leading], trailing: GallerySwipe.trailing)
                                Divider()
                            }
                        }
                        .swipeGroup(.stack)
                    }
                #endif
            }
        }
    }

    /// Placeholder swipe actions: two trailing, one leading, one disabled, and one whose word
    /// wraps.
    private enum GallerySwipe {
        static let trailing = [
            SwipeAction(id: "remove", title: "Remove", systemImage: "trash", fill: .dangerFillStrong) {},
            SwipeAction(id: "more", title: "More", systemImage: "ellipsis", fill: .neutralFill) {},
        ]
        static let leading = SwipeAction(id: "pin", title: "Play First", systemImage: "pin", fill: .accentFill) {}
        static let disabled = SwipeAction(
            id: "disabled", title: "Delete", systemImage: "trash", fill: .dangerFillStrong,
            disabledReason: "Not available"
        ) {}
        static let longWord = SwipeAction(
            id: "long", title: "Remove from Tune", systemImage: "folder.badge.minus", fill: .warningFillStrong
        ) {}
    }

    private struct GalleryFailure: Error {}

    // MARK: - Audio

    private struct AudioSection: View {
        @State private var featurePlaying = false
        @State private var edgesPlaying = true
        @State private var inlinePlaying = false
        @State private var speedOpen = false
        @State private var repeatingMark: String? = "b"
        @State private var shuffled = true
        @State private var scrubbed = 0.3

        var body: some View {
            GallerySection(heading: "Audio") {
                GalleryItem(heading: "Tool row") {
                    ToolRow(content: {
                        ToolButton(
                            systemImage: "speedometer", name: PlayerToolText.speed, caption: PlayerToolText.speed,
                            action: {})
                        ToolButton(
                            systemImage: "tuningfork", name: PlayerToolText.pitch,
                            caption: PlayerToolText.pitchBadge(200), state: .changed, action: {})
                        ToolButton(
                            systemImage: "slider.horizontal.3", name: PlayerToolText.isolate,
                            caption: PlayerToolText.isolate, isPressed: true, action: {})
                        ToolButton(
                            systemImage: "tuningfork", name: PlayerToolText.pitch,
                            caption: PlayerToolText.pitchBadge(200), state: .changed, isPressed: true,
                            action: {})
                        ToolButton(
                            systemImage: "repeat", name: PlayerToolText.loops, caption: "A",
                            state: .loop(color: 1), action: {})
                        #if os(iOS)
                            AudioRouteToolButton()
                        #endif
                    })
                }
                GalleryItem(heading: "Tool with a popover: ToolPopoverButton") {
                    ToolRow(content: {
                        ToolPopoverButton(
                            systemImage: "speedometer", name: PlayerToolText.speed, caption: PlayerToolText.speed,
                            isPressed: speedOpen, isPresented: $speedOpen
                        ) {
                            speedOpen.toggle()
                        } panel: {
                            Text(verbatim: "Speed controls")
                                .foregroundStyle(Palette.textPrimary)
                        }
                    })
                }
                GalleryItem(heading: "Loop marks: LoopMarksView") {
                    LoopMarksView(
                        loops: [
                            LoopMarksView.Loop(id: "a", startMs: 5000, endMs: 20_000, color: 0, name: "A part"),
                            LoopMarksView.Loop(id: "b", startMs: 30_000, endMs: 45_000, color: 1, name: "B part"),
                            LoopMarksView.Loop(id: "c", startMs: 50_000, endMs: 51_000, color: 2, name: "Loop 0:50"),
                            LoopMarksView.Loop(id: "d", startMs: 52_000, endMs: 53_000, color: 3, name: "Loop 0:52"),
                        ],
                        lengthMs: 60_000, repeatingID: repeatingMark,
                        onTap: { repeatingMark = repeatingMark == $0 ? nil : $0 })
                }
                GalleryItem(heading: "Transport, feature") {
                    Transport(
                        isPlaying: featurePlaying, size: .feature,
                        onPlayPause: { featurePlaying.toggle() }, onBack: {}, onForward: {}
                    )
                    .frame(maxWidth: .infinity)
                    Transport(
                        isPlaying: edgesPlaying, size: .feature, sides: .edges,
                        onPlayPause: { edgesPlaying.toggle() }, onBack: {}, onForward: {}
                    )
                    .frame(maxWidth: .infinity)
                }
                GalleryItem(heading: "Transport, inline") {
                    Transport(
                        isPlaying: inlinePlaying, size: .inline,
                        onPlayPause: { inlinePlaying.toggle() }, onBack: {}, onForward: {}
                    )
                    .frame(maxWidth: .infinity)
                }
                GalleryItem(heading: "Transport, inline, with track buttons") {
                    Transport(
                        isPlaying: inlinePlaying, size: .inline, sides: .hidden,
                        onPlayPause: { inlinePlaying.toggle() }, onPrevious: {}, onNext: {}
                    )
                    .frame(maxWidth: .infinity)
                }
                GalleryItem(heading: "Track buttons around a loading play") {
                    Transport(
                        isPlaying: false, size: .inline, sides: .hidden, onPlayPause: nil, onPrevious: {},
                        onNext: {}
                    )
                    .playPlaceholder { ProgressView() }
                    .frame(maxWidth: .infinity)
                }
                GalleryItem(heading: "Transport, inline, play only") {
                    Transport(
                        isPlaying: inlinePlaying, size: .inline, sides: .hidden,
                        onPlayPause: { inlinePlaying.toggle() }
                    )
                    .frame(maxWidth: .infinity)
                }
                GalleryItem(heading: "Transport, at the start and unable to play") {
                    Transport(
                        isPlaying: false, size: .feature, canPlay: false, canGoBack: false,
                        onPlayPause: {}, onBack: {}, onForward: {}
                    )
                    .frame(maxWidth: .infinity)
                }
                GalleryItem(heading: "Shuffle and repeat: TransportToggle") {
                    HStack {
                        TransportToggle("Shuffle", symbol: Transport.symbols.shuffle, isOn: shuffled) {
                            shuffled.toggle()
                        }
                        TransportToggle("Repeat Off", symbol: Transport.symbols.repeatList, isOn: false) {}
                    }
                }
                GalleryItem(heading: "Waveform scrubber, waveform not yet on hand: WaveformScrubber") {
                    WaveformScrubber(
                        peaks: nil, isPlaying: false, position: { .seconds(scrubbed * 190) },
                        spokenPosition: { .seconds((scrubbed * 190).rounded(.down)) }, duration: .seconds(190),
                        played: Palette.accent, unplayed: Palette.textTertiary, name: "Waveform",
                        onSeek: { scrubbed = $0 }, onStep: { scrubbed += $0 ? 0.05 : -0.05 }
                    )
                    .frame(height: 120)
                }
                GalleryItem(heading: "Times under a scrubber: PlaybackTimes") {
                    PlaybackTimes(elapsed: scrubbed * 190, duration: 190)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.textSecondary)
                }
                GalleryItem(heading: "Waveform, scrubber") {
                    waveform(.scrubber, levels: Self.waveformLevels).frame(height: 120)
                }
                GalleryItem(heading: "Waveform, strip") {
                    waveform(.strip, levels: Self.waveformLevels).frame(height: 32)
                }
                GalleryItem(heading: "Waveform, strip, not yet on hand") {
                    waveform(.strip, levels: nil).frame(height: 32)
                }
                GalleryItem(heading: "Waveform, detail") {
                    waveform(.detail(startMs: 60_000, pointsPerSecond: 40), levels: Self.waveformLevels)
                        .frame(height: 96)
                }
                GalleryItem(heading: "Waveform, live") {
                    WaveformView(
                        size: .live(levels: Self.waveformLevels.prefix(140).map { $0 / 3 }, scrolls: true), levels: nil,
                        position: .zero,
                        duration: .zero, played: Palette.record, unplayed: Palette.record
                    )
                    .frame(height: 96)
                }
            }
        }

        /// A gently uneven run of sample levels, enough for a detail to fill its width.
        private static let waveformLevels: [Float] = (0..<1600).map { index in
            let index = Float(index)
            return 0.25 + 0.35 * abs(sin(index * 0.19)) + 0.3 * abs(sin(index * 0.031))
        }

        private func waveform(_ size: WaveformSize, levels: [Float]?) -> some View {
            WaveformView(
                size: size, levels: levels, position: .seconds(42), duration: .seconds(190),
                played: Palette.textPrimary, unplayed: Palette.textTertiary
            )
            .accessibilityElement()
            .accessibilityLabel("Waveform")
            .accessibilityValue(WaveformView.valueText(position: .seconds(42), duration: .seconds(190)))
        }
    }

    // MARK: - Navigation

    private enum PageTab: Hashable {
        case listen, details
    }

    private enum Place: Hashable {
        case nearby, saved, recent
    }

    private struct NavigationSection: View {
        // periphery:ignore - read only as a $ binding
        @State private var pageTab = PageTab.listen
        // periphery:ignore - read only as a $ binding
        @State private var place = Place.saved
        // periphery:ignore - read only as a $ binding
        @State private var solo = 0
        // periphery:ignore - read only as a $ binding
        @State private var channel = 1

        var body: some View {
            GallerySection(heading: "Navigation") {
                GalleryItem(heading: "Tabs: PaneTabs") {
                    PaneTabs(
                        selection: $pageTab,
                        tabs: [
                            PaneTab(.listen, title: "Listen", systemImage: "waveform"),
                            PaneTab(.details, title: "Details", systemImage: "info.circle"),
                        ])
                    PaneTabs(
                        selection: $place,
                        tabs: [
                            PaneTab(.nearby, title: "Nearby", systemImage: "location"),
                            PaneTab(.saved, title: "Saved", systemImage: "bookmark"),
                            PaneTab(.recent, title: "Recent", systemImage: "clock"),
                        ])
                }
                GalleryItem(heading: "Segmented control") {
                    SegmentedControl("Mode", selection: $solo, options: [0, 1]) { ["Solo", "Mute"][$0] }
                    SegmentedControl("Channel", selection: $channel, options: [0, 1, 2]) {
                        ["Left", "Both", "Right"][$0]
                    }
                }
            }
        }
    }

    // MARK: - Choices

    private struct ChoicesSection: View {
        @State private var share = "75%"
        @State private var times: Set<String> = ["0:48"]
        @State private var hasFilter = true
        // periphery:ignore - read only as a $ binding
        @State private var isOn = true
        // periphery:ignore - read only as a $ binding
        @State private var isOff = false
        @State private var place = 0
        @State private var items: Set<Int> = [0]
        @State private var added: Set<Int> = [1]
        @State private var yearly = true

        var body: some View {
            GallerySection(heading: "Choices") {
                GalleryItem(heading: "Chip") {
                    FlowLayout(spacing: 8) {
                        ForEach(["50%", "75%", "100%"], id: \.self) { value in
                            Chip(value, kind: .choice(isChosen: share == value)) { share = value }
                        }
                    }
                    FlowLayout(spacing: 8) {
                        ForEach(["0:12", "0:48", "1:24", "2:06"], id: \.self) { time in
                            Chip(time, kind: .choice(isChosen: times.contains(time))) {
                                if times.contains(time) { times.remove(time) } else { times.insert(time) }
                            }
                        }
                    }
                    FlowLayout(spacing: 8) {
                        Chip("Type", kind: .menu(isSet: false)) {}
                        Chip("Reel", kind: .menu(isSet: true)) {}
                        if hasFilter {
                            Chip("Option", kind: .removable) { hasFilter = false }
                        } else {
                            Chip("Restore", kind: .menu(isSet: false)) { hasFilter = true }
                        }
                        ChipMenu(isSet: hasFilter) {
                            Toggle("Filtered", isOn: $hasFilter)
                        } label: {
                            Text("Menu")
                        }
                        Chip("Group name", kind: .token) {}
                        Chip("Known", kind: .tone(.statusKnown)) {}
                        Chip("Disabled", kind: .choice(isChosen: false)) {}.disabled(true)
                    }
                    Text("ChipLabel, standalone and compact")
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                    FlowLayout(spacing: 8) {
                        ChipLabel("Value", kind: .choice(isChosen: true))
                        ChipLabel("Value", kind: .menu(isSet: true))
                        ChipLabel("Value", kind: .token, isCompact: true)
                        ChipLabel("List name", kind: .token, systemImage: "music.note.list")
                        ChipLabel("Learning", kind: .tone(.statusLearning), isCompact: true)
                    }
                }
                GalleryItem(heading: "Property button: PropertyButtonFace, PropertyMenu") {
                    FlowLayout(spacing: 8, lineSpacing: PageStyle.tokenLineGap(8)) {
                        PropertyMenu(
                            items: { Toggle("Known", isOn: $isOn) },
                            label: { PropertyButtonFace(value: "Known", name: "Status") { StatusDot("known") } })
                        Button {
                        } label: {
                            PropertyButtonFace(value: "Reel · AABB", name: "Type")
                        }
                        .buttonStyle(.property)
                        Button {
                        } label: {
                            PropertyButtonFace(value: nil, name: "Violin Tuning")
                        }
                        .buttonStyle(.property)
                    }
                }
                GalleryItem(heading: "Menu of accent words: LabelMenu") {
                    LabelMenu(
                        items: { Toggle("Filtered", isOn: $isOn) },
                        label: { Text("Add Detail…").foregroundStyle(Palette.accent).padding(.vertical, 8) })
                }
                #if os(iOS)
                    GalleryItem(heading: "Switch") {
                        HStack(spacing: 16) {
                            Toggle("On", isOn: $isOn)
                            Toggle("Off", isOn: $isOff)
                            Toggle("Disabled", isOn: .constant(true)).disabled(true)
                        }
                        .labelsHidden()
                        .toggleStyle(.accentSwitch)
                    }
                #endif
                GalleryItem(heading: "Selection mark: SelectionMark") {
                    VStack(spacing: 0) {
                        ForEach(0..<3, id: \.self) { index in
                            Button {
                                place = index
                            } label: {
                                HStack {
                                    Text(["First place", "Second place", "Third place"][index])
                                    Spacer(minLength: 8)
                                    SelectionMark(.single(isChosen: place == index))
                                }
                                .galleryRow()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .galleryGroup()
                    VStack(spacing: 0) {
                        ForEach(0..<2, id: \.self) { index in
                            Button {
                                if items.contains(index) { items.remove(index) } else { items.insert(index) }
                            } label: {
                                HStack(spacing: 12) {
                                    SelectionMark(.multiple(isOn: items.contains(index)))
                                    Text(["First item", "Second item"][index])
                                    Spacer(minLength: 0)
                                }
                                .galleryRow()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .galleryGroup()
                }
                GalleryItem(heading: "Pick glyph: PickGlyph") {
                    VStack(spacing: 0) {
                        ForEach(0..<3, id: \.self) { index in
                            Button {
                                if added.contains(index) { added.remove(index) } else { added.insert(index) }
                            } label: {
                                HStack(spacing: 12) {
                                    Text(["Forked Deer", "Soldier's Joy", "Tam Lin"][index])
                                    Spacer(minLength: 8)
                                    PickGlyph(isAdded: added.contains(index))
                                }
                                .galleryRow()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .galleryGroup()
                }
                GalleryItem(heading: "Option card: OptionCard") {
                    AdaptiveStack {
                        OptionCard(isChosen: yearly, action: { yearly = true }) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Text("Yearly").font(.headline)
                                    Badge("Save 17%", kind: .brand)
                                }
                                Text("$29.99/year").font(.subheadline)
                                    .foregroundStyle(.textSecondary)
                            }
                        }
                        OptionCard(isChosen: !yearly, action: { yearly = false }) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Monthly").font(.headline)
                                Text("$2.99/month").font(.subheadline)
                                    .foregroundStyle(.textSecondary)
                            }
                        }
                    }
                    .foregroundStyle(Palette.textPrimary)
                }
                GalleryItem(heading: "Action card: ActionCard") {
                    VStack(spacing: 12) {
                        ActionCard(prominent: true, action: {}) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Keep the items").bold()
                                Text("They join the others.").foregroundStyle(.textSecondary)
                            }
                        }
                        ActionCard(action: {}) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Remove the items").bold().foregroundStyle(Palette.danger)
                                Text("The others stay as they are.").foregroundStyle(.textSecondary)
                            }
                        }
                    }
                    .foregroundStyle(Palette.textPrimary)
                }
                GalleryItem(heading: "Menu") {
                    Menu {
                        Button("Edit", systemImage: EditGlyph.systemImage) {}
                        Button("Share", systemImage: "square.and.arrow.up") {}
                        Divider()
                        Button("Delete", systemImage: "trash", role: .destructive) {}
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .iconButtonMenuAppearance(.circled)
                    .accessibilityLabel("More")
                }
            }
        }
    }

    // MARK: - Values

    private struct ValuesSection: View {
        // periphery:ignore - read only as a $ binding
        @State private var semitones = 2
        // periphery:ignore - read only as a $ binding
        @State private var count = 12
        // periphery:ignore - read only as a $ binding
        @State private var speed = 75
        // periphery:ignore - read only as a $ binding
        @State private var cents = 0
        @State private var position = 42.0
        @State private var zoomed = false

        var body: some View {
            GallerySection(heading: "Values") {
                GalleryItem(heading: "Stepper: ValueStepper") {
                    HStack(spacing: 16) {
                        ValueStepper("Semitones", value: $semitones, in: -12...12) { signed($0) }
                        ValueStepper("Count", value: $count, in: 1...12) { "\($0)" }
                    }
                }
                GalleryItem(heading: "Label line: ValueLabelLine") {
                    ValueLabelLine("Semitones") {
                        ValueStepper("Semitones", value: $semitones, in: -12...12) { signed($0) }
                    }
                }
                GalleryItem(heading: "Slider: ValueSlider, off and on the default") {
                    ValueSlider("Speed", value: $speed, in: 50...125, step: 5, defaultValue: 100) { "\($0)%" }
                    ValueSlider("Cents", value: $cents, in: -50...50, step: 1, defaultValue: 0) { signed($0) }
                }
                GalleryItem(heading: "Range handles: RangeHandles") {
                    GalleryRange(isEnabled: true)
                    GalleryRange(isEnabled: false)
                }
                GalleryItem(heading: "Scrubber: PlaybackScrubber") {
                    PlaybackScrubber(
                        position: position, duration: 195, onScrub: { position = $0 }, onScrubEnd: { position = $0 })
                    PlaybackScrubber(position: 120, duration: 195, onScrub: { _ in }, onScrubEnd: { _ in })
                        .disabled(true)
                    PlaybackScrubber(
                        position: position, duration: 195, timesBeside: true, onScrub: { position = $0 },
                        onScrubEnd: { position = $0 })
                }
                GalleryItem(heading: "Zoom control: ZoomControl") {
                    AdaptiveStack {
                        ZoomControl(
                            canZoomOut: zoomed, canZoomIn: true, canFit: zoomed,
                            onZoomOut: { zoomed = false }, onFit: { zoomed = false }, onZoomIn: { zoomed = true })
                        ZoomControl(
                            canZoomOut: true, canZoomIn: false, canFit: true,
                            onZoomOut: {}, onFit: {}, onZoomIn: {})
                    }
                    ZoomControl(
                        canZoomOut: zoomed, canZoomIn: true, canFit: zoomed,
                        onZoomOut: { zoomed = false }, onFit: { zoomed = false }, onZoomIn: { zoomed = true },
                        aroundReadouts: { Text("1:12.3").monospacedDigit().frame(maxWidth: .infinity) })
                }
            }
        }

        private func signed(_ value: Int) -> String { value > 0 ? "+\(value)" : "\(value)" }
    }

    private struct GalleryRange: View {
        let isEnabled: Bool
        @State private var span = (start: 58.0, end: 132.0)
        @Environment(\.colorScheme) private var colorScheme

        private let duration = 195.0
        private let playhead = 101.0

        var body: some View {
            GalleryWaveform(playhead: playhead / duration) { width in
                RangeHandles(
                    start: span.start, end: span.end, duration: duration,
                    color: Palette.loop(0, scheme: colorScheme), wash: Palette.loopTint(0, scheme: colorScheme),
                    scale: { CGFloat($0 / duration) * width }, time: { Double($0 / max(width, 1)) * duration },
                    snapPoints: [60, 120], playhead: playhead, minimumLength: 0.5, movesSpan: true,
                    isEnabled: isEnabled,
                    onChange: { start, end in span = (start, end) }, onCommit: { _, _ in })
            }
        }
    }

    /// Placeholder audio bars with a playhead, in the stage range handles sit on.
    private struct GalleryWaveform<Overlay: View>: View {
        let playhead: Double
        @ViewBuilder let overlay: (CGFloat) -> Overlay

        private static var bars: [Double] {
            (0..<64).map { index in
                let x = Double(index)
                return 0.25 + 0.6 * abs(sin(x * 0.37) * cos(x * 0.11))
            }
        }

        var body: some View {
            GeometryReader { proxy in
                let width = proxy.size.width
                WaveformStage(
                    waveform: { _ in
                        HStack(alignment: .center, spacing: 2) {
                            ForEach(Array(Self.bars.enumerated()), id: \.offset) { _, height in
                                Capsule()
                                    .fill(Palette.textTertiary)
                                    .frame(height: proxy.size.height * 0.8 * height)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .frame(maxHeight: .infinity)
                    },
                    marks: {
                        EmptyView()
                    },
                    handles: {
                        overlay(width)
                    },
                    playhead: {
                        WaveformPlayhead(fraction: playhead)
                    })
            }
            .frame(height: 128)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: ControlMetrics.containerRadius))
        }
    }

    // MARK: - Forms and rows

    private struct FormsSection: View {
        @ScaledMetric(relativeTo: .body) private var formHeight: CGFloat = 520
        // periphery:ignore - read only as a $ binding
        @State private var text = ""
        // periphery:ignore - read only as a $ binding
        @State private var choice = 0
        // periphery:ignore - read only as a $ binding
        @State private var setting = true
        // periphery:ignore - read only as a $ binding
        @State private var singleLine = ""
        // periphery:ignore - read only as a $ binding
        @State private var notes = ""
        // periphery:ignore - read only as a $ binding
        @State private var summary = ""
        // periphery:ignore - read only as a $ binding
        @State private var query = ""
        @FocusState private var searchFocused: Bool
        @State private var meter = "4/4"
        @State private var page: String? = "Chosen page"
        @ScaledMetric(relativeTo: .body) private var selectionFormHeight: CGFloat = 200

        var body: some View {
            GallerySection(heading: "Forms and rows") {
                GalleryItem(heading: "Form rows") {
                    GroupedForm {
                        Section {
                            LabeledContent("Name") {
                                TextField("Name", text: $text, prompt: Text("Not Set"))
                                    .contentMask()
                                    .textEntry(.name)
                                    .labelsHidden()
                                    .multilineTextAlignment(.trailing)
                            }
                            PopUpPicker("Picker", selection: $choice, options: [0, 1]) {
                                ["Choice", "Other choice"][$0]
                            }
                            Toggle("Setting", isOn: $setting)
                            MenuRow("Menu row", value: meter) {
                                ForEach(["3/4", "4/4", "6/8"], id: \.self) { choice in
                                    Toggle(
                                        choice,
                                        isOn: Binding {
                                            meter == choice
                                        } set: { _ in
                                            meter = choice
                                        })
                                }
                            }
                            NavigationLink {
                                Text("Page")
                            } label: {
                                LabeledContent("Pushes a page", value: "Summary")
                            }
                            DisclosureRowButton(action: {}) {
                                LabeledContent("Opens a sheet") {
                                    Text("Summary").foregroundStyle(Palette.textSecondary)
                                }
                            }
                        } header: {
                            Text("Group heading")
                        } footer: {
                            Text("Help for the group: one or two sentences.")
                        }
                        Section {
                            AsyncButton("Sync Now", action: { try await Task.sleep(for: .milliseconds(1800)) }) { _ in }
                        } footer: {
                            Text("Last synced 5 minutes ago.")
                        }
                        Section {
                            Button("Delete", role: .destructive) {}
                        }
                    }
                    // Scrolls inside its frame at the larger text sizes.
                    .frame(height: formHeight)
                    .clipShape(RoundedRectangle(cornerRadius: ControlMetrics.containerRadius))
                }
                GalleryItem(heading: "Selection form: GroupedSelectionForm") {
                    GroupedSelectionForm(selection: $page) {
                        Section {
                            ForEach(["A page", "Chosen page", "Another page"], id: \.self) { title in
                                LabeledContent(title, value: "Summary")
                                    .groupedSelectionRow(title, selection: page)
                            }
                        }
                    }
                    .frame(height: selectionFormHeight)
                    .clipShape(RoundedRectangle(cornerRadius: ControlMetrics.containerRadius))
                }
                GalleryItem(heading: "Text field: FilledTextFieldStyle") {
                    TextField("Placeholder", text: $singleLine).contentMask().textEntry(.name).textFieldStyle(.filled)
                    TextField("Notes", text: $notes, axis: .vertical)
                        .contentMask()
                        .textEntry(.prose)
                        .textFieldStyle(.filledMultiline)
                }
                GalleryItem(heading: "Search in a list: SearchField") {
                    SearchField(prompt: "Search", query: $query, isFocused: $searchFocused)
                    SearchField(prompt: "Search", query: .constant("Forked Deer"), isFocused: $searchFocused)
                }
                GalleryItem(heading: "Multiline field: MultilineTextField") {
                    MultilineTextField("Description", text: $summary, prompt: "Write a description")
                }
            }
        }
    }

    // MARK: - Status

    private struct StatusSection: View {
        var body: some View {
            GallerySection(heading: "Status") {
                GalleryItem(heading: "Badge") {
                    FlowLayout(spacing: 8) {
                        Badge("Archived")
                        Badge("75% · \u{2212}2")
                        Badge("Save 17%", kind: .brand)
                        Badge("Archived", size: .row)
                        KeyPill("D", size: .compact, quiet: true)
                    }
                }
                GalleryItem(heading: "Status glyph") {
                    HStack(spacing: 16) {
                        StatusGlyph("unknown")
                        StatusGlyph("learning")
                        StatusGlyph("known")
                        StatusGlyph("known", archived: true)
                    }
                }
            }
        }
    }

    // MARK: - Motion moments

    private struct MotionSection: View {
        var body: some View {
            GallerySection(heading: "Motion moments") {
                GalleryItem(heading: "A new loop opens from the playhead") { LoopMoment() }
                GalleryItem(heading: "A status change fills its ring") { StatusMoment() }
                GalleryItem(heading: "Undo puts it back where it was") { UndoMoment() }
            }
        }
    }

    private struct LoopMoment: View {
        @State private var loopID: Int?
        @State private var span = (start: 70.0, end: 130.0)
        @Environment(\.colorScheme) private var colorScheme

        private let duration = 195.0
        private let playhead = 88.0

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                GalleryWaveform(playhead: playhead / duration) { width in
                    if let loopID {
                        RangeHandles(
                            start: span.start, end: span.end, duration: duration,
                            color: Palette.loop(1, scheme: colorScheme), wash: Palette.loopTint(1, scheme: colorScheme),
                            scale: { CGFloat($0 / duration) * width }, time: { Double($0 / max(width, 1)) * duration },
                            snapPoints: [], playhead: playhead, minimumLength: 0.5, movesSpan: true,
                            insertionID: loopID,
                            onChange: { start, end in span = (start, end) }, onCommit: { _, _ in })
                    }
                }
                AdaptiveStack {
                    Button {
                        span = (70, 130)
                        loopID = (loopID ?? 0) + 1
                    } label: {
                        Label("New Loop", systemImage: "plus")
                    }
                    .buttonStyle(.tinted)
                    .controlSize(.small)
                    .disabled(loopID != nil)
                    Button("Delete Loop", role: .destructive) { loopID = nil }
                        .buttonStyle(.tinted)
                        .controlSize(.small)
                        .disabled(loopID == nil)
                }
            }
        }
    }

    private struct StatusMoment: View {
        @State private var status = "learning"

        var body: some View {
            AdaptiveStack {
                HStack(spacing: 12) {
                    StatusGlyph(status)
                    Text(StatusStyle.label(status))
                        .foregroundStyle(Palette.textPrimary)
                }
                Spacer(minLength: 0)
                Button(status == "known" ? "Mark learning" : "Mark known") {
                    status = status == "known" ? "learning" : "known"
                }
                .buttonStyle(.tinted)
                .controlSize(.small)
            }
        }
    }

    private struct UndoMoment: View {
        @State private var rows = ["First item", "Second item", "Third item"]
        @State private var banner: UndoBannerItem?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            VStack(spacing: 0) {
                ForEach(rows, id: \.self) { row in
                    AdaptiveStack {
                        Text(row).foregroundStyle(Palette.textPrimary)
                        Spacer(minLength: 0)
                        Button("Remove", role: .destructive) { remove(row) }
                            .buttonStyle(.text)
                    }
                    .galleryRow()
                    .restoredRow()
                }
            }
            .galleryGroup()
            .frame(minHeight: 132, alignment: .top)
            .padding(.bottom, 72)
            .undoBanner($banner)
            Button("Show a notice with a filled button") {
                banner = UndoBannerItem(
                    message: "Every place is taken. Remove an item to make room.", filledActionTitle: "See items"
                ) {}
            }
            .buttonStyle(.text)
        }

        private func remove(_ row: String) {
            guard let index = rows.firstIndex(of: row) else { return }
            withAnimation(PhoneMotion.resolve(reduceMotion: reduceMotion).animation(Motion.state)) {
                _ = rows.remove(at: index)
            }
            banner = UndoBannerItem(message: "Removed \u{201C}\(row)\u{201D}") {
                rows.insert(row, at: min(index, rows.count))
            }
        }
    }

    #if os(macOS)
        // MARK: - Mac only

        private enum MacGalleryContainer: Hashable {
            case page, card
        }

        /// The states a Mac control draws, each pinned so a capture shows it without a pointer.
        private enum MacGalleryState: Hashable, CaseIterable {
            case rest, hover, pressed, focus, disabled

            var caption: String {
                switch self {
                case .rest: "Rest"
                case .hover: "Hover"
                case .pressed: "Pressed"
                case .focus: "Focus"
                case .disabled: "Disabled"
                }
            }

            var pressState: MacPressState {
                switch self {
                case .hover: .hover
                case .pressed: .pressed
                default: .rest
                }
            }
        }

        private struct MacOnlySection: View {
            @State private var container = MacGalleryContainer.page

            var body: some View {
                GallerySection(heading: "Mac only") {
                    MacSegmented(
                        selection: $container, options: [.page, .card],
                        label: { $0 == .page ? "On the page" : "On a card" }, title: "Container")
                    MacOnlyControls()
                        .modifier(MacGalleryCard(isShown: container == .card))
                    MacFormRows()
                    MacFooters()
                }
            }
        }

        /// Draws its content on a `surface` card, where controls take the raised fill.
        private struct MacGalleryCard: ViewModifier {
            let isShown: Bool

            func body(content: Content) -> some View {
                if isShown {
                    content
                        .padding(16)
                        .background(Palette.surface, in: .rect(cornerRadius: MacControl.cardRadius))
                        .macSurfaceContainer()
                } else {
                    content
                }
            }
        }

        /// One copy of a control per state, captioned.
        private struct MacStates<Content: View>: View {
            var states: [MacGalleryState] = MacGalleryState.allCases
            @ViewBuilder let content: () -> Content

            var body: some View {
                FlowLayout(spacing: 16, lineSpacing: 12) {
                    ForEach(states, id: \.self) { state in
                        VStack(alignment: .leading, spacing: 6) {
                            content()
                                .environment(\.macPreviewState, state.pressState)
                                .environment(\.macPreviewFocused, state == .focus)
                                .disabled(state == .disabled)
                            Text(state.caption)
                                .font(.caption)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
            }
        }

        private struct MacOnlyControls: View {
            // periphery:ignore - read only as a $ binding
            @State private var level = "Medium"
            @State private var filter = "Any"
            @State private var sort = "Name"
            // periphery:ignore - read only as a $ binding
            @State private var field = ""
            // periphery:ignore - read only as a $ binding
            @State private var filled = "Value"
            // periphery:ignore - read only as a $ binding
            @State private var title = ""
            // periphery:ignore - read only as a $ binding
            @State private var notes = ""
            // periphery:ignore - read only as a $ binding
            @State private var firstItem = false
            // periphery:ignore - read only as a $ binding
            @State private var secondItem = true
            @State private var off = false
            @State private var on = true
            // periphery:ignore - read only as a $ binding
            @State private var cents = 12.0
            @State private var count = 4
            // periphery:ignore - read only as a $ binding
            @State private var segment = 1

            var body: some View {
                VStack(alignment: .leading, spacing: 24) {
                    GalleryItem(heading: "Pop-up: MacPopUp") {
                        MacStates {
                            MacPopUp("Level", selection: $level, options: ["Easy", "Medium", "Hard"], label: { $0 })
                                .labelsHidden()
                        }
                        HStack(spacing: 16) {
                            MacPopUp(
                                "Filter", selection: $filter, options: ["Any", "First", "Second"], label: { $0 },
                                isSet: filter != "Any")
                            MacPopUp(
                                "Level", selection: $level, options: ["Easy", "Medium", "Hard"], label: { $0 },
                                size: .regular)
                        }
                        .fixedSize()
                    }
                    GalleryItem(heading: "Pull-down: MacPullDown") {
                        MacStates {
                            MacPullDown("Actions", value: "Actions", size: .regular) {
                                Button("Rename") {}
                                Button("Duplicate") {}
                                Divider()
                                Button("Delete", role: .destructive) {}
                            }
                            .labelsHidden()
                        }
                    }
                    GalleryItem(heading: "Inline pop-up: MacInlinePopUpStyle") {
                        MacStates {
                            MacPopUpMenu(style: .macInlinePopUp) {
                                ForEach(["Name", "Date Added", "Last Played"], id: \.self) { choice in
                                    Toggle(
                                        choice,
                                        isOn: Binding {
                                            sort == choice
                                        } set: { _ in
                                            sort = choice
                                        })
                                }
                            } label: {
                                Text(sort)
                            }
                            .fixedSize()
                        }
                    }
                    GalleryItem(heading: "Text field: macField") {
                        MacStates(states: [.rest, .focus, .disabled]) {
                            TextField("Placeholder", text: $field)
                                .contentMask()
                                .textFieldStyle(.macField)
                                .frame(width: 180)
                        }
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                TextField("Name", text: $filled)
                                    .contentMask()
                                    .textFieldStyle(.macField(isInvalid: true))
                                Text("That name is already in use.")
                                    .font(MacStyle.secondary)
                                    .foregroundStyle(Palette.danger)
                            }
                            TextField("Link", text: $field)
                                .contentMask()
                                .textFieldStyle(.macField(leadingSymbol: "link"))
                        }
                        .frame(maxWidth: 400)
                    }
                    GalleryItem(heading: "Title field: macTitleField") {
                        MacStates(states: [.rest, .focus, .disabled]) {
                            TextField("Untitled", text: $title)
                                .contentMask()
                                .textFieldStyle(.macTitleField)
                                .frame(width: 180)
                        }
                        MacStates(states: [.rest, .focus]) {
                            TextField("Untitled", text: $title)
                                .contentMask()
                                .textFieldStyle(.macTitleField(.page))
                                .frame(width: 320)
                        }
                    }
                    GalleryItem(heading: "Text area: MacTextArea") {
                        MacStates(states: [.rest, .focus, .disabled]) {
                            MacTextArea("Notes", text: $notes, placeholder: "Several lines", minLines: 3, maxLines: 6)
                                .frame(width: 180)
                        }
                    }
                    GalleryItem(heading: "Checkbox: macCheckbox") {
                        MacStates {
                            HStack(spacing: 8) {
                                Toggle("First item", isOn: $firstItem)
                                Toggle("Second item", isOn: $secondItem)
                            }
                            .toggleStyle(.macCheckbox)
                        }
                    }
                    GalleryItem(heading: "Switch: macSwitch") {
                        MacStates(states: [.rest, .disabled]) {
                            HStack(spacing: 12) {
                                Toggle("Off", isOn: $off).macSwitch(isOn: off)
                                Toggle("On", isOn: $on).macSwitch(isOn: on)
                            }
                        }
                    }
                    GalleryItem(heading: "Slider: MacSlider") {
                        MacStates {
                            MacSlider(value: $cents, in: -50...50, detent: 0, accessibilityLabel: "Cents")
                                .frame(width: 160)
                        }
                    }
                    GalleryItem(heading: "Stepper: MacStepper") {
                        MacStates {
                            stepper(size: .regular)
                        }
                        HStack(spacing: 16) {
                            stepper(size: .small)
                            MacStepper(
                                value: "-12", decrement: {}, increment: {}, canDecrement: false, canIncrement: true,
                                accessibilityLabel: "At a limit")
                        }
                    }
                    GalleryItem(heading: "Segmented on this container: MacSegmented") {
                        MacStates(states: [.rest, .hover, .focus, .disabled]) {
                            MacSegmented(
                                selection: $segment, options: [0, 1, 2], label: { ["One", "Two", "Three"][$0] },
                                title: "Choice")
                        }
                    }
                    GalleryItem(heading: "Row: MacRowStyle") {
                        MacStates {
                            Button {
                            } label: {
                                MacGalleryRowLabel(title: "Opens more", value: "Summary")
                            }
                            .buttonStyle(.macRow)
                            .frame(width: 220)
                        }
                    }
                }
            }

            private func stepper(size: MacButtonStyle.Size) -> some View {
                MacStepper(
                    value: "\(count)", decrement: { count -= 1 }, increment: { count += 1 }, canDecrement: count > 0,
                    canIncrement: count < 12, accessibilityLabel: "Count", size: size)
            }
        }

        private struct MacGalleryRowLabel: View {
            let title: String
            let value: String

            var body: some View {
                HStack(spacing: 8) {
                    Text(title)
                    Spacer(minLength: 8)
                    Text(value)
                        .foregroundStyle(Palette.textSecondary)
                    Image(systemName: "chevron.forward")
                        .font(MacStyle.rowChevron)
                        .foregroundStyle(Palette.textSecondary)
                        .accessibilityHidden(true)
                }
            }
        }

        /// A form card's rows: values at their ends, rows that open more, and a disabled one, so
        /// a hovered row's fill and its hidden hairlines show against its neighbors.
        private struct MacFormRows: View {
            // periphery:ignore - read only as a $ binding
            @State private var isOn = true
            // periphery:ignore - read only as a $ binding
            @State private var choice = "Medium"
            @State private var count = 2

            var body: some View {
                GalleryItem(heading: "Rows in a card: MacFormSection and MacRowStyle") {
                    MacFormSection("Group heading", subtitle: "Help for the group: one or two sentences.") {
                        Toggle("Setting", isOn: $isOn)
                        MacPopUp("Choice", selection: $choice, options: ["Easy", "Medium", "Hard"], label: { $0 })
                        LabeledContent("Count") {
                            MacStepper(
                                value: "\(count)", decrement: { count -= 1 }, increment: { count += 1 },
                                canDecrement: count > 0, canIncrement: count < 12, accessibilityLabel: "Count",
                                size: .small)
                        }
                        Button {
                        } label: {
                            MacGalleryRowLabel(title: "Opens more", value: "Summary")
                        }
                        .buttonStyle(.macRow)
                        Button {
                        } label: {
                            MacGalleryRowLabel(title: "Opens more, hovered", value: "Summary")
                        }
                        .buttonStyle(.macRow)
                        .environment(\.macPreviewState, .hover)
                        Button {
                        } label: {
                            MacGalleryRowLabel(title: "Opens more, focused", value: "Summary")
                        }
                        .buttonStyle(.macRow)
                        .environment(\.macPreviewFocused, true)
                        Button {
                        } label: {
                            MacGalleryRowLabel(title: "Opens more, disabled", value: "Summary")
                        }
                        .buttonStyle(.macRow)
                        .disabled(true)
                        DisclosureRowButton(action: {}) {
                            LabeledContent {
                                Text("Summary").foregroundStyle(Palette.textSecondary)
                            } label: {
                                Text("Opens more, with help")
                                Text("Help for the row: one or two sentences, which wrap beside the value.")
                            }
                        }
                    }
                    .frame(maxWidth: 480)
                }
            }
        }

        private struct MacFooters: View {
            var body: some View {
                GalleryItem(heading: "Sheet footer: MacActionBar") {
                    VStack(spacing: 16) {
                        MacActionBar(
                            cancel: .init("Cancel", role: .secondary) {},
                            primary: .init("Create", role: .primary) {}
                        ) {
                            Button("Reset") {}.buttonStyle(.macPlain)
                        }
                        MacActionBar(
                            cancel: .init("Cancel", role: .secondary) {},
                            primary: .init("Save", role: .primary, isEnabled: false) {}
                        ) {
                            Text("Name the item to save it.")
                                .font(MacStyle.secondary)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .clipShape(.rect(cornerRadius: MacControl.cardRadius))
                }
            }
        }
    #endif

    extension View {
        fileprivate func galleryRow() -> some View {
            frame(maxWidth: .infinity, minHeight: ControlMetrics.rowHeight, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .foregroundStyle(Palette.textPrimary)
                .contentShape(.rect)
        }

        fileprivate func galleryGroup() -> some View {
            background(Palette.surface, in: RoundedRectangle(cornerRadius: ControlMetrics.containerRadius))
        }
    }
#endif
