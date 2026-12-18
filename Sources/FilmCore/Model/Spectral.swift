import Foundation

/// Row-major 3x3 matrix in double precision.
public struct Mat3: Sendable, Equatable {
    public var m: [[Double]]
    public init(_ m: [[Double]]) { self.m = m }
    public static let identity = Mat3([[1, 0, 0], [0, 1, 0], [0, 0, 1]])
    public static func diag(_ v: [Double]) -> Mat3 { Mat3([[v[0], 0, 0], [0, v[1], 0], [0, 0, v[2]]]) }

    public static func * (a: Mat3, b: Mat3) -> Mat3 {
        var r = [[Double]](repeating: [0, 0, 0], count: 3)
        for i in 0..<3 { for j in 0..<3 { r[i][j] = (0..<3).reduce(0) { $0 + a.m[i][$1] * b.m[$1][j] } } }
        return Mat3(r)
    }
    public static func * (a: Mat3, v: [Double]) -> [Double] {
        (0..<3).map { i in a.m[i][0] * v[0] + a.m[i][1] * v[1] + a.m[i][2] * v[2] }
    }
    /// Inverse, or nil when (near-)singular.
    public var safeInverse: Mat3? {
        let a = m
        let det = a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1])
                - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
                + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
        guard det.isFinite, abs(det) > 1e-12 else { return nil }
        return inverse
    }

    public var inverse: Mat3 {
        let a = m
        let det = a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1])
                - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
                + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
        precondition(abs(det) > 1e-12, "singular matrix")
        let i = 1 / det
        return Mat3([
            [(a[1][1] * a[2][2] - a[1][2] * a[2][1]) * i, (a[0][2] * a[2][1] - a[0][1] * a[2][2]) * i, (a[0][1] * a[1][2] - a[0][2] * a[1][1]) * i],
            [(a[1][2] * a[2][0] - a[1][0] * a[2][2]) * i, (a[0][0] * a[2][2] - a[0][2] * a[2][0]) * i, (a[0][2] * a[1][0] - a[0][0] * a[1][2]) * i],
            [(a[1][0] * a[2][1] - a[1][1] * a[2][0]) * i, (a[0][1] * a[2][0] - a[0][0] * a[2][1]) * i, (a[0][0] * a[1][1] - a[0][1] * a[1][0]) * i],
        ])
    }
}

public enum Spectral {
    /// Wavelength samples used everywhere (nm). 10 nm steps across the visible band.
    public static let wavelengths: [Double] = stride(from: 380.0, through: 730.0, by: 10.0).map { $0 }

    /// CIE 1931 2° colour matching functions (tabulated, CIE 015) at `wavelengths[i]`.
    public static func cmf(index i: Int) -> [Double] {
        [SpectralTables.cmfX[i], SpectralTables.cmfY[i], SpectralTables.cmfZ[i]]
    }

    /// Relative spectral power of a black body at temperature `t` (K).
    public static func planck(_ lnm: Double, _ t: Double) -> Double {
        let l = lnm * 1e-9
        return 1 / (pow(l, 5) * (exp(1.4388e-2 / (l * t)) - 1))
    }

    /// CIE daylight illuminant (D-series) for a correlated colour temperature, 4000–25000 K (CIE 015).
    public static func daylight(cct t: Double) -> [Double] {
        let tc = t * 1.4388 / 1.4380                  // ITS-90 correction used for D65 = 6504 K etc.
        let x: Double
        if tc <= 7000 { x = -4.6070e9 / pow(tc, 3) + 2.9678e6 / (tc * tc) + 0.09911e3 / tc + 0.244063 }
        else { x = -2.0064e9 / pow(tc, 3) + 1.9018e6 / (tc * tc) + 0.24748e3 / tc + 0.237040 }
        let y = -3 * x * x + 2.870 * x - 0.275
        let m = 0.0241 + 0.2562 * x - 0.7341 * y
        let m1 = (-1.3515 - 1.7703 * x + 5.9114 * y) / m
        let m2 = (0.0300 - 31.4424 * x + 30.0717 * y) / m
        return wavelengths.indices.map { SpectralTables.daylightS0[$0] + m1 * SpectralTables.daylightS1[$0] + m2 * SpectralTables.daylightS2[$0] }
    }

    /// Resamples tabulated data onto `wavelengths`. Outside the data the curve continues along the
    /// end slope (damped by `damping`, clamped at zero) — published curves often stop short of 380/730.
    public static func resample(_ pts: [DataPoint], damping: Double = 0.5, floor: Double? = 0) -> [Double] {
        let p = pts.sorted { $0.x < $1.x }
        return wavelengths.map { w in
            var v: Double
            if w < p[0].x {
                let slope = (p[1].y - p[0].y) / (p[1].x - p[0].x)
                v = p[0].y - slope * damping * (p[0].x - w)
            } else if w > p[p.count - 1].x {
                let n = p.count
                let slope = (p[n - 1].y - p[n - 2].y) / (p[n - 1].x - p[n - 2].x)
                v = p[n - 1].y + slope * damping * (w - p[n - 1].x)
            } else {
                var k = 0
                while k < p.count - 2 && w > p[k + 1].x { k += 1 }
                let t = (w - p[k].x) / (p[k + 1].x - p[k].x)
                v = p[k].y + (p[k + 1].y - p[k].y) * t
            }
            if let f = floor { v = max(f, v) }
            return v
        }
    }

