import CoreGraphics
import CrosstuneCommands

/// The part of a page that shows one line, as shares of the page's width and height.
enum PageCrop {
    /// The room to the left of the line, where a mark or a number can stand before the title.
    private static let leftMargin = 0.04

    /// The part to show for a line: about one line more over and under it, inside the page. Nil when
    /// the line is not on the page, or has no size.
    static func area(of line: PagePosition) -> CGRect? {
        guard let line = lineOnPage(line) else { return nil }
        let left = max(0, line.minX - leftMargin)
        let top = max(0, line.minY - line.height)
        return CGRect(x: left, y: top, width: line.maxX - left, height: min(1, line.maxY + line.height) - top)
    }

    /// The line itself, without what is outside the page. Nil as in ``area(of:)``.
    static func lineOnPage(_ line: PagePosition) -> CGRect? {
        guard [line.left, line.top, line.right, line.bottom].allSatisfy(\.isFinite) else { return nil }
        let (left, right) = (max(0, line.left), min(1, line.right))
        let (top, bottom) = (max(0, line.top), min(1, line.bottom))
        guard left < right, top < bottom else { return nil }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
