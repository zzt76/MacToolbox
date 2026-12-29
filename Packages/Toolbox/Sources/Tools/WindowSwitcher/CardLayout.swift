import CoreGraphics

/// Where the switcher's cards go. Each card is the app's icon and a title
/// above a picture of the window. All pictures share one height, and each
/// card is as wide as its window's shape needs, so a tall window gets a
/// narrow card. Cards fill balanced rows, centered: eight cards that don't
/// fit in one row go four and four, not five and three. Each group, such as
/// one window's tabs, starts a new row.
struct CardLayout: Equatable {
    static let padding: CGFloat = 22
    /// Room between cards, enough for the outline around the chosen one.
    static let spacing: CGFloat = 16
    static let header: CGFloat = 24
    /// Space between a card's edge and its picture.
    static let inset: CGFloat = 6
    static let minPicture: CGFloat = 60
    /// Wide enough for a readable title.
    static let minCardWidth: CGFloat = 140
    /// Very tall or wide windows are drawn in a box of this shape at most.
    static let aspects: ClosedRange<CGFloat> = 0.6...2.4

    let pictureHeight: CGFloat
    /// Each card's frame in the panel, top-left origin.
    let frames: [CGRect]
    /// Each card's row.
    let rows: [Int]
    let size: CGSize

    static let empty = CardLayout(pictureHeight: 0, frames: [], rows: [], size: .zero)

    var cardHeight: CGFloat { Self.cardHeight(pictureHeight) }

    static func cardHeight(_ picture: CGFloat) -> CGFloat { 2 * inset + header + picture }

    static func cardWidth(aspect: CGFloat, pictureHeight: CGFloat) -> CGFloat {
        let shape = min(max(aspect, aspects.lowerBound), aspects.upperBound)
        return max(minCardWidth, (pictureHeight * shape).rounded() + 2 * inset)
    }

    /// Splits cards into rows as evenly as possible, longer rows first.
    static func split(_ count: Int, rows: Int) -> [Int] {
        guard rows > 0 else { return [] }
        let base = count / rows
        let extra = count % rows
        return (0..<rows).map { $0 < extra ? base + 1 : base }
    }

    /// - Parameters:
    ///   - groups: the width-to-height ratio of each card's window, by group.
    ///   - pictureHeight: the height wanted. It shrinks until every card
    ///     fits in `maxSize`, down to `minPicture`.
    static func make(groups: [[CGFloat]], pictureHeight: CGFloat, maxSize: CGSize) -> CardLayout {
        var height = pictureHeight
        while true {
            let layout = arrange(groups, pictureHeight: height, maxWidth: maxSize.width)
            if layout.size.height <= maxSize.height || height <= minPicture { return layout }
            // Small steps, so it settles on the biggest size that fits.
            height = max(minPicture, (height * 0.95).rounded())
        }
    }

    private static func arrange(_ groups: [[CGFloat]], pictureHeight: CGFloat, maxWidth: CGFloat) -> CardLayout {
        let room = max(minCardWidth, maxWidth - 2 * padding)
        let height = cardHeight(pictureHeight)
        var widths: [CGFloat] = []
        var rowIndices: [[Int]] = []

        for group in groups where !group.isEmpty {
            let first = widths.count
            let groupWidths = group.map { min(cardWidth(aspect: $0, pictureHeight: pictureHeight), room) }
            widths += groupWidths
            // The fewest rows that fit, split evenly.
            var counts = [group.count]
            for rows in 1...group.count {
                counts = split(group.count, rows: rows)
                var start = 0
                let fits = counts.allSatisfy { count in
                    defer { start += count }
                    return rowWidth(groupWidths[start..<start + count]) <= room
                }
                if fits { break }
            }
            var start = first
            for count in counts where count > 0 {
                rowIndices.append(Array(start..<start + count))
                start += count
            }
        }

        let rowWidths = rowIndices.map { row in rowWidth(row.map { widths[$0] }[...]) }
        let content = rowWidths.max() ?? 0
        var frames = Array(repeating: CGRect.zero, count: widths.count)
        var rows = Array(repeating: 0, count: widths.count)
        for (row, indices) in rowIndices.enumerated() {
            var x = padding + ((content - rowWidths[row]) / 2).rounded()
            let y = padding + CGFloat(row) * (height + spacing)
            for index in indices {
                frames[index] = CGRect(x: x, y: y, width: widths[index], height: height)
                rows[index] = row
                x += widths[index] + spacing
            }
        }
        let count = CGFloat(rowIndices.count)
        let size = CGSize(width: content + 2 * padding,
                          height: 2 * padding + count * height + max(0, count - 1) * spacing)
        return CardLayout(pictureHeight: pictureHeight, frames: frames, rows: rows, size: size)
    }

    private static func rowWidth(_ widths: ArraySlice<CGFloat>) -> CGFloat {
        widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * spacing
    }

    /// Positions for moving up and down: the row, and the card's middle.
    var positions: [SwitcherLogic.Position] {
        zip(rows, frames).map { SwitcherLogic.Position(row: $0, column: Int($1.midX)) }
    }
}
