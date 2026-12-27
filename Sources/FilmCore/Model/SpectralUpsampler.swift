import Foundation

/// Linear Rec.2020 RGB → spectrum, after Jakob & Hanika 2019, "A Low-Dimensional Function Space for Efficient
/// Spectral Upsampling". Each linear-sRGB colour maps to the smooth reflectance
///     s(λ) = sigmoid(c0·λ'² + c1·λ' + c2),   λ' = (λ − 380) / 350,   sigmoid(x) = ½ + x / (2√(1+x²))
/// whose colour under D65 matches the target (CIELAB error ≈ 0 wherever a reflectance can produce it;
/// Rec.2020 colours beyond the reflectance gamut get the closest achievable spectrum). The coefficients are precomputed
/// on a 3 × N³ grid (one cube per "largest channel") and interpolated per pixel on the GPU.
///
/// Why: film layers respond to spectra, not RGB. Reconstructing a plausible spectrum per pixel lets
/// the film's real sensitivity curves act on it, instead of a single 3×3 approximation.
public final class SpectralUpsampler: @unchecked Sendable {
    /// Loaded from the table the build script puts in the app; calculated if there isn't one (e.g. `swift run`).
    public static let shared: SpectralUpsampler =
        Bundle.main.url(forResource: tableName, withExtension: nil).flatMap { SpectralUpsampler(contentsOf: $0) } ?? calculated()
    public static let res = 64
    /// Largest max-channel value fitted as a reflectance; brighter colours are fitted at this lightness
    /// and scaled up (scene radiance has no absolute reflectance scale).
    public static let lightnessCap: Double = 1.0

    /// coefficients[face][(z * res + y) * res + x] = (c0, c1, c2)
    public let coefficients: [[SIMD4<Float>]]
    /// Worst CIELAB fit error over grid targets inside the sRGB gamut, and over all of Rec.2020.
    public let worstFitError: Double
    public let worstFitErrorRec2020: Double

    private static let wl = Spectral.wavelengths
    private static let lambdaN = wl.map { ($0 - 380) / 350 }
    private static let d65 = Spectral.daylight(cct: 6504)
    private static let observer: [[Double]] = {
        let ySum = wl.indices.reduce(0) { $0 + d65[$1] * SpectralTables.cmfY[$1] }
        return wl.indices.map { i in Spectral.cmf(index: i).map { $0 * d65[i] / ySum } }
    }()
    private static let white: [Double] = (0..<3).map { c in observer.reduce(0) { $0 + $1[c] } }

    public static func zValue(_ k: Int) -> Double {
        func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
        return smooth(smooth(Double(k) / Double(res - 1)))
    }

    @inline(__always) static func sigmoid(_ x: Double) -> Double { 0.5 + x / (2 * (1 + x * x).squareRoot()) }

    public static func spectrum(_ c: [Double]) -> [Double] {
        lambdaN.map { l in sigmoid((c[0] * l + c[1]) * l + c[2]) }
    }

    private static func lab(of c: [Double]) -> [Double] {
        var xyz = [0.0, 0, 0]
        for (i, l) in lambdaN.enumerated() {
            let s = sigmoid((c[0] * l + c[1]) * l + c[2])
            xyz[0] += s * observer[i][0]; xyz[1] += s * observer[i][1]; xyz[2] += s * observer[i][2]
        }
        return Spectral.lab(xyz, white: white)
    }

    /// Gauss–Newton with step halving. Returns the coefficients and the final ΔE.
    private static func fit(target: [Double], start: [Double]) -> ([Double], Double) {
        let tLab = Spectral.lab(Spectral.rec2020ToXYZ * target, white: white)
        var c = start
        var r = zip(lab(of: c), tLab).map { $0 - $1 }
        var err = sqrt(r.reduce(0) { $0 + $1 * $1 })
        for _ in 0..<40 where err > 1e-3 {
            var J = [[Double]](repeating: [0, 0, 0], count: 3)
            for j in 0..<3 {
                var cp = c; cp[j] += 1e-4
                let lp = lab(of: cp)
                for i in 0..<3 { J[i][j] = (lp[i] - tLab[i] - r[i]) / 1e-4 }
            }
            guard let inv = Mat3(J).safeInverse else { break }
            let step = inv * r
            var scale = 1.0, improved = false
            for _ in 0..<10 {
                let cn = (0..<3).map { c[$0] - scale * step[$0] }
                let rn = zip(lab(of: cn), tLab).map { $0 - $1 }
                let en = sqrt(rn.reduce(0) { $0 + $1 * $1 })
                if en < err { c = cn; r = rn; err = en; improved = true; break }
                scale *= 0.5
            }
            if !improved { break }
        }
        return (c, err)
    }

