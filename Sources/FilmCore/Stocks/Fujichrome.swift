import Foundation

// Fujichrome (E-6) reversal films and Kodak Ektachrome E100.
//
// PUBLISHED, from each data sheet (curves extracted from the PDF — see SheetsData.swift):
//   Status A characteristic curves, spectral sensitivities, spectral dye densities, MTF,
//   RMS granularity, reciprocity table, push/pull range.
// ESTIMATED (not published): interimage effects, halation, crystal geometry, push response
//   magnitudes. These use the same neutral values for every stock, so differences between stocks
//   come only from published data.

let e6Interimage: [[Double]] = [
    [1.10, -0.06, -0.04],
    [-0.05, 1.10, -0.05],
    [-0.03, -0.07, 1.10],
]
let defaultHalation = HalationSpec(strength: 0.018, radiusMicrons: 90, greenShare: 0.25)

func e6Push(min: Double, max: Double, note: String) -> PushPullSpec {
    PushPullSpec(speedPerStop: 0.85, contrastPerStop: 0.10, dmaxPerStop: -0.15, dminPerStop: 0.02,
                 grainPerStop: 0.20, layerSpeedPerStop: [0, 0, 0], minStops: min, maxStops: max, note: note)
}

/// Crystal geometry (microscope only) scaled from granularity: finer grain → smaller, more numerous crystals.
func crystalLayers(rms: Double) -> (diameter: [Double], perUM2: [Double]) {
    let s = rms / 10
    return ([0.8 * s, 0.75 * s, 0.9 * s], [4.5 / (s * s), 5.0 / (s * s), 3.5 / (s * s)])
}

func reversalStock(id: String, name: String, short: String, maker: String, iso: Int, process: String, era: String,
                   notes: String, source: String, colors: (String, String, String),
                   curves: [[CurvePoint]], sens: [[DataPoint]], dyes: [[DataPoint]],
                   rms: Double, mtf: MTFModel, mtfData: [DataPoint], reciprocity: ReciprocitySpec,
                   push: PushPullSpec) -> FilmStock {
    let c = crystalLayers(rms: rms)
    let layers = (0..<3).map { i in
        EmulsionLayer(logSensitivity: sens[i], dyeDensity: dyes[i], curve: curves[i],
                      crystalDiameter: c.diameter[i], crystalsPerSquareMicron: c.perUM2[i], grainWeight: i == 2 ? 1.1 : 1.0)
    }
    return FilmStock(id: id, name: name, shortName: short, manufacturer: maker, iso: iso, process: .reversal,
                     processName: process, era: era, notes: notes, source: source,
                     appearance: StockAppearance(primary: colors.0, secondary: colors.1, ink: colors.2),
                     layers: layers, densitometry: .statusA, interlayer: e6Interimage, rmsGranularity: rms,
                     mtf: mtf, mtfData: mtfData, halation: defaultHalation, reciprocity: reciprocity,
                     pushPull: push, balancedCCT: 5500)
}

