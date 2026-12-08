import CoreGraphics
import Testing
@testable import BrushKit

private let side = 32
private let center = CGPoint(x: 100, y: 100)

/// a square picture covered where `covered` says, by column and row
private func picture(angle: CGFloat = 0, covered: (Int, Int) -> Bool) -> ImageTip {
    let coverage = (0..<side * side).map { covered($0 % side, $0 / side) ? Float(1) : 0 }
    return ImageTip(width: side, height: side, coverage: coverage, angle: angle)
}

/// total coverage left and right of the dab's centre
private func halves(_ mask: DabMask) -> (left: Float, right: Float) {
    var left: Float = 0, right: Float = 0
    for y in 0..<mask.height {
        for x in 0..<mask.width {
            let value = mask.coverage[y * mask.width + x]
            if CGFloat(mask.x + x) + 0.5 < center.x { left += value } else { right += value }
        }
    }
    return (left, right)
}

@Test func pictureKeepsItsSideAndAHalfTurnFlipsIt() {
    let leftHalf = picture { column, _ in column < side / 2 }
    let upright = halves(DabMask(tip: leftHalf, diameter: CGFloat(side), center: center))
    #expect(upright.left > 0)
    #expect(upright.right < upright.left / 100)

    var flipped = leftHalf
    flipped.angle = .pi
    let turned = halves(DabMask(tip: flipped, diameter: CGFloat(side), center: center))
    #expect(turned.right > 0)
    #expect(turned.left < turned.right / 100)
}

@Test(arguments: [CGFloat(side) * 3, CGFloat(side), CGFloat(side) / 3, CGFloat(side) / 5])
func fullPictureCoversTheDabCentre(diameter: CGFloat) {
    let mask = DabMask(tip: picture { _, _ in true }, diameter: diameter, center: center)
    let x = Int(center.x) - mask.x, y = Int(center.y) - mask.y
    #expect(abs(mask.coverage[y * mask.width + x] - 1) < 1e-4)
}

@Test func smallerSizeGivesASmallerMaskWithLessCoverage() {
    let full = picture { _, _ in true }
    let big = DabMask(tip: full, diameter: CGFloat(side), center: center)
    let small = DabMask(tip: full, diameter: CGFloat(side) / 3, center: center)
    #expect(small.width < big.width)
    #expect(small.height < big.height)
    #expect(small.coverage.reduce(0, +) < big.coverage.reduce(0, +))
}

@Test func coverageStaysInRangeAndAnEmptyPictureGivesAnEmptyMask() {
    let checks = picture(angle: 0.4) { column, row in (column + row).isMultiple(of: 2) }
    for diameter in [CGFloat(side) * 2, CGFloat(side), CGFloat(side) / 3] {
        let mask = DabMask(tip: checks, diameter: diameter, center: center)
        #expect(mask.coverage.allSatisfy { (0...1).contains($0) })
    }
    let blank = DabMask(tip: picture { _, _ in false }, diameter: CGFloat(side), center: center)
    #expect(blank.coverage.allSatisfy { $0 == 0 })
    let missing = DabMask(tip: ImageTip(width: side, height: side, coverage: []), diameter: CGFloat(side), center: center)
    #expect(missing.coverage.isEmpty)
}
