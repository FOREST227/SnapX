import SwiftUI

/// The main row never takes its width or position from the parameter tray.
struct ScreenshotEditorToolbarMetrics {
    static let height: CGFloat = 49
    static let secondaryCapsuleHeight: CGFloat = 43
    static let secondaryTrackGap: CGFloat = 10
    static let maxOuterSubBubbleHeight = secondaryCapsuleHeight + secondaryTrackGap
    static let sectionSpacing: CGFloat = 12
    static let inset: CGFloat = 7
    static let toolSpacing: CGFloat = 2
    static let buttonSize: CGFloat = 35
    static let actionSize: CGFloat = 33
    static let dividerWidth: CGFloat = 9
    static let copyWidth: CGFloat = 76
    static let deliverySpacing: CGFloat = 4
    static let editWidth = actionSize * 4 + dividerWidth + inset * 2
    static let deliveryWidth = actionSize * 2 + copyWidth + deliverySpacing * 2 + inset * 2

    /// Fitting width budget for Row 1: 8 tools, edit actions and the delivery capsule.
    static var contentWidth: CGFloat {
        let count = CGFloat(ScreenshotEditorTool.allCases.count)
        let tools = count * buttonSize + (count - 1) * toolSpacing + 2 * inset
        return tools + editWidth + deliveryWidth + 2 * sectionSpacing
    }

    let width: CGFloat
    let usesEditMenu: Bool
    let drawingWidth: CGFloat
    let toolSide: CGFloat
    let slots: Int

    init(availableWidth: CGFloat = Self.contentWidth) {
        // Below 300 pt the entire row can scroll. Above that, keep Copy at the same trailing edge.
        width = min(Self.contentWidth, max(300, availableWidth))
        usesEditMenu = width < 515
        let edit = usesEditMenu ? Self.actionSize + Self.inset * 2 : Self.editWidth
        drawingWidth = width - Self.sectionSpacing * 2 - edit - Self.deliveryWidth
        let budget = drawingWidth - Self.inset * 2 + Self.toolSpacing
        slots = min(ScreenshotEditorTool.allCases.count, max(2, Int(budget / (28 + Self.toolSpacing))))
        toolSide = min(Self.buttonSize, budget / CGFloat(slots) - Self.toolSpacing)
    }

    var usesToolMenu: Bool { slots < ScreenshotEditorTool.allCases.count }

    func visibleTools(selected: ScreenshotEditorTool) -> [ScreenshotEditorTool] {
        guard usesToolMenu else { return ScreenshotEditorTool.allCases }
        var tools = Array(ScreenshotEditorTool.allCases.prefix(slots - 1))
        if !tools.contains(selected) { tools[tools.count - 1] = selected }
        return tools
    }

    func parameterCenter(for tool: ScreenshotEditorTool, trayWidth: CGFloat, track: ClosedRange<CGFloat>? = nil) -> CGFloat {
        let index = visibleTools(selected: tool).firstIndex(of: tool) ?? 0
        let pitch = toolSide + Self.toolSpacing
        let leading = (drawingWidth - CGFloat(slots - 1) * pitch) / 2
        let center = leading + CGFloat(index) * pitch
        // Track the selected tool while reserving some space for the settings on its right.
        let ideal = center + (width / 2 - center) / 3
        let span = track ?? 0...width
        let radius = min(span.upperBound - span.lowerBound, max(0, trayWidth)) / 2
        return min(span.upperBound - radius, max(span.lowerBound + radius, ideal))
    }
}

/// Measure the tray at its intrinsic width. No preference updates, geometry feedback or extra layout pass.
struct EditorParameterTrack: Layout {
    let width: CGFloat
    let tool: ScreenshotEditorTool
    let opensAbove: Bool
    var rowOffset: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: width, height: ScreenshotEditorToolbarMetrics.secondaryCapsuleHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let tray = subviews.first else { return }
        let proposal = ProposedViewSize(width: bounds.width, height: bounds.height)
        let size = tray.sizeThatFits(proposal)
        let metrics = ScreenshotEditorToolbarMetrics(availableWidth: bounds.width)
        // On a wide screen let the tray extend beyond the drawing group instead of freezing its
        // left edge as the first four tools are selected. Only the usable display is a hard stop.
        let track = (-rowOffset)...(bounds.width - rowOffset)
        let x = rowOffset + metrics.parameterCenter(for: tool, trayWidth: size.width, track: track)
        let y = opensAbove ? bounds.maxY - size.height / 2 : bounds.minY + size.height / 2
        tray.place(at: CGPoint(x: bounds.minX + x, y: y), anchor: .center, proposal: proposal)
    }
}

extension ScreenshotEditorLayout {
    /// Local flipped coordinates, excluding the menu bar and Dock even on a secondary display.
    var usableBounds: CGRect {
        let visible = visibleRect ?? CGRect(origin: .zero, size: screenSize)
        return visible.insetBy(dx: min(8, visible.width / 4), dy: min(8, visible.height / 4))
    }

    static func mainRow(for image: CGRect, in bounds: CGRect) -> CGRect {
        let width = min(ScreenshotEditorToolbarMetrics.contentWidth, bounds.width)
        let height = ScreenshotEditorToolbarMetrics.height
        let x = min(bounds.maxX - width, max(bounds.minX, (image.midX - width / 2).rounded()))
        let below = image.maxY + 14
        let above = image.minY - 14 - height
        let reserve = ScreenshotEditorToolbarMetrics.maxOuterSubBubbleHeight
        // Keep both rows outside the image when possible. If neither side fits, anchor to the bottom.
        let y: CGFloat
        if below + height + reserve <= bounds.maxY { y = below }
        else if above - reserve >= bounds.minY { y = above }
        else if below + height <= bounds.maxY { y = below }
        else if above >= bounds.minY { y = above }
        else { y = max(bounds.minY, bounds.maxY - height) }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func parameterTop(for row: CGRect, image: CGRect, in bounds: CGRect) -> CGFloat {
        let top = row.minY - ScreenshotEditorToolbarMetrics.maxOuterSubBubbleHeight
        let bottom = row.maxY + ScreenshotEditorToolbarMetrics.secondaryTrackGap
        if row.maxY <= image.minY && top >= bounds.minY { return top }
        if bottom + ScreenshotEditorToolbarMetrics.secondaryCapsuleHeight <= bounds.maxY { return bottom }
        return max(bounds.minY, top)
    }
}