extension FilmStock {
    public static let velvia50: FilmStock = {
        typealias D = Sheets.velvia50
        return reversalStock(
            id: "fuji.velvia50", name: "Velvia 50", short: "RVP 50", maker: "Fujifilm", iso: 50, process: "E-6", era: "1990–",
            notes: "Fuji's landscape slide film: the highest Dmax and steepest mid-tones of any E-6 film here, with very deep greens and blues.",
            source: "Fujifilm data sheet AF3-0221E2 (scanned graphs, traced). Estimated: interimage, halation, crystal geometry.",
            colors: ("#1E7F4F", "#D7263D", "#FFFFFF"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], rms: 9, mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(1, [0, 0, 0]), .init(4, [0.10, 0.05, 0.10]), .init(8, [0.15, 0.075, 0.15]),
                                                  .init(16, [0.20, 0.10, 0.20]), .init(32, [0.30, 0.175, 0.30])],
                                         note: "Fuji: none to 1 s; 4 s +⅓ 5M; 8 s +½ 7.5M; 16 s +⅔ 10M; 32 s +1 12.5M; 64 s not recommended."),
            push: e6Push(min: 0, max: 1, note: "Push response is an estimate."))
    }()

    public static let velvia100: FilmStock = {
        typealias D = Sheets.velvia100
        return reversalStock(
            id: "fuji.velvia100", name: "Velvia 100", short: "RVP 100", maker: "Fujifilm", iso: 100, process: "E-6", era: "2003–",
            notes: "A stop faster than Velvia 50 with similar saturation, finer grain (RMS 8) and much better long-exposure behaviour.",
            source: "Fujifilm data sheet AF3-202E (vector graphs). Estimated: interimage, halation, crystal geometry.",
            colors: ("#1E7F4F", "#0B3D2E", "#FFFFFF"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], rms: 8, mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(60, [0, 0, 0]), .init(120, [0.10, 0.075, 0.10]),
                                                  .init(240, [0.15, 0.125, 0.15]), .init(480, [0.20, 0.175, 0.20])],
                                         note: "Fuji: none to 1 min; 2 min +⅓ 2.5M; 4 min +½ 2.5M; 8 min +⅔ 2.5M."),
            push: e6Push(min: -0.5, max: 1, note: "Fuji: push/pull −½ to +1 stop with minimal shift (magnitudes estimated)."))
    }()

    public static let provia100f: FilmStock = {
        typealias D = Sheets.provia100f
        return reversalStock(
            id: "fuji.provia100f", name: "Provia 100F", short: "RDP III", maker: "Fujifilm", iso: 100, process: "E-6", era: "2000–",
            notes: "Fuji's neutral, all-round slide film: moderate saturation, accurate colour, RMS 8 grain and almost no reciprocity failure.",
            source: "Fujifilm data sheet AF3-036E (scanned colour graphs, traced per stencil layer). Estimated: interimage, halation, crystal geometry.",
            colors: ("#2B4C9B", "#E8E8E8", "#FFFFFF"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], rms: 8, mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(128, [0, 0, 0])], note: "Fuji: no correction from 1/4000 to 128 s."),
            push: e6Push(min: -0.5, max: 2, note: "Fuji: push/pull −½ to +2 stops (magnitudes estimated)."))
    }()

    public static let astia100f: FilmStock = {
        typealias D = Sheets.astia100f
        return reversalStock(
            id: "fuji.astia100f", name: "Astia 100F", short: "RAP 100F", maker: "Fujifilm", iso: 100, process: "E-6", era: "2003–2011",
            notes: "Fuji's portrait slide film: softer contrast and gentle skin tones, with the finest grain of the Fujichromes (RMS 7).",
            source: "Fujifilm data sheet AF3-149E (vector graphs). Estimated: interimage, halation, crystal geometry.",
            colors: ("#C9A227", "#6B4E9B", "#FFFFFF"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], rms: 7, mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(60, [0, 0, 0]), .init(120, [0.05, 0.05, 0.10]),
                                                  .init(240, [0.10, 0.10, 0.15]), .init(480, [0.15, 0.15, 0.20])],
                                         note: "Fuji: none to 1 min; 2 min +⅓ 5B; 4 min +½ 5B; 8 min +⅔ 5B."),
            push: e6Push(min: -0.5, max: 2, note: "Fuji: push/pull −½ to +2 stops (magnitudes estimated)."))
    }()

    public static let ektachromeE100: FilmStock = {
        typealias D = Sheets.e100
        var s = reversalStock(
            id: "kodak.ektachromeE100", name: "Ektachrome E100", short: "E100", maker: "Kodak", iso: 100, process: "E-6", era: "2018–",
            notes: "The revived Ektachrome: clean, slightly cool neutrals, moderate saturation and very fine grain (RMS 8).",
            source: "Kodak Alaris E-4000 (2018, vector graphs). Estimated: interimage, halation, crystal geometry.",
            colors: ("#F2C94C", "#1D1D1D", "#1D1D1D"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], rms: 8, mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(10, [0, 0, 0])], note: "Kodak: no correction from 1/10,000 to 10 s."),
            push: e6Push(min: 0, max: 2, note: "Kodak: push 1 (EI 200) recommended, up to 2 possible (magnitudes estimated)."))
        s.dyeNeutralCCT = 5000
        s.layerMTF = Sheets.e100_mtfLayers
        s.layerMTFData = [Sheets.e100_mtfR, Sheets.e100_mtfG, Sheets.e100_mtfB]
        return s
    }()
}
