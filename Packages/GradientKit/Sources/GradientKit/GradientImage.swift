import CoreImage

/// how a gradient spreads from its drag line, in Krita's order
public enum GradientShape: Int, Codable, CaseIterable, Sendable {
    case linear, bilinear, radial, square, conical, conicalSymmetric, spiral, reverseSpiral
}

/// what a gradient does past its end, in Krita's order
public enum GradientRepeat: Int, Codable, CaseIterable, Sendable {
    case none, forwards, alternate
}

/// a colour stop in the target's encoding, straight alpha
public struct ColorStop: Sendable {
    public var offset: Float
    public var color: SIMD4<Float>

    public init(offset: Float, color: SIMD4<Float>) {
        self.offset = offset
        self.color = color
    }
}

/// a gradient drawn from `start` to `end`, as Krita's gradient tool paints it
public struct GradientImage: Sendable {
    public var stops: [ColorStop]
    /// in image pixels, top-left origin
    public var start: CGPoint
    public var end: CGPoint
    public var shape = GradientShape.linear
    public var repeats = GradientRepeat.none
    public var reverse = false
    /// noise amplitude added before quantising; one step of the target's depth, or 0 for none
    public var dither: Float = 0

    public init(stops: [ColorStop], start: CGPoint, end: CGPoint) {
        self.stops = stops
        self.start = start
        self.end = end
    }

    /// the gradient over an image of `size`, premultiplied, in Core Image's bottom-left space
    /// nil when start and end meet, where Krita paints nothing
    public func image(size: CGSize) -> CIImage? {
        guard start != end, !stops.isEmpty else { return nil }
        let extent = CGRect(origin: .zero, size: size)
        let lut = lookupTable
        return Self.kernel.apply(
            extent: extent, roiCallback: { _, _ in lut.extent },
            arguments: [lut, CIVector(cgPoint: start), CIVector(cgPoint: end), Float(size.height),
                        Float(shape.rawValue), Float(repeats.rawValue), reverse ? 1 : 0, dither])
    }

    private static let lutWidth = 1024

    /// the stops mixed premultiplied along one row, so fading to transparent doesn't darken
    private var lookupTable: CIImage {
        let sorted = stops.sorted { $0.offset < $1.offset }
        var values = [Float]()
        values.reserveCapacity(Self.lutWidth * 4)
        for index in 0..<Self.lutWidth {
            let t = Float(index) / Float(Self.lutWidth - 1)
            let upper = sorted.firstIndex { $0.offset >= t } ?? sorted.count - 1
            let lower = max(upper - 1, 0)
            let a = sorted[lower], b = sorted[upper]
            let span = b.offset - a.offset
            let f = t <= a.offset ? 0 : span > 0 ? min(max((t - a.offset) / span, 0), 1) : 1
            func premultiplied(_ c: SIMD4<Float>) -> SIMD4<Float> { SIMD4(c.x * c.w, c.y * c.w, c.z * c.w, c.w) }
            let mixed = premultiplied(a.color) * (1 - f) + premultiplied(b.color) * f
            values.append(contentsOf: [mixed.x, mixed.y, mixed.z, mixed.w])
        }
        let data = values.withUnsafeBytes { Data($0) }
        return CIImage(bitmapData: data, bytesPerRow: Self.lutWidth * 16,
                       size: CGSize(width: Self.lutWidth, height: 1), format: .RGBAf, colorSpace: nil)
    }

    private static let kernel: CIKernel = {
        do {
            guard let kernel = try CIKernel.kernels(withMetalString: source).first
            else { fatalError("gradient kernel missing") }
            return kernel
        } catch {
            fatalError("gradient kernel didn't compile: \(error)")
        }
    }()

    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    extern "C" [[stitchable]] float4 gradient(coreimage::sampler lut, float2 start, float2 end, float height,
                                               float shape, float repeats, float reverse, float dither,
                                               coreimage::destination dest) {
        float2 p = dest.coord();
        p.y = height - p.y;
        float2 v = end - start;
        float2 d = p - start;
        float length = max(sqrt(dot(v, v)), 1e-6);
        float2 along = v / length;
        float u = dot(d, along) / length;
        float w = dot(d, float2(-along.y, along.x)) / length;
        // angle from the drag line, 0…1 going around once
        float turn = atan2(d.y, d.x) - atan2(v.y, v.x);
        turn = fract(turn / (2 * M_PI_F));

        float t;
        switch (int(shape)) {
        case 1: t = abs(u); break;
        case 2: t = sqrt(dot(d, d)) / length; break;
        case 3: t = max(abs(u), abs(w)); break;
        case 4: t = turn; break;
        case 5: t = 1 - abs(turn * 2 - 1); break;
        case 6: t = fract(sqrt(dot(d, d)) / length + turn); break;
        case 7: t = fract(sqrt(dot(d, d)) / length - turn); break;
        default: t = u; break;
        }

        switch (int(repeats)) {
        case 1: t = fract(t); break;
        case 2: t = 1 - abs(fract(t / 2) * 2 - 1); break;
        default: t = clamp(t, 0.0, 1.0); break;
        }
        if (reverse > 0) t = 1 - t;

        float2 size = lut.size();
        float4 c = lut.sample(lut.transform(float2(t * (size.x - 1) + 0.5, 0.5)));
        if (dither > 0) {
            float noise = fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
            c = clamp(c + noise * dither, 0.0, 1.0);
            c.rgb = min(c.rgb, c.a);
        }
        return c;
    }
    """
}
