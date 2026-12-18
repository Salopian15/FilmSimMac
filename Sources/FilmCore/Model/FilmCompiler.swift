import Foundation
import simd

/// A film stock + develop settings + output resolution, reduced to the numbers the GPU needs.
///
/// Pipeline (per pixel):
///  1. linear RGB ──(Jakob–Hanika spectral upsampling)──▶ reflectance spectrum
///  2. spectrum × daylight × published layer sensitivities ──▶ layer exposure H (+ reciprocity failure)
///  3. H blurred by the fitted optical MTF, plus halation from the film base
///  4. log H ──(interimage)──▶ ──(published Status A / Status M curves → solved dye amounts)──▶ C, M, Y
///  5. development adjacency effect (the >100% part of the published MTF)
///  6. grain: calibrated to the published RMS granularity
///  Reversal:  7. dyes → spectral transmittance → viewing light → CIE observer → adapted RGB
///  Negative:  7. dyes + orange mask → transmittance → printer lamp → published paper sensitivities
///             8. paper exposure → published paper curves → paper dyes → reflectance under D50 → RGB
public struct CompiledFilm: Sendable {
    public let stock: FilmStock
    public let settings: DevelopSettings
    public let pixelPitch: Double                 // microns of film per image pixel
    public let isNegative: Bool                   // printed (colour negative or B&W)
    public let isMonochrome: Bool
    /// Fitted strength of Fuji's fourth layer (0 if none).
    public var fourthLayerStrength: Double = 0
    /// Interpolated development for B&W / published push sets (description).
    public var developmentLabel: String? = nil

    // Exposure
    public var layerWeights: [[Double]]           // [λ][layer]: daylight × sensitivity, normalised (white → 1)
    public var layerGain: [Double]                // per layer: 2^ev / 0.18 × reciprocity
    public var reciprocityLoss: [Double]          // log H per layer
    public var filmExposureSeconds: Double?
    public var interlayer: Mat3
    /// Learned correction from upsampled-spectrum exposure to real-spectrum exposure.
    public var metamer: MetamerCorrection

    // Curves: relative log exposure (0 = metered grey card) -> dye amount per layer
    public static let lutSize = 1024
    public static let lutLogMin = -4.0
    public static let lutLogMax = 3.0
    public var lut: [[Double]]                    // [layer][i]
    public var statusCurves: [[Double]]           // [layer][i] status density after push (for charts)
    public var aMin: [Double]
    public var aMax: [Double]

    // Film dyes
    public var dyes: [[Double]]                   // [c,m,y][λ]
    public var base: [Double]                     // [λ] base + mask density (negatives), 0 for reversal
    public var statusResponse: [[Double]]         // [R,G,B][λ] Status A or M products, normalised

    // Viewing (reversal: the film; negative: the print)
    public var observer: [[Double]]               // [λ][x,y,z], illuminant-weighted, Y(white) = 1
    public var whiteXYZ: [Double]
    public var outMatrix: Mat3
    public var scanGain: [Double]
    public var flare: Double

    // Print stage (negatives)
    public var paperLutMin = -4.0
    public var paperLutMax = 1.0
    public var paperDyes: [[Double]]              // [c,m,y][λ]
    public var paperLut: [[Double]]               // [layer][i] paper dye amount vs absolute log H
    public var printWeights: [[Double]]           // [λ][layer] printer lamp × paper sensitivity × grey-balance gain
    public var paperName: String?

    // Spatial (pixels)
    public var grainAmp: [Double]
    /// 0 binomial f(1−f) (reversal), 1 flat (colour negative), 2 √net-density (silver, monochrome noise)
    public var grainMode: Int
    public var grainSigmaPx: Double
    public var mtfSigma1Px: Double
    public var mtfSigma2Px: Double
    public var mtfWeight1: [Double]              // per layer
    public var adjacencyStrength: [Double]       // per layer
    public var adjacencySigmaPx: Double
    public var halationStrength: Double
    public var halationSigmaPx: Double
    public var halationGreen: Double

    // Microscope
    public var crystalRadius: [Double]
    public var crystalDensity: [Double]
    public var crystalCell: [Double]
    public var crystalPerCell: [Double]
    public var crystalNorm: [Double]

    // Diagnostics
    public var statusSolveError: Double           // worst status residual while building the film LUT
    public var baseStatus: [Double]               // status density of the bare base (negatives)
    /// Gains (R, G, B anchors) applied to the published D-min spectrum to match the curves (1 = unchanged).
    public var baseGain: [Double] = [1, 1, 1]

