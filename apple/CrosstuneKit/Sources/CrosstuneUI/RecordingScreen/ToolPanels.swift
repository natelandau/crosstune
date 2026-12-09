import CrosstuneDesign
import SwiftUI

/// Where a tool's panel opens: a part-height sheet, or a popover attached to the tool's button.
enum ToolPanelForm: Equatable {
    case sheet
    case popover
}

/// The rules of the tool row's panels.
enum ToolPanels {
    /// A sheet on a phone and an iPad at compact width, a popover on an iPad at regular width
    /// and on the Mac. A phone in landscape has a compact height and takes the sheet even at a
    /// regular width, as the attribute editors do.
    static func form(compactWidth: Bool, compactHeight: Bool) -> ToolPanelForm {
        AttributeEditorPresentation.presentsAsSheet(compactWidth: compactWidth, compactHeight: compactHeight)
            ? .sheet : .popover
    }

    /// The tool whose panel shows in `here` while panels open in `current`. The sheet and the
    /// popovers stay attached, and only the current form shows the open tool.
    static func shown(_ open: PracticeTool?, in here: ToolPanelForm, current: ToolPanelForm) -> PracticeTool? {
        here == current ? open : nil
    }

    /// The tool open after `dismissed`'s panel in `here` closes while panels open in `current`.
    /// A panel in a form that is no longer current closes because the window changed size, not
    /// because the person closed it, so the tool stays open to show again in the new form.
    static func openAfterDismissal(
        _ open: PracticeTool?, dismissed: PracticeTool, from here: ToolPanelForm, current: ToolPanelForm
    ) -> PracticeTool? {
        here == current && open == dismissed ? nil : open
    }
}

extension PracticeModel {
    /// What a tool's button reads under its circle and how it tints: its name at its default,
    /// else its value.
    func toolCaption(_ tool: PracticeTool) -> ToolCaptionResult {
        switch tool {
        case .speed: ToolCaption.speed(percent: speedPercent)
        case .pitch: ToolCaption.pitch(cents: pitchCents)
        case .isolate: ToolCaption.isolate(ToolCaption.Isolate(effectiveIsolate))
        }
    }

    /// What the Loops button reads: the repeating loop's name, else the tool's name.
    var loopsCaption: ToolCaptionResult {
        ToolCaption.loops(repeating: isRepeating ? selected.map { (name($0), $0.color) } : nil)
    }
}

/// The player's tool row: Speed, Pitch, and Isolate, each opening its panel, then Loops, which
/// edits loops in place, then AirPlay on iPhone and iPad. Playback goes on while a panel is
/// open. The panel follows the window: a size-class change while one is open shows it again in
/// the new form, since the model keeps which tool is open. On iPhone and iPad a panel's sheet
/// comes from ``View/toolPanelSheet(model:zoom:)`` on a view above the row, so the sheet stays
/// up while the row moves.
struct PracticeToolRow: View {
    let model: PracticeModel
    /// False disables the tools and closes an open panel.
    let isAvailable: Bool
    #if os(iOS)
        /// Where a panel's sheet zooms out of its tool's button.
        let zoom: Namespace.ID
    #endif
    /// Moves focus to a stop outside the tools, for when going unavailable disables the focused one.
    let focusOutside: () -> Void

    @Environment(\.practiceViews) private var views

    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
        @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    private var form: ToolPanelForm {
        #if os(iOS)
            ToolPanels.form(
                compactWidth: horizontalSizeClass == .compact, compactHeight: verticalSizeClass == .compact)
        #else
            .popover
        #endif
    }

    var body: some View {
        ToolRow {
            ForEach(PracticeTool.allCases) { tool in
                panelButton(tool)
            }
            loopsButton
            #if os(iOS)
                AudioRouteToolButton()
            #endif
        }
        .disabled(!isAvailable)
        .onChange(of: isAvailable) { _, isAvailable in
            if !isAvailable { model.becameUnavailable() }
        }
    }

    private func panelButton(_ tool: PracticeTool) -> some View {
        let caption = model.toolCaption(tool)
        return ToolPopoverButton(
            systemImage: tool.systemImage, name: tool.name, caption: caption.caption, state: caption.state,
            isPressed: model.openTool == tool, isPresented: popoverShown(tool), onFocusLeaves: focusOutside
        ) {
            // Pressing the open tool closes it; any other opens in its place.
            model.openTool = model.openTool == tool ? nil : tool
        } panel: {
            ToolPanel(model: model, tool: tool)
        }
        #if os(iOS)
            .zoomSource(id: tool, in: zoom)
        #endif
    }

