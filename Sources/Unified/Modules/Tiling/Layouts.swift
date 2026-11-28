import CoreGraphics

/// A tiling layout: turns a window count into frames.
/// Window 0 is the "main" window. `ratio` is the main window's share of
/// the width (adjustable with hotkeys or by dragging the main window's edge).
///
/// To add a layout, implement this protocol and add it to `allLayouts`.
protocol Layout {
    static var id: String { get }
    var name: String { get }
    var defaultRatio: CGFloat { get }
    func frames(count: Int, in area: CGRect, ratio: CGFloat) -> [CGRect]
}

extension Layout {
    var id: String { Self.id }
    var defaultRatio: CGFloat { 0.5 }
}

let allLayouts: [Layout] = [ThreeColumnLayout(), TallLayout(), FullscreenLayout()]

/// Main window in the middle column, others alternate left / right stacks.
/// 1 window: full. 2 windows: halves. Default ratio gives equal thirds.
struct ThreeColumnLayout: Layout {
    static let id = "three-column"
    let name = "3 Columns"
    var defaultRatio: CGFloat { 1.0 / 3.0 }

    func frames(count: Int, in area: CGRect, ratio: CGFloat) -> [CGRect] {
        switch count {
        case 0: return []
        case 1: return [area]
        case 2:
            let (left, right) = area.divided(atDistance: area.width / 2, from: .minXEdge)
            return [left, right]
        default:
            let mainWidth = area.width * ratio
            let sideWidth = (area.width - mainWidth) / 2
            let left = CGRect(x: area.minX, y: area.minY, width: sideWidth, height: area.height)
            let main = CGRect(x: left.maxX, y: area.minY, width: mainWidth, height: area.height)
            let right = CGRect(x: main.maxX, y: area.minY, width: sideWidth, height: area.height)

            // Window 1 -> left, 2 -> right, 3 -> left, ...
            let others = Array(1..<count)
            let leftIdx = others.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            let rightIdx = others.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)

            var result = [CGRect](repeating: .zero, count: count)
            result[0] = main
            for (i, rect) in zip(leftIdx, left.stacked(leftIdx.count)) { result[i] = rect }
            for (i, rect) in zip(rightIdx, right.stacked(rightIdx.count)) { result[i] = rect }
            return result
        }
    }
}

/// Main window on the left, the rest stacked on the right.
struct TallLayout: Layout {
    static let id = "tall"
    let name = "Tall"

    func frames(count: Int, in area: CGRect, ratio: CGFloat) -> [CGRect] {
        guard count > 1 else { return count == 1 ? [area] : [] }
        let (main, stack) = area.divided(atDistance: area.width * ratio, from: .minXEdge)
        return [main] + stack.stacked(count - 1)
    }
}

/// Every window fills the screen; focus switches between them.
struct FullscreenLayout: Layout {
    static let id = "fullscreen"
    let name = "Fullscreen"

    func frames(count: Int, in area: CGRect, ratio: CGFloat) -> [CGRect] {
        Array(repeating: area, count: count)
    }
}

extension CGRect {
    /// Splits vertically into `n` equal rows, top to bottom (AX coordinates).
    func stacked(_ n: Int) -> [CGRect] {
        guard n > 0 else { return [] }
        let h = height / CGFloat(n)
        return (0..<n).map { CGRect(x: minX, y: minY + CGFloat($0) * h, width: width, height: h) }
    }
}