    public init(stock: FilmStock, settings s: DevelopSettings, pixelPitch: Double, exposureSeconds: Double? = nil) {
        self.stock = stock
        self.settings = s
        self.pixelPitch = pixelPitch
        let mono = stock.process == .blackAndWhite
        let negative = stock.process == .negative || mono
        isNegative = negative
        isMonochrome = mono
        let wl = Spectral.wavelengths, n = wl.count

        // ---- Exposure: daylight × published sensitivity, balanced so a white reflector gives H = 1
        // Daylight films are balanced to a CIE daylight; tungsten films (e.g. 3200 K) to a black body.
        let daylight = stock.balancedCCT >= 4000 ? Spectral.daylight(cct: stock.balancedCCT)
                                                  : wl.map { Spectral.planck($0, stock.balancedCCT) }
        var weights = [[Double]](repeating: [0, 0, 0], count: n)
        for l in 0..<3 {
            let sens = Spectral.sensitivity(fromLog: stock.layers[l].logSensitivity)
            let w = (0..<n).map { daylight[$0] * sens[$0] }
            let sum = w.reduce(0, +)
            for k in 0..<n { weights[k][l] = w[k] / sum }
        }
        var alpha = 0.0
        if let f4 = stock.fourthLayer {
            let s4 = Spectral.sensitivity(fromLog: f4.logSensitivity)
            let w4raw = (0..<n).map { daylight[$0] * s4[$0] }
            let sum4 = w4raw.reduce(0, +)
            let w4 = w4raw.map { $0 / sum4 }
            alpha = f4.strength ?? Self.cmfLobeStrength(weights: weights, fourth: w4, light: daylight)
            for k in 0..<n { weights[k][0] = (weights[k][0] - alpha * w4[k]) / (1 - alpha) }
        }
        fourthLayerStrength = alpha
        layerWeights = weights
        metamer = s.metamerCorrection
            ? MetamerCorrection.forWeights(weights, key: "\(stock.id)|\(stock.balancedCCT)|\(stock.layers.map { $0.logSensitivity.count })")
            : .identity
        let filmSeconds = exposureSeconds.map { $0 * pow(2, s.exposure) }
        filmExposureSeconds = filmSeconds
        let recip = (s.reciprocity ? filmSeconds.map { stock.reciprocity.loss(seconds: $0) } : nil) ?? [0, 0, 0]
        reciprocityLoss = recip
        layerGain = recip.map { pow(2, s.exposure) / 0.18 * pow(10, -$0) }
        var inter = [[Double]](repeating: [0, 0, 0], count: 3)
        for i in 0..<3 {
            for j in 0..<3 {
                let identity: Double = i == j ? 1 : 0
                inter[i][j] = mono ? identity : identity + (stock.interlayer[i][j] - identity) * s.interimage
            }
        }
        interlayer = Mat3(inter)

        // ---- Film dyes, base and densitometry
        let dyeCurves = stock.layers.map { Spectral.resample($0.dyeDensity) }
        dyes = dyeCurves
        var baseD = stock.baseDensity.map { Spectral.resample($0, damping: 0.3) } ?? [Double](repeating: 0, count: n)
        let statusTables = stock.densitometry == .statusM
            ? [SpectralTables.statusM_R, SpectralTables.statusM_G, SpectralTables.statusM_B]
            : [SpectralTables.statusA_R, SpectralTables.statusA_G, SpectralTables.statusA_B]
        let status = statusTables.map { r -> [Double] in let sum = r.reduce(0, +); return r.map { $0 / sum } }
        statusResponse = status
        // If the published D-min spectrum reads denser than the characteristic curves' own D-min (the curves
        // are the sensitometry), scale it down smoothly (gains at 450/550/650 nm) until they agree; otherwise
        // the dye solve would need negative dye.
        var baseGain = [1.0, 1.0, 1.0]
        if stock.baseDensity != nil {
            let curveDmin = (0..<3).map { l in stock.layers[l].curve.map(\.density).min()! }
            let measured = Self.statusDensity([0, 0, 0], dyes: dyeCurves, base: baseD, status: status)
            if (0..<3).contains(where: { measured[$0] > curveDmin[$0] + 0.01 }) {
                let goal = (0..<3).map { min(measured[$0], curveDmin[$0]) }
                func scaled(_ g: [Double]) -> [Double] {
                    wl.indices.map { k -> Double in
                        let w = wl[k]
                        let gain = w <= 450 ? g[2] : (w <= 550 ? g[2] + (g[1] - g[2]) * (w - 450) / 100
                                                     : (w <= 650 ? g[1] + (g[0] - g[1]) * (w - 550) / 100 : g[0]))
                        return baseD[k] * max(gain, 0)
                    }
                }
                var g = [1.0, 1.0, 1.0]
                for _ in 0..<20 {
                    let f0 = zip(Self.statusDensity([0, 0, 0], dyes: dyeCurves, base: scaled(g), status: status), goal).map { $0 - $1 }
                    if f0.map(abs).max()! < 1e-5 { break }
                    var J = [[Double]](repeating: [0, 0, 0], count: 3)
                    for j in 0..<3 {
                        var gp = g; gp[j] += 1e-4
                        let f1 = zip(Self.statusDensity([0, 0, 0], dyes: dyeCurves, base: scaled(gp), status: status), goal).map { $0 - $1 }
                        for i in 0..<3 { J[i][j] = (f1[i] - f0[i]) / 1e-4 }
                    }
                    guard let inv = Mat3(J).safeInverse else { break }
                    let step = inv * f0
                    g = (0..<3).map { g[$0] - step[$0] }
                }
                baseD = scaled(g)
                baseGain = g
            }
        }
        base = baseD
        self.baseGain = baseGain
        baseStatus = Self.statusDensity([0, 0, 0], dyes: dyeCurves, base: baseD, status: status)

        // ---- Characteristic curves → dye amounts. For every exposure, solve for the C/M/Y amounts whose
        // status densities (through the real dye spectra, on the real base) match all three published curves.
        let pp = stock.pushPull
        let push = min(max(s.push, pp.minStops), pp.maxStops)
        let k = max(0.3, 1 + pp.contrastPerStop * push)
        let xs = (0..<Self.lutSize).map { Self.lutLogMin + (Self.lutLogMax - Self.lutLogMin) * Double($0) / Double(Self.lutSize - 1) }
        let grey = stock.greyCardLogH
        // Negative curves are still rising where the published graph stops (~6.5 stops over grey).
        // Continue along the end slope for one more log unit rather than clipping at the graph edge.
        func extended(_ c: [CurvePoint]) -> [CurvePoint] {
            var pts = c.sorted { $0.logE < $1.logE }
            if negative, let last = pts.last, let ref = pts.last(where: { $0.logE <= last.logE - 0.3 }) {
                let slope = (last.density - ref.density) / (last.logE - ref.logE)
                pts += [CurvePoint(last.logE + 0.5, last.density + slope * 0.5), CurvePoint(last.logE + 1.0, last.density + slope * 1.0)]
            }
            return pts
        }
        var dCurves: [[Double]] = []
        let sets = (stock.pushSets ?? []).sorted { $0.stops < $1.stops }
        var setLabel: String? = nil
        if sets.count >= 2 {
            // Published curves for different development: interpolate between the bracketing sets.
            let p = min(max(s.push, sets.first!.stops), sets.last!.stops)
            let hi = sets.firstIndex { $0.stops >= p } ?? sets.count - 1
            let lo = max(0, hi - 1)
            let f = sets[hi].stops == sets[lo].stops ? 0 : (p - sets[lo].stops) / (sets[hi].stops - sets[lo].stops)
            for l in 0..<3 {
                let a = Spectral.monotoneCubic(extended(sets[lo].curves[l]), at: xs.map { $0 + grey })
                let b = Spectral.monotoneCubic(extended(sets[hi].curves[l]), at: xs.map { $0 + grey })
                dCurves.append(zip(a, b).map { $0 * (1 - f) + $1 * f })
            }
            setLabel = f < 0.02 ? sets[lo].label : (f > 0.98 ? sets[hi].label : "between \(sets[lo].label) and \(sets[hi].label)")
        }
        for l in 0..<3 where sets.count < 2 {
            let pts = extended(stock.layers[l].curve)
            let d0 = pts.map(\.density).min()!, d1 = pts.map(\.density).max()!
            let nd0 = max(0.02, d0 + pp.dminPerStop * push)
            let nd1 = max(nd0 + 0.5, d1 + pp.dmaxPerStop * push)
            let shift = 0.30103 * pp.speedPerStop * push + pp.layerSpeedPerStop[l] * push
            let raw = Spectral.monotoneCubic(pts, at: xs.map { k * $0 + shift + grey })
            dCurves.append(raw.map { nd0 + ($0 - d0) * (nd1 - nd0) / (d1 - d0) })
        }
        statusCurves = dCurves
        developmentLabel = setLabel
        var lut = [[Double]](repeating: [Double](repeating: 0, count: Self.lutSize), count: 3)
        var worst = 0.0
        // Solve from the low-density end so each solve warm-starts from its neighbour.
        let order: [Int] = negative ? Array(0..<Self.lutSize) : Array((0..<Self.lutSize).reversed())
        var a = [0.05, 0.05, 0.05]
        for i in order where !mono {
            let target = [dCurves[0][i], dCurves[1][i], dCurves[2][i]]
            let (sol, err) = Self.solveDyes(statusTarget: target, start: a, dyes: dyeCurves, base: baseD, status: status)
            a = sol
            worst = max(worst, err)
            for l in 0..<3 { lut[l][i] = sol[l] }
        }
        if mono {   // neutral silver: the published diffuse density *is* the image; flat "dyes" carry ⅓ each
            for l in 0..<3 { lut[l] = dCurves[l] }
        }
        self.lut = lut
        statusSolveError = worst
        let amin = (0..<3).map { lut[$0].min()! }, amax = (0..<3).map { lut[$0].max()! }
        aMin = amin
        aMax = amax

        // ---- Viewing light and observer
        let paper = negative ? (mono ? PaperLibrary.paper(stock.printPaper) : PaperLibrary.colorPaper(s.printMedium ?? stock.printPaper)) : nil
        paperName = paper?.name
        var pLo = -4.0, pHi = 1.0
        if let r = paper?.logExposureRange, r.count == 2 { pLo = r[0]; pHi = r[1] }
        paperLutMin = pLo
        paperLutMax = pHi
        let viewL: [Double]
        if let paper { viewL = Spectral.daylight(cct: paper.viewingCCT) }
        else { viewL = s.viewing == .lightbox ? Spectral.daylight(cct: 5003) : wl.map { Spectral.planck($0, 3200) } }
        var obs = (0..<n).map { i in Spectral.cmf(index: i).map { $0 * viewL[i] } }
        let ySum = obs.reduce(0) { $0 + $1[1] }
        obs = obs.map { $0.map { $0 / ySum } }
        observer = obs
        let white = (0..<3).map { c in obs.reduce(0) { $0 + $1[c] } }
        whiteXYZ = white
        let d65 = [0.95047, 1.0, 1.08883]
        let degree = negative ? 1.0 : s.viewing.adaptationDegree
        outMatrix = Spectral.xyzToSRGB * Spectral.adaptation(from: white, to: d65, degree: degree)
        flare = s.scanFlare / 100
        scanGain = [1, 1, 1]

        // ---- Print stage
        var pDyes = [[Double]](repeating: [Double](repeating: 0, count: n), count: 3)
        var pLut = [[Double]](repeating: [Double](repeating: 0, count: Self.lutSize), count: 3)
        var pWeights = [[Double]](repeating: [0, 0, 0], count: n)
        var printWhiteDyes = [0.0, 0, 0]
        if let paper, paper.monochrome, let grades = paper.gradeCurves {
            // Black-and-white paper: neutral silver. Curves for the chosen contrast grade are interpolated
            // between the published filter curves (00, 0, 1 … 5); the printer exposure is set so the
            // metered grey card prints at the aim density.
            pDyes = [[Double]](repeating: [Double](repeating: 1.0 / 3.0, count: n), count: 3)
            let pxs = (0..<Self.lutSize).map { pLo + (pHi - pLo) * Double($0) / Double(Self.lutSize - 1) }
            let gi = min(max(s.paperGrade + 1, 0), Double(grades.count - 1))
            let g0 = Int(gi.rounded(.down)), g1 = min(g0 + 1, grades.count - 1), gf = gi - Double(g0)
            let shiftX = -4.0      // published axis is relative log exposure (~1.5–4.5); only the shape matters
            let c0 = Spectral.monotoneCubic(grades[g0], at: pxs.map { $0 - shiftX })
            let c1 = Spectral.monotoneCubic(grades[g1], at: pxs.map { $0 - shiftX })
            let curve = zip(c0, c1).map { $0 * (1 - gf) + $1 * gf }
            for l in 0..<3 { pLut[l] = curve }
            let iGrey = Self.lutIndex(0)
            let aGrey = [lut[0][iGrey], lut[1][iGrey], lut[2][iGrey]]
            let tGrey = (0..<n).map { pow(10, -(baseD[$0] + aGrey[0] * dyeCurves[0][$0] + aGrey[1] * dyeCurves[1][$0] + aGrey[2] * dyeCurves[2][$0])) }
            let e = tGrey.reduce(0, +)
            let needLogH = Self.invert(curve, value: paper.greyAim, lo: pLo, hi: pHi)
            let gain = pow(10, needLogH) / e * pow(2, s.scanExposure)
            for k in 0..<n { pWeights[k] = [gain, gain, gain] }
        } else if let paper {
            pDyes = paper.layers.map { Spectral.resample($0.dyeDensity) }
            let statusA = [SpectralTables.statusA_R, SpectralTables.statusA_G, SpectralTables.statusA_B].map { r -> [Double] in
                let sum = r.reduce(0, +); return r.map { $0 / sum } }
            let pxs = (0..<Self.lutSize).map { pLo + (pHi - pLo) * Double($0) / Double(Self.lutSize - 1) }
            let pCurves = paper.layers.map { Spectral.monotoneCubic($0.curve, at: pxs) }
            var pa = [0.05, 0.05, 0.05]
            for i in 0..<Self.lutSize {
                let (sol, _) = Self.solveDyes(statusTarget: [pCurves[0][i], pCurves[1][i], pCurves[2][i]], start: pa,
                                              dyes: pDyes, base: [Double](repeating: 0, count: n), status: statusA)
                pa = sol
                for l in 0..<3 { pLut[l][i] = sol[l] }
            }
            // Printer lamp × paper sensitivity
            let lamp = wl.map { Spectral.planck($0, paper.printerCCT) }
            let pSens = paper.layers.map { Spectral.sensitivity(fromLog: $0.logSensitivity) }
            // Grey balance, as a lab does it: the metered grey card on the negative must print as a neutral
            // of the aim density. Solve the paper dye amounts for that neutral, invert each paper layer's
            // curve to the exposure it needs, and set each layer's printer gain to deliver it.
            let iGrey = Self.lutIndex(0)
            let aGrey = [lut[0][iGrey], lut[1][iGrey], lut[2][iGrey]]
            let tGrey = (0..<n).map { pow(10, -(baseD[$0] + aGrey[0] * dyeCurves[0][$0] + aGrey[1] * dyeCurves[1][$0] + aGrey[2] * dyeCurves[2][$0])) }
            let target = pow(10, -paper.greyAim)
            // Projected print film: the eye adapts to the projector light through the print's own D-min
            // (clear areas are never dye-free), so that is the white the grey is balanced to and adapted from.
            var adaptWhite = white
            if paper.isProjected {
                let aW = (0..<3).map { pLut[$0][0] }
                adaptWhite = Self.reflectanceXYZ(aW, dyes: pDyes, observer: obs)
                outMatrix = Spectral.xyzToSRGB * Spectral.adaptation(from: adaptWhite, to: d65, degree: 1)
                printWhiteDyes = aW
            }
            // LAD is a gross density (includes the D-min), so the grey's luminance is 10^-aim of the open gate.
            let neutral = Self.solveNeutral(targetY: paper.isProjected ? target / adaptWhite[1] : target, dyes: pDyes, observer: obs, white: adaptWhite)
            let warm = [1 - 0.10 * s.scanWarmth, 1 + 0.08 * s.scanTint, 1 + 0.10 * s.scanWarmth]
            for l in 0..<3 {
                let e = (0..<n).reduce(0.0) { $0 + tGrey[$1] * lamp[$1] * pSens[l][$1] }
                let needLogH = Self.invert(pLut[l], value: neutral[l], lo: pLo, hi: pHi)
                let gain = pow(10, needLogH) / e * pow(2, s.scanExposure) * warm[l]
                for k in 0..<n { pWeights[k][l] = lamp[k] * pSens[l][k] * gain }
            }
        }
        paperDyes = pDyes
        paperLut = pLut
        printWeights = pWeights

        // ---- Grain
        let grainPush = 1 + pp.grainPerStop * (push >= 0 ? push : push * 0.5)
        let a48 = Double.pi * 24 * 24
        let meanCrystal = stock.layers.map(\.crystalDiameter).reduce(0, +) / 3
        let corr = meanCrystal * 0.6
        grainSigmaPx = corr / pixelPitch
        let effArea = max(pixelPitch * pixelPitch, 4 * Double.pi * corr * corr)
        let selwyn = sqrt(a48 / effArea)
        if mono {
            // Silver negative: RMS granularity at net diffuse density 1.0; σ grows as √(net density) (Nutting).
            grainMode = 2
            let sg = stock.rmsGranularity / 1000 * grainPush * selwyn * s.grain
            grainAmp = [sg, sg, sg]
        } else if let per = stock.layerGranularity {
            // Published per-layer σ_D: roughly constant with exposure on negatives.
            grainMode = 1
            grainAmp = per.map { $0 * grainPush * selwyn * s.grain }
        } else {
            // RMS granularity is σ of *visual* diffuse density at D = 1.0 through a 48 µm aperture,
            // split across the layers by how much each dye contributes to visual density there.
            grainMode = 0
            let sigmaVis = stock.rmsGranularity / 1000 * grainPush * selwyn
            func visual(_ a: [Double]) -> Double { Self.visualDensity(a, dyes: dyeCurves, base: baseD, observer: obs) }
            var i1 = 0
            for i in 0..<Self.lutSize where visual([lut[0][i], lut[1][i], lut[2][i]]) >= 1.0 { i1 = i }
            let a1 = [lut[0][i1], lut[1][i1], lut[2][i1]]
            let grad = (0..<3).map { j -> Double in var ap = a1; ap[j] += 1e-3; return (visual(ap) - visual(a1)) / 1e-3 }
            let gw = stock.layers.map(\.grainWeight)
            let norm = sqrt((0..<3).reduce(0) { $0 + pow(grad[$1] * gw[$1], 2) })
            grainAmp = (0..<3).map { l in
                let f1 = min(0.95, max(0.05, (a1[l] - amin[l]) / (amax[l] - amin[l])))
                return sigmaVis * gw[l] / norm * s.grain / sqrt(f1 * (1 - f1))
            }
        }

        // ---- MTF and halation in pixels
        if let lm = stock.layerMTF {
            mtfSigma1Px = s.mtf ? lm.sigma1 / pixelPitch : 0
            mtfSigma2Px = s.mtf ? lm.sigma2 / pixelPitch : 0
            mtfWeight1 = lm.weight1
            adjacencyStrength = s.mtf ? lm.adjacencyStrength : [0, 0, 0]
            adjacencySigmaPx = lm.adjacencyRadius / pixelPitch
        } else {
            let m = stock.mtf
            mtfSigma1Px = s.mtf ? m.sigma1 / pixelPitch : 0
            mtfSigma2Px = s.mtf ? m.sigma2 / pixelPitch : 0
            mtfWeight1 = [m.weight1, m.weight1, m.weight1]
            adjacencyStrength = s.mtf ? [m.adjacencyStrength, m.adjacencyStrength, m.adjacencyStrength] : [0, 0, 0]
            adjacencySigmaPx = m.adjacencyRadius / pixelPitch
        }
        halationStrength = stock.halation.strength * s.halation
        halationSigmaPx = stock.halation.radiusMicrons / pixelPitch
        halationGreen = stock.halation.greenShare

        // ---- Microscope
        let radius = stock.layers.map { $0.crystalDiameter / 2 }
        let density = stock.layers.map(\.crystalsPerSquareMicron)
        let cell = radius.map { 4 * $0 }
        crystalRadius = radius
        crystalDensity = density
        crystalCell = cell
        crystalPerCell = (0..<3).map { density[$0] * cell[$0] * cell[$0] }
        crystalNorm = (0..<3).map { i in
            let sg = 0.6 * radius[i]
            return 1 / (density[i] * 2 * Double.pi * sg * sg * exp(0.18))
        }

        // ---- White point. Reversal: clear film (Dmin) is white, optional grey-card neutralisation.
        // Negative: the paper white (unexposed paper) is white; grey balance already happened in the printer.
        var g = [1.0, 1, 1]
        if !negative && s.autoBalance {
            let iGrey = Self.lutIndex(0)
            let greyRGB = rgb(forDyes: [lut[0][iGrey], lut[1][iGrey], lut[2][iGrey]], applyScan: false)
            let mean = greyRGB.reduce(0, +) / 3
            g = greyRGB.map { mean / max($0, 1e-6) }
        }
        let whiteRGB = negative ? outMatrix * Self.reflectanceXYZ(printWhiteDyes, dyes: pDyes, observer: obs)
                                : rgb(forDyes: amin, applyScan: false)
        let whiteY = (0..<3).reduce(0.0) { $0 + whiteRGB[$1] * g[$1] * [0.2126, 0.7152, 0.0722][$1] }
        if negative {
            scanGain = [1 / whiteY, 1 / whiteY, 1 / whiteY]
        } else {
            let warm = [1 + 0.12 * s.scanWarmth, 1 - 0.10 * s.scanTint, 1 - 0.12 * s.scanWarmth]
            scanGain = (0..<3).map { g[$0] / whiteY * pow(2, s.scanExposure) * warm[$0] }
        }
    }