    private var loopsButton: some View {
        let caption = model.loopsCaption
        return ToolButton(
            systemImage: PracticeTool.loopsSystemImage, name: PlayerToolText.loops, caption: caption.caption,
            state: caption.state,
            isPressed: model.isEditingLoops
        ) {
            model.toggleLoopEditing()
        }
    }

    /// Whether these views are the practice's on show. Views a shell built for a new width
    /// replaced take their panel down as they go, which is no closing by the musician.
    private var isOnShow: Bool { views == nil || model.shownIn == views }

    /// Whether `tool`'s popover shows: while it is the open tool and panels open as popovers.
    private func popoverShown(_ tool: PracticeTool) -> Binding<Bool> {
        Binding {
            ToolPanels.shown(model.openTool, in: .popover, current: form) == tool
        } set: { shows in
            guard !shows, isOnShow else { return }
            model.openTool = ToolPanels.openAfterDismissal(
                model.openTool, dismissed: tool, from: .popover, current: form)
        }
    }
}

/// A tool's panel, in its popover or its sheet.
private struct ToolPanel: View {
    let model: PracticeModel
    let tool: PracticeTool

    var body: some View {
        switch tool {
        case .speed: SpeedPanel(value: model.speedPercent, onChange: model.setSpeed)
        case .pitch:
            @Bindable var model = model
            PitchPanel(value: model.pitchCents, split: $model.pitchSplit, onChange: model.setPitch)
        case .isolate: LiveIsolatePanel(model: model)
        }
    }
}

#if os(iOS)
    /// Shows the open tool's panel in a sheet while panels open as sheets.
    private struct ToolPanelSheetPresenter: ViewModifier {
        let model: PracticeModel
        let zoom: Namespace.ID

        @Environment(\.practiceViews) private var views
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
        @Environment(\.verticalSizeClass) private var verticalSizeClass
        /// False until the view has appeared. A sheet asked for while the view is still
        /// appearing, as for a panel the views of a new shell take over while the old shell's
        /// sheet goes, never presents.
        @State private var canPresent = false

        private var form: ToolPanelForm {
            ToolPanels.form(compactWidth: horizontalSizeClass == .compact, compactHeight: verticalSizeClass == .compact)
        }

        func body(content: Content) -> some View {
            content
                .sheet(item: shown) { tool in
                    ToolPanelSheet(title: tool.name, onClose: { model.openTool = nil }) {
                        ToolPanel(model: model, tool: tool)
                    }
                    .zooms(from: tool, in: zoom)
                }
                .task { canPresent = true }
        }

        /// The open tool while panels open as sheets, so the sheet stays attached and a
        /// size-class change moves the open panel to a popover. Views a shell built for a new
        /// width replaced take their sheet down as they go, which is no closing by the musician.
        private var shown: Binding<PracticeTool?> {
            Binding {
                canPresent ? ToolPanels.shown(model.openTool, in: .sheet, current: form) : nil
            } set: { tool in
                guard tool == nil, views == nil || model.shownIn == views, let open = model.openTool else { return }
                model.openTool = ToolPanels.openAfterDismissal(open, dismissed: open, from: .sheet, current: form)
            }
        }
    }

    extension View {
        /// Shows the open tool's panel in a sheet over this view. Put it on a view above the
        /// tool row, which moves with the page's layout, so the sheet stays up as the row moves.
        func toolPanelSheet(model: PracticeModel, zoom: Namespace.ID) -> some View {
            modifier(ToolPanelSheetPresenter(model: model, zoom: zoom))
        }
    }

    /// A tool's panel in a part-height sheet, titled with the tool's name.
    private struct ToolPanelSheet<Content: View>: View {
        let title: String
        let onClose: @MainActor () -> Void
        @ViewBuilder let content: Content

        var body: some View {
            NavigationStack {
                ScrollView {
                    content
                        .padding(16)
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton(action: onClose)
                    }
                }
            }
            .partHeightSheet()
        }
    }
#endif
