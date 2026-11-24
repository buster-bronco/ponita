import SwiftUI

/// how a finished lasso combines with the selection area
enum SelectionMode: Hashable {
    case add, subtract

    /// `area` with the lasso through `points` closed and combined in; nil once nothing is selected
    /// self-crossing loops fill all the way round, by the winding rule
    func apply(_ points: [CGPoint], to area: CGPath?) -> CGPath? {
        guard points.count >= 3 else { return area }
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        let loop = path.normalized(using: .winding)
        let result = switch self {
        case .add: area?.union(loop, using: .winding) ?? loop
        case .subtract: area?.subtracting(loop, using: .winding)
        }
        guard let result, !result.boundingBoxOfPath.isEmpty else { return nil }
        return result
    }
}

/// a change to the selection area
struct SelectionEdit: Command {
    let before: CGPath?
    let after: CGPath?

    var name: String { after == nil ? "Deselect" : "Select" }
    var cost: Int { 0 }

    func apply(to document: Document) { document.selectionArea = after }
    func revert(on document: Document) { document.selectionArea = before }
}

/// marching ants around the selection area and along the lasso being drawn
/// drawn in canvas space, so it turns and zooms with the canvas
struct SelectionOutline: View {
    /// image pixels, top-left origin
    let area: CGPath?
    let lasso: [CGPoint]
    let imageSize: CGSize
    /// canvas zoom, divided out so lines stay a point wide on screen
    let zoom: CGFloat

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                guard imageSize.width > 0, imageSize.height > 0 else { return }
                let scale = CGAffineTransform(scaleX: size.width / imageSize.width,
                                              y: size.height / imageSize.height)
                var path = Path()
                if let area { path.addPath(Path(area).applying(scale)) }
                let points = lasso.map { $0.applying(scale) }
                if points.count > 1 { path.addLines(points) }

                let dash = 4 / zoom
                let phase = (timeline.date.timeIntervalSinceReferenceDate * 16)
                    .truncatingRemainder(dividingBy: 8) / zoom
                context.stroke(path, with: .color(.white), lineWidth: 1 / zoom)
                context.stroke(path, with: .color(.black),
                               style: StrokeStyle(lineWidth: 1 / zoom, dash: [dash, dash], dashPhase: phase))

                // where the lasso will close when the pencil lifts
                if let first = points.first, let last = points.last, points.count > 2 {
                    var closing = Path()
                    closing.move(to: last)
                    closing.addLine(to: first)
                    context.stroke(closing, with: .color(.black.opacity(0.35)),
                                   style: StrokeStyle(lineWidth: 1 / zoom, dash: [dash, dash]))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
