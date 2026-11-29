import CoreGraphics

/// A tiling layout: turns a window count into frames.
///
/// - Window 0 is the "main" window.
/// - `ratio` is the main window's share of the width. It is remembered per
///   layout *and* per arrangement (`ratioKey`), so the 2-window split of
///   3 Columns doesn't fight its 3-window split.
/// - `weights` (one per window, default 1) size windows within a stack:
///   heights are proportional to them, so a resized stacked window keeps
///   its height instead of snapping back to an equal share.
///
/// To add a layout, implement this protocol and add it to `allLayouts`.
protocol Layout {
    static var id: String { get }
    var name: String { get }
    func defaultRatio(count: Int) -> CGFloat
    func frames(count: Int, in area: CGRect, ratio: CGFloat, weights: [CGFloat]) -> [CGRect]
    /// New ratio after the user resized window `index` to `frame`, or nil
    /// if this resize doesn't change the split.
    func ratio(afterResizing index: Int, count: Int, to frame: CGRect, in area: CGRect) -> CGFloat?
}

extension Layout {
    var id: String { Self.id }
    func defaultRatio(count: Int) -> CGFloat { 0.5 }
    func ratio(afterResizing index: Int, count: Int, to frame: CGRect, in area: CGRect) -> CGFloat? { nil }
    /// Where the ratio for `count` windows is stored. Layouts whose split
    /// means something different at different counts override this.
    func ratioKey(count: Int) -> String { id }
}

let allLayouts: [Layout] = [ThreeColumnLayout(), TallLayout(), FullscreenLayout()]

/// Main window in the middle column, others alternate left / right stacks.
/// 1 window: full. 2 windows: main left, adjustable split (default halves).
/// 3+: adjustable middle column (default equal thirds).
struct ThreeColumnLayout: Layout {
    static let id = "three-column"
    let name = "3 Columns"

    func defaultRatio(count: Int) -> CGFloat { count == 2 ? 0.5 : 1.0 / 3.0 }
    func ratioKey(count: Int) -> String { count == 2 ? "\(id).2" : id }

    func frames(count: Int, in area: CGRect, ratio: CGFloat, weights: [CGFloat]) -> [CGRect] {
        switch count {
        case 0: return []
        case 1: return [area]
        case 2:
            let (left, right) = area.divided(atDistance: area.width * ratio, from: .minXEdge)
            return [left, right]
        default:
            let mainWidth = area.width * ratio
            let sideWidth = (area.width - mainWidth) / 2
            let left = CGRect(x: area.minX, y: area.minY, width: sideWidth, height: area.height)
            let main = CGRect(x: left.maxX, y: area.minY, width: mainWidth, height: area.height)
            let right = CGRect(x: main.maxX, y: area.minY, width: sideWidth, height: area.height)

            // Window 1 -> left, 2 -> right, 3 -> left, ...
            let leftIdx = stride(from: 1, to: count, by: 2).map { $0 }
            let rightIdx = stride(from: 2, to: count, by: 2).map { $0 }

            var result = [CGRect](repeating: .zero, count: count)
            result[0] = main
            for (i, rect) in zip(leftIdx, left.stacked(weights: leftIdx.map { weights[$0] })) { result[i] = rect }
            for (i, rect) in zip(rightIdx, right.stacked(weights: rightIdx.map { weights[$0] })) { result[i] = rect }
            return result
        }
    }

    func ratio(afterResizing index: Int, count: Int, to frame: CGRect, in area: CGRect) -> CGFloat? {
        let share = frame.width / area.width
        switch count {
        case 2: return index == 0 ? share : 1 - share
        case 3...: return index == 0 ? share : 1 - 2 * share // sides stay mirrored around the main column
        default: return nil
        }
    }
}

/// Main window on the left, the rest stacked on the right.
struct TallLayout: Layout {
    static let id = "tall"
    let name = "Tall"

    func frames(count: Int, in area: CGRect, ratio: CGFloat, weights: [CGFloat]) -> [CGRect] {
        guard count > 1 else { return count == 1 ? [area] : [] }
        let (main, stack) = area.divided(atDistance: area.width * ratio, from: .minXEdge)
        return [main] + stack.stacked(weights: Array(weights[1..<count]))
    }

    func ratio(afterResizing index: Int, count: Int, to frame: CGRect, in area: CGRect) -> CGFloat? {
        guard count >= 2 else { return nil }
        let share = frame.width / area.width
        return index == 0 ? share : 1 - share
    }
}

/// Every window fills the screen; focus switches between them.
struct FullscreenLayout: Layout {
    static let id = "fullscreen"
    let name = "Fullscreen"

    func frames(count: Int, in area: CGRect, ratio: CGFloat, weights: [CGFloat]) -> [CGRect] {
        Array(repeating: area, count: count)
    }
}

extension CGRect {
    /// Splits vertically into rows proportional to `weights`, top to bottom
    /// (AX coordinates).
    func stacked(weights: [CGFloat]) -> [CGRect] {
        let total = weights.reduce(0, +)
        guard !weights.isEmpty, total > 0 else { return [] }
        var y = minY
        return weights.map { weight in
            let h = height * weight / total
            defer { y += h }
            return CGRect(x: minX, y: y, width: width, height: h)
        }
    }
}