    // MARK: Physics helpers

    static func transmittance(_ a: [Double], dyes: [[Double]], base: [Double], at k: Int) -> Double {
        pow(10, -(base[k] + a[0] * dyes[0][k] + a[1] * dyes[1][k] + a[2] * dyes[2][k]))
    }

    static func transmittanceXYZ(_ a: [Double], dyes: [[Double]], base: [Double], observer: [[Double]]) -> [Double] {
        var xyz = [0.0, 0, 0]
        for k in observer.indices {
            let t = transmittance(a, dyes: dyes, base: base, at: k)
            xyz[0] += observer[k][0] * t; xyz[1] += observer[k][1] * t; xyz[2] += observer[k][2] * t
        }
        return xyz
    }

    static func reflectanceXYZ(_ a: [Double], dyes: [[Double]], observer: [[Double]]) -> [Double] {
        transmittanceXYZ(a, dyes: dyes, base: [Double](repeating: 0, count: observer.count), observer: observer)
    }

    static func visualDensity(_ a: [Double], dyes: [[Double]], base: [Double], observer: [[Double]]) -> Double {
        -log10(max(transmittanceXYZ(a, dyes: dyes, base: base, observer: observer)[1], 1e-12))
    }

    static func statusDensity(_ a: [Double], dyes: [[Double]], base: [Double], status: [[Double]]) -> [Double] {
        (0..<3).map { c in
            var t = 0.0
            for k in status[c].indices { t += status[c][k] * transmittance(a, dyes: dyes, base: base, at: k) }
            return -log10(max(t, 1e-12))
        }
    }