    /// Log-sensitivity data → linear sensitivity on `wavelengths`; beyond the published range
    /// sensitivity falls off steeply (0.1 log units per nm).
    public static func sensitivity(fromLog pts: [DataPoint]) -> [Double] {
        let p = pts.sorted { $0.x < $1.x }
        return wavelengths.map { w in
            var v: Double
            if w < p[0].x { v = p[0].y - 0.1 * (p[0].x - w) }
            else if w > p[p.count - 1].x { v = p[p.count - 1].y - 0.1 * (w - p[p.count - 1].x) }
            else {
                var k = 0
                while k < p.count - 2 && w > p[k + 1].x { k += 1 }
                let t = (w - p[k].x) / (p[k + 1].x - p[k].x)
                v = p[k].y + (p[k + 1].y - p[k].y) * t
            }
            return pow(10, v)
        }
    }

    /// Cone-space (Bradford) adaptation with a degree of adaptation `degree` (1 = complete).
    public static func adaptation(from src: [Double], to dst: [Double], degree: Double) -> Mat3 {
        let b = Mat3([[0.8951, 0.2664, -0.1614], [-0.7502, 1.7135, 0.0367], [0.0389, -0.0685, 1.0296]])
        let s = b * src, d = b * dst
        // whites are normalised to Y = 1, so "no adaptation" is the identity
        let g = (0..<3).map { degree * d[$0] / s[$0] + (1 - degree) }
        return b.inverse * Mat3.diag(g) * b
    }

    /// CIELAB from XYZ relative to white `w`.
    public static func lab(_ xyz: [Double], white w: [Double]) -> [Double] {
        func f(_ t: Double) -> Double { t > 216.0 / 24389 ? cbrt(t) : (24389.0 / 27 * t + 16) / 116 }
        let fx = f(xyz[0] / w[0]), fy = f(xyz[1] / w[1]), fz = f(xyz[2] / w[2])
        return [116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)]
    }

    public static let srgbToXYZ = xyzToSRGB.inverse

    /// Linear ITU-R BT.2020 (D65) -> XYZ. The scene is decoded in this wide gamut so saturated
    /// colours reach the film instead of being clipped to sRGB.
    public static let rec2020ToXYZ = Mat3([
        [0.636958, 0.144617, 0.168881],
        [0.262700, 0.677998, 0.059302],
        [0.000000, 0.028073, 1.060985],
    ])
    public static let srgbToRec2020 = rec2020ToXYZ.inverse * srgbToXYZ

    /// XYZ (D65) -> linear sRGB / Rec.709.
    public static let xyzToSRGB = Mat3([
        [3.2404542, -1.5371385, -0.4985314],
        [-0.9692660, 1.8760108, 0.0415560],
        [0.0556434, -0.2040259, 1.0572252],
    ])
    public static let d65 = [0.95047, 1.0, 1.08883]

    /// Bradford chromatic adaptation from white `src` to white `dst` (XYZ).
    public static func bradford(from src: [Double], to dst: [Double]) -> Mat3 {
        let b = Mat3([[0.8951, 0.2664, -0.1614], [-0.7502, 1.7135, 0.0367], [0.0389, -0.0685, 1.0296]])
        let s = b * src, d = b * dst
        return b.inverse * Mat3.diag([d[0] / s[0], d[1] / s[1], d[2] / s[2]]) * b
    }

    /// Fritsch–Carlson monotone cubic interpolation, sampled on `xs`.
    /// Outside the data range the curve is held flat at its end values.
    public static func monotoneCubic(_ pts: [CurvePoint], at xs: [Double]) -> [Double] {
        let p = pts.sorted { $0.logE < $1.logE }
        let n = p.count
        let x = p.map(\.logE), y = p.map(\.density)
        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { d[i] = (y[i + 1] - y[i]) / (x[i + 1] - x[i]) }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]; m[n - 1] = d[n - 2]
        for i in 1..<(n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 }
        for i in 0..<(n - 1) {
            if d[i] == 0 { m[i] = 0; m[i + 1] = 0; continue }
            let a = m[i] / d[i], b = m[i + 1] / d[i]
            let s = a * a + b * b
            if s > 9 { let t = 3 / sqrt(s); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] }
        }
        return xs.map { xv in
            if xv <= x[0] { return y[0] }
            if xv >= x[n - 1] { return y[n - 1] }
            var k = 0
            while k < n - 2 && xv > x[k + 1] { k += 1 }
            let h = x[k + 1] - x[k], t = (xv - x[k]) / h
            let t2 = t * t, t3 = t2 * t
            return (2 * t3 - 3 * t2 + 1) * y[k] + (t3 - 2 * t2 + t) * h * m[k]
                 + (-2 * t3 + 3 * t2) * y[k + 1] + (t3 - t2) * h * m[k + 1]
        }
    }
}
