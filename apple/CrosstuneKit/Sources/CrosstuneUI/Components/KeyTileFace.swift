import CrosstuneDesign
import SwiftUI

/// A tune's key on a rounded square in its key's pill colors, with the mode under it when one
/// is given. Use it wherever a tune's key shows as a tile, so every tile reads the same.
struct KeyTileFace: View {
    let key: String
    /// The mode, when it is one worth naming.
    var mode: String?
    let size: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    /// The tile's outline, for a tile that needs its shape for a hit area or a border.
    static func shape(size: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: size / 4, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(key)
                .font(.system(size: size * 0.4, weight: .bold))
                .tracking(-0.5)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let mode {
                Text(mode)
                    .font(.system(size: size * 0.18, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 4)
        .foregroundStyle(KeyTileColors.text(key, scheme: colorScheme))
        .frame(width: size, height: size)
        .background(KeyTileColors.background(key, scheme: colorScheme), in: Self.shape(size: size))
    }
}

/// The colors of a key tile, shared by every tile that shows a tune's key.
enum KeyTileColors {
    static func background(_ key: String, scheme: ColorScheme) -> AnyShapeStyle {
        // A key this build cannot read keeps the tile with the neutral fill rather than a hue.
        pillColors(key, scheme: scheme).map { AnyShapeStyle($0.background.color) } ?? AnyShapeStyle(Palette.field)
    }

    static func text(_ key: String, scheme: ColorScheme) -> AnyShapeStyle {
        pillColors(key, scheme: scheme).map { AnyShapeStyle($0.text.color) } ?? AnyShapeStyle(.textPrimary)
    }

    private static func pillColors(_ key: String, scheme: ColorScheme) -> KeyColor.PillColors? {
        KeyColor.pillColors(key: key, scheme: scheme, chosen: false)
    }
}