    /// Fit with restarts: warm start, neutral start, and an optional extra guess; keep the best.
    private static func robustFit(target: [Double], starts: [[Double]]) -> ([Double], Double) {
        var best = fit(target: target, start: starts[0])
        for st in starts.dropFirst() where best.1 > 0.05 {
            let r = fit(target: target, start: st)
            if r.1 < best.1 { best = r }
        }
        return best
    }

    private static func determinant(_ a: [[Double]]) -> Double {
        a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0]) + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
    }

    private init(coefficients: [[SIMD4<Float>]], worstFitError: Double, worstFitErrorRec2020: Double) {
        self.coefficients = coefficients
        self.worstFitError = worstFitError
        self.worstFitErrorRec2020 = worstFitErrorRec2020
    }

    // MARK: Precomputed table

    /// File layout (little-endian): magic, grid size (UInt32), the two worst fit errors (Double), then
    /// c0, c1, c2 as Float32 for every grid point of the three faces.
    public static let tableName = "SpectralUpsampler.table"
    private static let magic = Data("FSUT0001".utf8)
    private static let headerSize = 8 + 4 + 16

    public func tableData() -> Data {
        var d = Self.magic
        func put(_ v: some FixedWidthInteger) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        put(UInt32(Self.res)); put(worstFitError.bitPattern); put(worstFitErrorRec2020.bitPattern)
        var values: [UInt32] = []
        values.reserveCapacity(9 * Self.res * Self.res * Self.res)
        for face in coefficients { for c in face { for i in 0..<3 { values.append(c[i].bitPattern.littleEndian) } } }
        values.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }

    /// Nil if the file is missing, truncated or made for a different grid.
    public convenience init?(contentsOf url: URL) {
        let count = Self.res * Self.res * Self.res
        guard let d = try? Data(contentsOf: url), d.count == Self.headerSize + 3 * count * 12, d.prefix(8) == Self.magic else { return nil }
        let table: (faces: [[SIMD4<Float>]], worst: Double, worst2020: Double)? = d.withUnsafeBytes { raw in
            guard UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self)) == UInt32(Self.res) else { return nil }
            func double(_ o: Int) -> Double { Double(bitPattern: UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt64.self))) }
            func float(_ o: Int) -> Float { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))) }
            let faces = (0..<3).map { f in
                (0..<count).map { i -> SIMD4<Float> in
                    let o = Self.headerSize + (f * count + i) * 12
                    return SIMD4(float(o), float(o + 4), float(o + 8), 0)
                }
            }
            return (faces, double(12), double(20))
        }
        guard let table else { return nil }
        self.init(coefficients: table.faces, worstFitError: table.worst, worstFitErrorRec2020: table.worst2020)
    }

    /// Fits the whole grid: about two minutes of CPU time, spread over every core.
    public static func calculated() -> SpectralUpsampler {
        let res = Self.res
        var faces = [[SIMD4<Float>]](repeating: [SIMD4<Float>](repeating: .zero, count: res * res * res), count: 3)
        let lock = NSLock()
        var worst = 0.0, worst2020 = 0.0
        let start = res / 5
        func inSRGB(_ t: [Double]) -> Bool { (Spectral.srgbToRec2020.inverse * t).allSatisfy { $0 >= -1e-6 && $0 <= 1 + 1e-6 } }
        DispatchQueue.concurrentPerform(iterations: 3 * res) { job in
            let face = job / res, yi = job % res
            var local = [SIMD4<Float>](repeating: .zero, count: res * res)   // (z, x) for this y
            var localWorst = 0.0, localWorst2020 = 0.0
            func prev(_ zi: Int, _ xi: Int) -> [Double] {
                guard xi > 0 else { return [0, 0, 0] }
                let v = local[zi * res + xi - 1]; return [Double(v.x), Double(v.y), Double(v.z)]
            }
            for xi in 0..<res {
                let x = Double(xi) / Double(res - 1), y = Double(yi) / Double(res - 1)
                func target(_ zi: Int) -> [Double] {
                    let z = Self.zValue(zi)
                    var t = [0.0, 0, 0]
                    t[face] = z; t[(face + 1) % 3] = x * z; t[(face + 2) % 3] = y * z
                    return t
                }
                var c = [0.0, 0, 0]
                var startC = c
                for zi in start..<res {
                    let (cc, e) = Self.robustFit(target: target(zi), starts: [c, [0, 0, 0], prev(zi, xi)])
                    c = cc; if zi == start { startC = cc }
                    local[zi * res + xi] = SIMD4(Float(c[0]), Float(c[1]), Float(c[2]), 0)
                    if zi > 2 { localWorst2020 = max(localWorst2020, e); if inSRGB(target(zi)) { localWorst = max(localWorst, e)
                    } }
                }
                c = startC
                for zi in stride(from: start - 1, through: 0, by: -1) {
                    let (cc, e) = Self.robustFit(target: target(zi), starts: [c, [0, 0, 0], prev(zi, xi)])
                    c = cc
                    local[zi * res + xi] = SIMD4(Float(c[0]), Float(c[1]), Float(c[2]), 0)
                    if zi > 2 { localWorst2020 = max(localWorst2020, e); if inSRGB(target(zi)) { localWorst = max(localWorst, e) } }
                }
            }
            lock.lock()
            for zi in 0..<res { for xi in 0..<res { faces[face][(zi * res + yi) * res + xi] = local[zi * res + xi] } }
            worst = max(worst, localWorst); worst2020 = max(worst2020, localWorst2020)
            lock.unlock()
        }
        return SpectralUpsampler(coefficients: faces, worstFitError: worst, worstFitErrorRec2020: worst2020)
    }

    // MARK: CPU lookup (mirrors the shader)

    static func invSmooth(_ s: Double) -> Double { 0.5 - sin(asin(1 - 2 * min(max(s, 0), 1)) / 3) }

    /// Spectrum for a linear-sRGB colour.
    public func spectrum(srgb: [Double]) -> [Double] { spectrum(rgb: Spectral.srgbToRec2020 * srgb) }

    /// Spectrum for a linear Rec.2020 colour (values > 1 scale the spectrum, negatives clamp to 0).
    public func spectrum(rgb: [Double]) -> [Double] {
        let c = rgb.map { max(0, $0) }
        let m = c.max()!
        guard m > 1e-9 else { return [Double](repeating: 0, count: Self.wl.count) }
        let scale = max(m / Self.lightnessCap, 1)
        let t = c.map { $0 / scale }
        let face = c[0] >= c[1] && c[0] >= c[2] ? 0 : (c[1] >= c[2] ? 1 : 2)
        let z = t[face]
        let x = t[(face + 1) % 3] / z, y = t[(face + 2) % 3] / z
        let zi = Self.invSmooth(Self.invSmooth(z))
        let r = Double(Self.res - 1)
        let co = trilinear(face, x * r, y * r, zi * r)
        return Self.spectrum(co).map { $0 * scale }
    }

    private func trilinear(_ face: Int, _ x: Double, _ y: Double, _ z: Double) -> [Double] {
        let res = Self.res
        func cl(_ v: Double) -> (Int, Int, Double) {
            let v = min(max(v, 0), Double(res - 1))
            let i0 = min(Int(v), res - 2)
            return (i0, i0 + 1, v - Double(i0))
        }
        let (x0, x1, fx) = cl(x), (y0, y1, fy) = cl(y), (z0, z1, fz) = cl(z)
        var out = [0.0, 0, 0]
        for (zi, wz) in [(z0, 1 - fz), (z1, fz)] {
            for (yi, wy) in [(y0, 1 - fy), (y1, fy)] {
                for (xi, wx) in [(x0, 1 - fx), (x1, fx)] {
                    let v = coefficients[face][(zi * res + yi) * res + xi]
                    let w = wx * wy * wz
                    out[0] += Double(v.x) * w; out[1] += Double(v.y) * w; out[2] += Double(v.z) * w
                }
            }
        }
        return out
    }
}
