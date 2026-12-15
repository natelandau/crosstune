import SwiftUI

#if os(iOS)
    import AVKit

    /// The system's route picker at the top of a larger touch area. A touch anywhere in the area
    /// goes to the picker, so the picker keeps drawing its own glyph, in the accent while a route
    /// other than this device is active, and opens its own list. At an accessibility text size a
    /// long press shows the tool in the large content viewer, as the other tools do.
    private final class RoutePickerCellView: UIView, UILargeContentViewerInteractionDelegate {
        private let picker = AVRoutePickerView()
        private let pickerDiameter: CGFloat

        init(pickerDiameter: CGFloat) {
            self.pickerDiameter = pickerDiameter
            super.init(frame: .zero)
            picker.prioritizesVideoDevices = false
            picker.tintColor = UIColor(Palette.textPrimary)
            picker.activeTintColor = UIColor(Palette.accent)
            addSubview(picker)
            isAccessibilityElement = true
            accessibilityLabel = PlayerToolText.airPlay
            accessibilityTraits = .button
            showsLargeContentViewer = true
            largeContentTitle = PlayerToolText.airPlay
            largeContentImage = UIImage(systemName: "airplay.audio")
            scalesLargeContentImage = true
            addInteraction(UILargeContentViewerInteraction(delegate: self))
        }

        // Every touch lands on the picker, whose own views show no large content, so the cell
        // answers for the whole area.
        func largeContentViewerInteraction(
            _ interaction: UILargeContentViewerInteraction, itemAt point: CGPoint
        ) -> (any UILargeContentViewerItem)? {
            self
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            picker.frame = CGRect(
                x: (bounds.width - pickerDiameter) / 2, y: 0, width: pickerDiameter, height: pickerDiameter)
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard bounds.contains(point), isUserInteractionEnabled, !isHidden else { return nil }
            return picker.hitTest(CGPoint(x: picker.bounds.midX, y: picker.bounds.midY), with: event)
        }
    }

    private struct RoutePickerCell: UIViewRepresentable {
        func makeUIView(context: Context) -> RoutePickerCellView {
            RoutePickerCellView(pickerDiameter: minimumTapTarget)
        }

        func updateUIView(_ view: RoutePickerCellView, context: Context) {}
    }

    /// The AirPlay tool: a tool button whose whole cell opens the system's list of places audio
    /// can play. Absent on the Mac, which has no such picker.
    package struct AudioRouteToolButton: View {
        package init() {}

        package var body: some View {
            ToolButtonFace(caption: PlayerToolText.airPlay, state: .default, isOpen: false) {
                Color.clear.frame(width: minimumTapTarget, height: minimumTapTarget)
            }
            .accessibilityHidden(true)
            .overlay { RoutePickerCell() }
        }
    }

    /// The AirPlay glyph alone at a touch target's size, for a row of player controls that names
    /// none of its glyphs.
    package struct AudioRouteButton: View {
        package init() {}

        package var body: some View {
            RoutePickerCell()
                .frame(width: minimumTapTarget, height: minimumTapTarget)
        }
    }
#endif
