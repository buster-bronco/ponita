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

    private static let modes = BlendMode.allCases.map { "\($0) = \($0.rawValue)" }.joined(separator: ", ")

    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    namespace blend {
        enum Mode { \(modes) };

        // HSX models and what an HSX mode takes from each layer
        enum Model { hsy, hsv, hsl, hsi };
        enum Part { partHue, partSaturation, partColor, partLightness, partIncSaturation, partDecSaturation,
                    partIncLightness, partDecLightness };

        float lum(float3 c, int model) {
            switch (model) {
            case hsv: return max3(c.r, c.g, c.b);
            case hsl: return (max3(c.r, c.g, c.b) + min3(c.r, c.g, c.b)) / 2;
            case hsi: return (c.r + c.g + c.b) / 3;
            default: return dot(c, float3(0.299, 0.587, 0.114));
            }
        }

        float sat(float3 c, int model) {
            float n = min3(c.r, c.g, c.b), x = max3(c.r, c.g, c.b);
            switch (model) {
            case hsv: return x > 0 ? (x - n) / x : 0;
            case hsl: {
                float range = 1 - abs(x + n - 1);
                return range > 0 ? (x - n) / range : 0;
            }
            case hsi: {
                float i = (c.r + c.g + c.b) / 3;
                return i > 0 ? 1 - n / i : 0;
            }
            default: return x - n;
            }
        }

        float3 clipColor(float3 c, int model) {
            float l = lum(c, model);
            float n = min3(c.r, c.g, c.b);
            if (n < 0 && l - n > 0) c = l + (c - l) * l / (l - n);
            float x = max3(c.r, c.g, c.b);
            l = lum(c, model);
            if (x > 1 && x - l > 0) c = l + (c - l) * (1 - l) / (x - l);
            return c;
        }

        float3 setLum(float3 c, float l, int model) { return clipColor(c + (l - lum(c, model)), model); }

        float3 setSat(float3 c, float s) {
            float n = min3(c.r, c.g, c.b), x = max3(c.r, c.g, c.b);
            return x > n ? (c - n) * s / (x - n) : float3(0);
        }

        float3 hsx(int part, int model, float3 s, float3 d) {
            float ld = lum(d, model), sd = sat(d, model);
            switch (part) {
            case partHue: return setLum(setSat(s, sd), ld, model);
            case partSaturation: return setLum(setSat(d, sat(s, model)), ld, model);
            case partColor: return setLum(s, ld, model);
            case partLightness: return setLum(d, lum(s, model), model);
            case partIncSaturation: return setLum(setSat(d, mix(sd, 1.0, sat(s, model))), ld, model);
            case partDecSaturation: return setLum(setSat(d, sd * sat(s, model)), ld, model);
            case partIncLightness: return setLum(d, ld + lum(s, model), model);
            default: return setLum(d, ld - (1 - lum(s, model)), model);
            }
        }

        float dodgeOf(float s, float d) { return d <= 0 ? 0 : s >= 1 ? 1 : min(1.0, d / (1 - s)); }
        float burnOf(float s, float d) { return d >= 1 ? 1 : s <= 0 ? 0 : 1 - min(1.0, (1 - d) / s); }
        float hardLightOf(float s, float d) { return s <= 0.5 ? d * 2 * s : d + (2 * s - 1) - d * (2 * s - 1); }
        float penumbraOf(float s, float d) {
            return s >= 1 ? 1 : s + d < 1 ? d / (1 - s) / 2 : 1 - (1 - s) / d / 2;
        }

        // one channel of a separable mode
        float channel(int mode, float s, float d) {
            switch (mode) {
            case multiply: return s * d;
            case screen: return s + d - s * d;
            case overlay: return hardLightOf(d, s);
            case darken: return min(s, d);
            case lighten: return max(s, d);
            case dodge: return dodgeOf(s, d);
            case burn: return burnOf(s, d);
            case hardLight: return hardLightOf(s, d);
            case softLight: return s < 0.5 ? 2 * d * s + d * d * (1 - 2 * s) : 2 * d * (1 - s) + sqrt(d) * (2 * s - 1);
            case softLightSVG: {
                float e = d <= 0.25 ? ((16 * d - 12) * d + 4) * d : sqrt(d);
                return s <= 0.5 ? d - (1 - 2 * s) * d * (1 - d) : d + (2 * s - 1) * (e - d);
            }
            case difference: return abs(s - d);
            case exclusion: return s + d - 2 * s * d;
            case add:
            case linearDodge: return s + d;
            case linearBurn:
            case inverseSubtract: return s + d - 1;
            case subtract: return d - s;
            case divide: return s > 0 ? d / s : d > 0 ? 1 : 0;
            case grainMerge: return d + s - 0.5;
            case grainExtract: return d - s + 0.5;
            case hardMix: return d > 0.5 ? (s < 1 ? d / (1 - s) : 1) : (s > 0 ? 1 - (1 - d) / s : 0);
            case hardMixPhotoshop: return s + d > 1 + 1e-6 ? 1 : 0;
            case hardMixSofterPhotoshop: return 3 * d - 2 * (1 - s);
            case hardOverlay: return s >= 1 ? 1 : s > 0.5 ? d / (2 - 2 * s) : 2 * s * d;
            case penumbraA: return penumbraOf(s, d);
            case penumbraB: return penumbraOf(d, s);
            case penumbraC: return s >= 1 ? 1 : 2 / M_PI_F * atan(d / (1 - s));
            case penumbraD: return d >= 1 ? 1 : 2 / M_PI_F * atan(s / (1 - d));
            case vividLight:
                if (s <= 0) return d >= 1 ? 1 : 0;
                if (s < 0.5) return 1 - (1 - d) / (2 * s);
                if (s >= 1) return d > 0 ? 1 : 0;
                return d / (2 * (1 - s));
            case linearLight: return d + 2 * s - 1;
            case pinLight: return s < 0.5 ? min(d, 2 * s) : max(d, 2 * s - 1);
            case flatLight: return s <= 0 ? 0 : d > s ? penumbraOf(d, s) : penumbraOf(s, d);
            case superLight: {
                float p = 2.875;
                return s < 0.5 ? 1 - pow(pow(1 - d, p) + pow(1 - 2 * s, p), 1 / p)
                               : pow(pow(d, p) + pow(2 * s - 1, p), 1 / p);
            }
            case easyDodge: return s >= 1 ? 1 : pow(d, (1 - s) * 1.04);
            case easyBurn: return 1 - pow(s >= 1 ? 1e-12 : 1 - s, d * 1.04);
            case gammaDark: return s <= 0 ? 0 : pow(d, 1 / s);
            case gammaLight: return pow(d, s);
            case gammaIllumination: return s >= 1 ? 1 : 1 - pow(1 - d, 1 / (1 - s));
            case softLightPegtop: return (1 - 2 * s) * d * d + 2 * s * d;
            case softLightIFS: return pow(d, pow(2.0, 2 * (0.5 - s)));
            default: return s;
            }
        }

        float3 apply(int mode, float3 s, float3 d) {
            switch (mode) {
            case hue: return hsx(partHue, hsy, s, d);
            case saturation: return hsx(partSaturation, hsy, s, d);
            case color: return hsx(partColor, hsy, s, d);
            case luminize: return hsx(partLightness, hsy, s, d);
            case incSaturation: return hsx(partIncSaturation, hsy, s, d);
            case decSaturation: return hsx(partDecSaturation, hsy, s, d);
            case incLuminosity: return hsx(partIncLightness, hsy, s, d);
            case decLuminosity: return hsx(partDecLightness, hsy, s, d);
            case hueHSV: return hsx(partHue, hsv, s, d);
            case saturationHSV: return hsx(partSaturation, hsv, s, d);
            case colorHSV: return hsx(partColor, hsv, s, d);
            case incSaturationHSV: return hsx(partIncSaturation, hsv, s, d);
            case decSaturationHSV: return hsx(partDecSaturation, hsv, s, d);
            case incValue: return hsx(partIncLightness, hsv, s, d);
            case decValue: return hsx(partDecLightness, hsv, s, d);
            case hueHSL: return hsx(partHue, hsl, s, d);
            case saturationHSL: return hsx(partSaturation, hsl, s, d);
            case colorHSL: return hsx(partColor, hsl, s, d);
            case incSaturationHSL: return hsx(partIncSaturation, hsl, s, d);
            case decSaturationHSL: return hsx(partDecSaturation, hsl, s, d);
            case lightness: return hsx(partLightness, hsl, s, d);
            case incLightness: return hsx(partIncLightness, hsl, s, d);
            case decLightness: return hsx(partDecLightness, hsl, s, d);
            case hueHSI: return hsx(partHue, hsi, s, d);
            case saturationHSI: return hsx(partSaturation, hsi, s, d);
            case colorHSI: return hsx(partColor, hsi, s, d);
            case incSaturationHSI: return hsx(partIncSaturation, hsi, s, d);
            case decSaturationHSI: return hsx(partDecSaturation, hsi, s, d);
            case intensity: return hsx(partLightness, hsi, s, d);
            case incIntensity: return hsx(partIncLightness, hsi, s, d);
            case decIntensity: return hsx(partDecLightness, hsi, s, d);
            case darkerColor: return lum(s, hsy) < lum(d, hsy) ? s : d;
            case lighterColor: return lum(s, hsy) > lum(d, hsy) ? s : d;
            default: return float3(channel(mode, s.r, d.r), channel(mode, s.g, d.g), channel(mode, s.b, d.b));
            }
        }
    }

    extern "C" [[stitchable]] float4 composite(coreimage::sample_t s, coreimage::sample_t d, float opacity, float mode, float clip) {
        int m = int(mode);
        float sa = s.a * opacity, da = d.a;
        if (m == blend::erase) return d * (1 - sa);
        if (m == blend::behind) return d + s * opacity * (1 - da);
        if (m == blend::destinationIn) return d * sa;
        if (m == blend::destinationAtop) return float4(d.rgb * sa + s.rgb * opacity * (1 - da), sa);
        if (m == blend::copy) return mix(d, s, opacity);
        float3 cs = s.a > 0 ? s.rgb / s.a : float3(0);
        float3 cd = da > 0 ? d.rgb / da : float3(0);
        if (m == blend::copyRed || m == blend::copyGreen || m == blend::copyBlue) {
            int i = m - blend::copyRed;
            cd[i] = mix(cd[i], cs[i], sa);
            return float4(cd * da, da);
        }
        // opacity caps the alpha; the layer's own alpha is the flow toward it
        if (m == blend::alphaDarken) {
            float a = opacity > da ? mix(da, opacity, s.a) : da;
            return float4((da > 0 ? mix(cd, cs, sa) : cs) * a, a);
        }
        float3 b = clamp(blend::apply(m, cs, cd), 0.0, 1.0);
        if (clip > 0) return float4(mix(cd, b, sa) * da, da);
        float3 c = sa * (1 - da) * cs + da * (1 - sa) * cd + sa * da * b;
        return float4(c, sa + da - sa * da);
    }
    """
}
