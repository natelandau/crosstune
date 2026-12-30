/// How large a prepared image can be. A larger one is made smaller and keeps its shape.
public struct ImageSizeLimit: Equatable, Sendable {
    /// The most pixels on the longer side.
    let longestEdge: Int
    /// The most squares of ``squareEdge`` pixels that cover the image. Nil for no such limit.
    let mostSquares: Int?

    static let squareEdge = 28

    /// A scan of a tune.
    public static let scan = ImageSizeLimit(longestEdge: 2400, mostSquares: nil)
    /// A photo that is read with AI. The model reads an image at its full size up to both limits, and
    /// makes a larger one smaller itself.
    public static let aiRead = ImageSizeLimit(longestEdge: 2576, mostSquares: 4784)

    /// The largest size within the limit for an image of this size.
    func size(width: Int, height: Int) -> (width: Int, height: Int) {
        let longer = max(width, height)
        let shorter = min(width, height)
        var edge = min(longer, longestEdge)
        var other = Self.scaled(shorter, by: edge, over: longer)
        if let mostSquares {
            // A part of a square counts as a whole one, so no formula gives the exact size.
            while edge > 1, Self.squares(along: edge) * Self.squares(along: other) > mostSquares {
                edge -= 1
                other = Self.scaled(shorter, by: edge, over: longer)
            }
        }
        return width >= height ? (edge, other) : (other, edge)
    }

    private static func scaled(_ length: Int, by edge: Int, over longer: Int) -> Int {
        max(1, Int((Double(length) * Double(edge) / Double(longer)).rounded()))
    }

    private static func squares(along length: Int) -> Int { (length + squareEdge - 1) / squareEdge }
}
