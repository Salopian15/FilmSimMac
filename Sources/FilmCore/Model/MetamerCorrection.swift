import Foundation

/// Corrects the film's response to *upsampled* spectra towards its response to *real* spectra.
///
/// A camera sees three numbers; many different spectra (metamers) produce them. The spectral
/// upsampler picks the smoothest one, but real surfaces aren't that smooth, and a film's
/// sensitivities differ from a camera's, so the film responds differently to the smooth guess.
/// We learn that difference from 2,325 measured reflectances (Munsell + natural objects): for each
/// stock, a quadratic map from the upsampled spectrum's chromatic log-exposure to the error.
/// It is neutral-preserving (zero for greys) and clamped to the training range.
///
/// Held out from training, it cuts the ColorChecker error of the film's layer exposures by ~60%
/// (see `filmsim-cli report`).
public struct MetamerCorrection: Sendable {
    /// 9 features × 3 layers: centred log-H (3), squares (3), cross terms (3).
    public let coefficients: [[Double]]
    public let lo: [Double]
    public let hi: [Double]

    static let identity = MetamerCorrection(coefficients: Array(repeating: [0, 0, 0], count: 9), lo: [-1, -1, -1], hi: [1, 1, 1])

    static func features(_ c: [Double]) -> [Double] {
        [c[0], c[1], c[2], c[0] * c[0], c[1] * c[1], c[2] * c[2], c[0] * c[1], c[1] * c[2], c[0] * c[2]]
    }

    /// Additive correction to log10 H for an upsampled spectrum's (uncorrected) layer exposure `h`.
    public func delta(logH l: [Double]) -> [Double] {
        let m = l.reduce(0, +) / 3
        let c = (0..<3).map { min(max(l[$0] - m, lo[$0]), hi[$0]) }
        let f = Self.features(c)
        return (0..<3).map { j in (0..<9).reduce(0.0) { $0 + f[$1] * coefficients[$1][j] } }
    }

    // MARK: Training

    static let reflectances: [[Double]] = {
        guard let data = Data(base64Encoded: ReflectanceTraining.base64) else { return [] }
        let n = Spectral.wavelengths.count
        let halves: [Float16] = data.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) }
        return (0..<ReflectanceTraining.count).map { i in (0..<n).map { Double(halves[i * n + $0]) } }
    }()

    /// The upsampler's spectrum for each training reflectance's colour (computed once).
    static let upsampled: [[Double]] = {
        let wl = Spectral.wavelengths
        let d65 = Spectral.daylight(cct: 6504)
        let ySum = wl.indices.reduce(0.0) { $0 + d65[$1] * SpectralTables.cmfY[$1] }
        let toRec2020 = Spectral.rec2020ToXYZ.inverse
        return reflectances.map { r in
            var xyz = [0.0, 0, 0]
            for k in wl.indices { let c = Spectral.cmf(index: k); for j in 0..<3 { xyz[j] += r[k] * d65[k] * c[j] / ySum } }
            return SpectralUpsampler.shared.spectrum(rgb: toRec2020 * xyz)
        }
    }()

    private static let lock = NSLock()
    private static var cache: [String: MetamerCorrection] = [:]

    /// Fits (or returns the cached) correction for a set of normalised layer weights [λ][layer].
    static func forWeights(_ w: [[Double]], key: String) -> MetamerCorrection {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[key] { return c }
        let c = fit(w)
        cache[key] = c
        return c
    }

    private static func fit(_ w: [[Double]]) -> MetamerCorrection {
        func logH(_ s: [Double]) -> [Double] {
            (0..<3).map { l in log10(max(s.indices.reduce(0.0) { $0 + s[$1] * w[$1][l] }, 1e-4)) }
        }
        var X: [[Double]] = [], Y: [[Double]] = []
        var lo = [Double](repeating: .infinity, count: 3), hi = [Double](repeating: -.infinity, count: 3)
        for (r, s) in zip(reflectances, upsampled) {
            let lt = logH(r), lj = logH(s)
            guard lj.min()! > -3 else { continue }     // ignore near-black samples
            let m = lj.reduce(0, +) / 3
            let c = lj.map { $0 - m }
            for i in 0..<3 { lo[i] = min(lo[i], c[i]); hi[i] = max(hi[i], c[i]) }
            X.append(features(c)); Y.append((0..<3).map { lt[$0] - lj[$0] })
        }
        guard X.count > 50 else { return .identity }
        // Normal equations (9×9), solved per layer, with a tiny ridge for stability.
        var ata = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 9)
        var aty = [[Double]](repeating: [0, 0, 0], count: 9)
        for (x, y) in zip(X, Y) {
            for i in 0..<9 {
                for j in 0..<9 { ata[i][j] += x[i] * x[j] }
                for l in 0..<3 { aty[i][l] += x[i] * y[l] }
            }
        }
        for i in 0..<9 { ata[i][i] += 1e-6 * Double(X.count) }
        let coef = solve(ata, aty)
        return MetamerCorrection(coefficients: coef, lo: lo, hi: hi)
    }

    /// Gaussian elimination with partial pivoting: A (n×n) · X = B (n×k).
    private static func solve(_ a0: [[Double]], _ b0: [[Double]]) -> [[Double]] {
        var a = a0, b = b0
        let n = a.count
        for col in 0..<n {
            let p = (col..<n).max { abs(a[$0][col]) < abs(a[$1][col]) }!
            a.swapAt(col, p); b.swapAt(col, p)
            let d = a[col][col]
            guard abs(d) > 1e-15 else { continue }
            for r in 0..<n where r != col {
                let f = a[r][col] / d
                if f == 0 { continue }
                for c in col..<n { a[r][c] -= f * a[col][c] }
                for c in 0..<b[r].count { b[r][c] -= f * b[col][c] }
            }
        }
        return (0..<n).map { i in b[i].map { $0 / a[i][i] } }
    }
}
