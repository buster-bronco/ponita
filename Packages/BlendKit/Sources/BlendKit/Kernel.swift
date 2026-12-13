import CoreImage

enum Kernel {
    /// blends a layer onto what's beneath it; both samples premultiplied, in the document's encoding
    static let composite: CIColorKernel = {
        do {
            guard let kernel = try CIKernel.kernels(withMetalString: source).first as? CIColorKernel
            else { fatalError("composite kernel missing") }
            return kernel
        } catch {
            fatalError("composite kernel didn't compile: \(error)")
        }
    }()

    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    namespace blend {
        enum Mode {
            normal, erase, behind, multiply, screen, overlay, darken, lighten, dodge, burn,
            hardLight, softLight, softLightSVG, difference, exclusion, add, linearDodge, linearBurn,
            hue, saturation, color, luminize
        };

        float lum(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }

        float3 clipColor(float3 c) {
            float l = lum(c);
            float n = min3(c.r, c.g, c.b), x = max3(c.r, c.g, c.b);
            if (n < 0) c = l + (c - l) * l / (l - n);
            if (x > 1) c = l + (c - l) * (1 - l) / (x - l);
            return c;
        }

        float3 setLum(float3 c, float l) { return clipColor(c + (l - lum(c))); }

        float sat(float3 c) { return max3(c.r, c.g, c.b) - min3(c.r, c.g, c.b); }

        float3 setSat(float3 c, float s) {
            float n = min3(c.r, c.g, c.b), x = max3(c.r, c.g, c.b);
            return x > n ? (c - n) * s / (x - n) : float3(0);
        }

        float3 hardLightOf(float3 s, float3 d) {
            return select(d + (2 * s - 1) - d * (2 * s - 1), d * 2 * s, s <= 0.5);
        }

        float3 apply(int mode, float3 s, float3 d) {
            switch (mode) {
            case multiply: return s * d;
            case screen: return s + d - s * d;
            case overlay: return hardLightOf(d, s);
            case darken: return min(s, d);
            case lighten: return max(s, d);
            case dodge: return select(select(min(1, d / (1 - s)), float3(1), s >= 1), float3(0), d <= 0);
            case burn: return select(select(1 - min(1, (1 - d) / s), float3(0), s <= 0), float3(1), d >= 1);
            case hardLight: return hardLightOf(s, d);
            case softLight:
                return select(2 * d * (1 - s) + sqrt(d) * (2 * s - 1), 2 * d * s + d * d * (1 - 2 * s), s < 0.5);
            case softLightSVG: {
                float3 e = select(sqrt(d), ((16 * d - 12) * d + 4) * d, d <= 0.25);
                return select(d + (2 * s - 1) * (e - d), d - (1 - 2 * s) * d * (1 - d), s <= 0.5);
            }
            case difference: return abs(s - d);
            case exclusion: return s + d - 2 * s * d;
            case add:
            case linearDodge: return min(1, s + d);
            case linearBurn: return max(0, s + d - 1);
            case hue: return setLum(setSat(s, sat(d)), lum(d));
            case saturation: return setLum(setSat(d, sat(s)), lum(d));
            case color: return setLum(s, lum(d));
            case luminize: return setLum(d, lum(s));
            default: return s;
            }
        }
    }

    extern "C" [[stitchable]] float4 composite(coreimage::sample_t s, coreimage::sample_t d, float opacity, float mode, float clip) {
        int m = int(mode);
        float sa = s.a * opacity, da = d.a;
        if (m == blend::erase) return d * (1 - sa);
        if (m == blend::behind) return d + s * opacity * (1 - da);
        float3 cs = s.a > 0 ? s.rgb / s.a : float3(0);
        float3 cd = da > 0 ? d.rgb / da : float3(0);
        float3 b = clamp(blend::apply(m, cs, cd), 0.0, 1.0);
        if (clip > 0) return float4(mix(cd, b, sa) * da, da);
        float3 c = sa * (1 - da) * cs + da * (1 - sa) * cd + sa * da * b;
        return float4(c, sa + da - sa * da);
    }
    """
}