    /// Newton solve: dye amounts whose status densities equal `statusTarget`.
    static func solveDyes(statusTarget: [Double], start: [Double], dyes: [[Double]], base: [Double], status: [[Double]]) -> ([Double], Double) {
        var a = start
        var r = zip(statusDensity(a, dyes: dyes, base: base, status: status), statusTarget).map { $0 - $1 }
        for _ in 0..<30 {
            if r.map(abs).max()! < 1e-6 { break }
            var J = [[Double]](repeating: [0, 0, 0], count: 3)
            for j in 0..<3 {
                var ap = a; ap[j] += 1e-4
                let rp = statusDensity(ap, dyes: dyes, base: base, status: status)
                for i in 0..<3 { J[i][j] = (rp[i] - statusTarget[i] - r[i]) / 1e-4 }
            }
            guard let inv = Mat3(J).safeInverse else { break }
            let step = inv * r
            a = (0..<3).map { max(0, a[$0] - step[$0]) }
            r = zip(statusDensity(a, dyes: dyes, base: base, status: status), statusTarget).map { $0 - $1 }
        }
        return (a, r.map(abs).max()!)
    }

    /// Paper dye amounts giving a neutral (chromaticity of the viewing white) with luminance `targetY`.
    static func solveNeutral(targetY: Double, dyes: [[Double]], observer: [[Double]], white: [Double]) -> [Double] {
        var a = [0.7, 0.7, 0.7]
        let goal = white.map { log10($0 * targetY) }
        for _ in 0..<40 {
            let f0 = reflectanceXYZ(a, dyes: dyes, observer: observer).map { log10(max($0, 1e-12)) }
            let r = zip(f0, goal).map { $0 - $1 }
            if r.map(abs).max()! < 1e-7 { break }
            var J = [[Double]](repeating: [0, 0, 0], count: 3)
            for j in 0..<3 {
                var ap = a; ap[j] += 1e-4
                let f1 = reflectanceXYZ(ap, dyes: dyes, observer: observer).map { log10(max($0, 1e-12)) }
                for i in 0..<3 { J[i][j] = (f1[i] - f0[i]) / 1e-4 }
            }
            guard let inv = Mat3(J).safeInverse else { break }
            let step = inv * r
            a = (0..<3).map { max(0, a[$0] - step[$0]) }
        }
        return a
    }

