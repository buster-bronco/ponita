import Foundation

/// the shapes of a vector layer or a vector selection, stored as SVG in points
enum VectorShapes {
    /// `svg` with its page's top-left moved by `x`, `y` points; nil without Krita's page header
    static func moved(_ svg: Data, x: Double, y: Double) -> Data? {
        let header = /(<svg\s[^>]*?\swidth="([^"]+)pt"\s+height="([^"]+)pt"\s+viewBox=")([^\s"]+) ([^\s"]+) \2 \3"/
        guard var text = String(data: svg, encoding: .utf8), let match = text.firstMatch(of: header),
              let left = Double(match.4), let top = Double(match.5) else { return nil }
        // rounded so moving back lands on the stored origin
        let origin = [left + x, top + y].map { String(($0 * 1e6).rounded() / 1e6) }
        text.replaceSubrange(match.range, with: "\(match.1)\(origin[0]) \(origin[1]) \(match.2) \(match.3)\"")
        return Data(text.utf8)
    }
}

extension KraArchive {
    /// shape entries of vector layers, and of masks, fills and filters with a vector selection
    var shapePaths: [String] {
        paths.filter { $0.contains(/\.(shapelayer|shapeselection)\/content\.(svg|xml)$/) }
    }
}