    /// Fourth-layer strength. Fuji's stated purpose for the layer is to give the red-sensitive layer the
    /// negative lobe of the eye's red colour-matching function, so α is chosen so the effective red
    /// sensitivity's negative/positive peak ratio equals that of the CIE 1931 r̄ (CIE RGB primaries).
    /// (A pure Luther-condition fit is unbounded here — it keeps improving as the lobe grows past twice the eye's.)
    static func cmfLobeStrength(weights w: [[Double]], fourth w4: [Double], light: [Double]) -> Double {
        let n = w.count
        let rbar = (0..<n).map { k -> Double in let c = Spectral.cmf(index: k); return 2.3647 * c[0] - 0.8966 * c[1] - 0.4681 * c[2] }
        let target = rbar.min()! / rbar.max()!
        func ratio(_ a: Double) -> Double {
            let red = (0..<n).map { (w[$0][0] - a * w4[$0]) / (1 - a) }
            return red.min()! / red.max()!
        }
        var lo = 0.0, hi = 0.95
        for _ in 0..<50 {
            let mid = (lo + hi) / 2
            if ratio(mid) > target { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    /// log H at which a monotone LUT reaches `value`.
    static func invert(_ table: [Double], value: Double, lo: Double, hi: Double) -> Double {
        let n = table.count
        for i in 1..<n where (table[i - 1] - value) * (table[i] - value) <= 0 && table[i] != table[i - 1] {
            let f = (value - table[i - 1]) / (table[i] - table[i - 1])
            return lo + (hi - lo) * (Double(i - 1) + f) / Double(n - 1)
        }
        return value > table.last! ? hi : lo
    }

    static func lutIndex(_ logE: Double) -> Int {
        let t = (logE - lutLogMin) / (lutLogMax - lutLogMin) * Double(lutSize - 1)
        return min(max(Int(t.rounded()), 0), lutSize - 1)
    }

    /// Status density of a stock's published base spectrum, before any reconciliation (for reports).
    public static func statusDensityRaw(stock: FilmStock) -> [Double] {
        let tables = stock.densitometry == .statusM
            ? [SpectralTables.statusM_R, SpectralTables.statusM_G, SpectralTables.statusM_B]
            : [SpectralTables.statusA_R, SpectralTables.statusA_G, SpectralTables.statusA_B]
        let status = tables.map { r -> [Double] in let sum = r.reduce(0, +); return r.map { $0 / sum } }
        let n = Spectral.wavelengths.count
        let base = stock.baseDensity.map { Spectral.resample($0, damping: 0.3) } ?? [Double](repeating: 0, count: n)
        return statusDensity([0, 0, 0], dyes: stock.layers.map { Spectral.resample($0.dyeDensity) }, base: base, status: status)
    }

    static func lookup(_ table: [Double], _ x: Double, lo: Double, hi: Double) -> Double {
        let n = table.count
        let t = min(max((x - lo) / (hi - lo), 0), 1) * Double(n - 1)
        let i0 = Int(t), i1 = min(i0 + 1, n - 1), f = t - Double(i0)
        return table[i0] * (1 - f) + table[i1] * f
    }

    // MARK: CPU reference model (mirrors the Metal shader; used for charts, reports and tests)

    /// `sceneRGB` is linear sRGB (may be out of gamut); the GPU path receives linear Rec.2020 directly.
    /// The spectrum is reconstructed, so the learned metamerism correction is applied.
    public func layerExposure(sceneRGB: [Double]) -> [Double] {
        let sp = SpectralUpsampler.shared.spectrum(srgb: sceneRGB)
        let raw = (0..<3).map { l in sp.indices.reduce(0.0) { $0 + sp[$1] * layerWeights[$1][l] } }
        let d = metamer.delta(logH: raw.map { log10(max($0, 1e-6)) })
        return (0..<3).map { max(raw[$0], 0) * pow(10, d[$0]) * layerGain[$0] }
    }

    public func layerExposure(spectrum: [Double]) -> [Double] {
        (0..<3).map { l in spectrum.indices.reduce(0.0) { $0 + spectrum[$1] * layerWeights[$1][l] } * layerGain[l] }
    }

    public func dyeAmounts(forLogExposure logE: [Double]) -> [Double] {
        let li = interlayer * logE
        return (0..<3).map { Self.lookup(lut[$0], li[$0], lo: Self.lutLogMin, hi: Self.lutLogMax) }
    }

    /// Paper dye amounts produced by printing a negative with dye amounts `a`.
    public func paperDyes(forNegativeDyes a: [Double]) -> [Double] {
        var h = [0.0, 0, 0]
        for k in observer.indices {
            let t = Self.transmittance(a, dyes: dyes, base: base, at: k)
            for l in 0..<3 { h[l] += t * printWeights[k][l] }
        }
        return (0..<3).map { Self.lookup(paperLut[$0], log10(max(h[$0], 1e-12)), lo: paperLutMin, hi: paperLutMax) }
    }

    /// Viewed XYZ (before scan gains) for film dye amounts `a`.
    public func xyz(forDyes a: [Double], applyFlare: Bool = true) -> [Double] {
        var xyz = isNegative ? Self.reflectanceXYZ(paperDyes(forNegativeDyes: a), dyes: paperDyes, observer: observer)
                             : Self.transmittanceXYZ(a, dyes: dyes, base: base, observer: observer)
        if applyFlare { for c in 0..<3 { xyz[c] += whiteXYZ[c] * flare } }
        return xyz
    }

    public func rgb(forDyes a: [Double], applyScan: Bool = true) -> [Double] {
        let rgb = outMatrix * xyz(forDyes: a, applyFlare: applyScan)
        return applyScan ? (0..<3).map { rgb[$0] * scanGain[$0] } : rgb
    }

    public func develop(layerExposure h: [Double]) -> [Double] {
        rgb(forDyes: dyeAmounts(forLogExposure: h.map { log10(max($0, 1e-6)) }))
    }

    public func develop(sceneRGB: [Double]) -> [Double] {
        develop(layerExposure: layerExposure(sceneRGB: sceneRGB))
    }

    public func visualDensity(dyes a: [Double]) -> Double {
        Self.visualDensity(a, dyes: dyes, base: base, observer: observer)
    }
    public func statusDensity(dyes a: [Double]) -> [Double] {
        Self.statusDensity(a, dyes: dyes, base: base, status: statusResponse)
    }

    public var crystalsPerFrame: Double {
        let f = settings.format.frameMM
        return crystalDensity.reduce(0, +) * f.long * 1000 * f.short * 1000
    }
}
