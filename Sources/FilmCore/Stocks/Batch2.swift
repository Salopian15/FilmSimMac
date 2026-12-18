import Foundation

// Second batch of stocks (data in SheetsData2.swift, extracted by scripts/data/gen_batch2.py & build_bw.py).
//
// PUBLISHED: characteristic curves (incl. Portra 800's measured EI 1600/3200 curves and the B&W
//   development series), spectral sensitivities (incl. Fuji's fourth layer), dye spectra (reversal),
//   D-min spectra, MTF (per layer where published), granularity, reciprocity tables.
// DERIVED: negative dye shapes (VISION3 500T fitted to each film's published neutral), VISION3 500T base
//   density (Portra 800's D-min shape scaled to 500T's published Status M D-min), B&W push stops (ISO
//   speed of each published development curve), fourth-layer strength (CIE r̄ negative lobe).
// ESTIMATED: interimage, halation (incl. the rem-jet-removed 500T), crystal geometry, HP5 Plus grain and MTF.

let flatSilver = [DataPoint(380, 1.0 / 3.0), DataPoint(730, 1.0 / 3.0)]

private func reversal2(id: String, name: String, short: String, era: String, notes: String, source: String,
                       colors: (String, String, String), curves: [[CurvePoint]], sens: [[DataPoint]], dyes: [[DataPoint]],
                       rms: Double, mtf: MTFModel, mtfData: [DataPoint], layerMTF: LayerMTF?) -> FilmStock {
    var s = reversalStock(id: id, name: name, short: short, maker: "Kodak", iso: 100, process: "E-6", era: era, notes: notes,
                          source: source, colors: colors, curves: curves, sens: sens, dyes: dyes, rms: rms, mtf: mtf, mtfData: mtfData,
                          reciprocity: ReciprocitySpec(points: [.init(10, [0, 0, 0])], note: "Kodak: no correction from 1/10,000 to 10 s."),
                          push: e6Push(min: 0, max: 2, note: "Kodak: push 1–2 stops possible (response magnitudes estimated)."))
    s.layerMTF = layerMTF
    s.dyeNeutralCCT = 5000
    return s
}

/// Negative helper with explicit per-layer granularity and print on ENDURA Premier.
func colorNegative(id: String, name: String, short: String, maker: String, iso: Int, process: String, era: String,
                           notes: String, source: String, colors: (String, String, String),
                           curves: [[CurvePoint]], sens: [[DataPoint]], dyes: [[DataPoint]], dmin: [DataPoint],
                           greyLogH: Double?, rms: [Double], mtf: MTFModel, mtfData: [DataPoint],
                           reciprocity: ReciprocitySpec, push: PushPullSpec, balancedCCT: Double = 5500) -> FilmStock {
    let c = crystalLayers(rms: 10 * rms[1] / 0.0063 * 0.6)
    let layers = (0..<3).map { i in
        EmulsionLayer(logSensitivity: sens[i], dyeDensity: dyes[i], curve: curves[i],
                      crystalDiameter: c.diameter[i], crystalsPerSquareMicron: c.perUM2[i], grainWeight: 1)
    }
    var s = FilmStock(id: id, name: name, shortName: short, manufacturer: maker, iso: iso, process: .negative,
                      processName: process, era: era, notes: notes, source: source,
                      appearance: StockAppearance(primary: colors.0, secondary: colors.1, ink: colors.2),
                      layers: layers, densitometry: .statusM, interlayer: e6Interimage, rmsGranularity: 0,
                      mtf: mtf, mtfData: mtfData, halation: defaultHalation, reciprocity: reciprocity,
                      pushPull: push, balancedCCT: balancedCCT)
    s.baseDensity = dmin
    s.layerGranularity = rms
    s.printPaper = PaperStock.enduraPremier.id
    s.publishedGreyLogH = greyLogH
    return s
}

let noNegPush = PushPullSpec(speedPerStop: 0.7, contrastPerStop: 0.08, dmaxPerStop: 0.10, dminPerStop: 0.03,
                                     grainPerStop: 0.25, layerSpeedPerStop: [0, 0, 0], minStops: 0, maxStops: 1,
                                     note: "Push response is an estimate.")
/// Fuji publishes RMS 4 (48 µm, D = 1.0 above D-min) for its 400-speed negatives; split across layers
/// with VISION3 250D's published per-layer proportions.
private let fuji400RMS = [0.004 * 0.78, 0.004, 0.004 * 1.75]

/// ISO 6 speed of a B&W curve: S = 0.8 / H at a density 0.1 above base + fog.
func isoSpeed(_ c: [CurvePoint]) -> Double {
    let p = c.sorted { $0.logE < $1.logE }
    let fog = p.first!.density
    for (a, b) in zip(p, p.dropFirst()) where a.density <= fog + 0.1 && b.density >= fog + 0.1 {
        return 0.8 / pow(10, a.logE + (fog + 0.1 - a.density) / (b.density - a.density) * (b.logE - a.logE))
    }
    return 0
}

func blackAndWhite(id: String, name: String, short: String, maker: String, iso: Int, era: String, notes: String,
                           source: String, colors: (String, String, String), sens: [DataPoint],
                           developments: [(label: String, curve: [CurvePoint])], rms: Double, mtf: MTFModel,
                           mtfData: [DataPoint], reciprocity: ReciprocitySpec) -> FilmStock {
    // Push stops come from each published development's own ISO speed.
    let sets = developments.map { PushSet(stops: log2(isoSpeed($0.curve) / Double(iso)), label: $0.label, curves: [$0.curve, $0.curve, $0.curve]) }
    let nominal = sets.min { abs($0.stops) < abs($1.stops) }!
    let c = crystalLayers(rms: rms / 1.7)
    let layer = { (i: Int) in EmulsionLayer(logSensitivity: sens, dyeDensity: flatSilver, curve: nominal.curves[0],
                                            crystalDiameter: c.diameter[i] * 1.4, crystalsPerSquareMicron: c.perUM2[i] / 2, grainWeight: 1) }
    let lo = sets.map(\.stops).min()!, hi = sets.map(\.stops).max()!
    var s = FilmStock(id: id, name: name, shortName: short, manufacturer: maker, iso: iso, process: .blackAndWhite,
                      processName: "B&W", era: era, notes: notes, source: source,
                      appearance: StockAppearance(primary: colors.0, secondary: colors.1, ink: colors.2),
                      layers: [layer(0), layer(1), layer(2)], densitometry: .statusA,
                      interlayer: [[1, 0, 0], [0, 1, 0], [0, 0, 1]], rmsGranularity: rms,
                      mtf: mtf, mtfData: mtfData, halation: HalationSpec(strength: 0.01, radiusMicrons: 90, greenShare: 1),
                      reciprocity: reciprocity,
                      pushPull: PushPullSpec(speedPerStop: 1, contrastPerStop: 0, dmaxPerStop: 0, dminPerStop: 0, grainPerStop: 0.15,
                                             layerSpeedPerStop: [0, 0, 0], minStops: sets.count > 1 ? lo : 0, maxStops: sets.count > 1 ? hi : 0,
                                             note: sets.count > 1 ? "Push/pull from the published development series (\(sets.map(\.label).joined(separator: ", "))); speed from each curve's ISO speed." : "Only one development published."),
                      balancedCCT: 5500)
    if sets.count > 1 { s.pushSets = sets }
    s.printPaper = PaperStock.multigradeIV.id
    return s
}

extension FilmStock {
    public static let ektachromeE100VS: FilmStock = {
        typealias D = Sheets2.e100vs
        return reversal2(id: "kodak.ektachromeE100VS", name: "Ektachrome E100VS", short: "E100VS", era: "1999–2012",
                         notes: "Kodak's 'Vivid Saturation' slide film: Ektachrome's answer to Velvia, with punchy colour and RMS 11 grain.",
                         source: "Kodak E-163 (vector). Estimated: interimage, halation, crystal geometry.",
                         colors: ("#E4002B", "#F2C94C", "#FFFFFF"),
                         curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
                         dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], rms: 11, mtf: D.mtf, mtfData: D.mtfData, layerMTF: D.mtfLayers)
    }()

    public static let ektachromeE100G: FilmStock = {
        typealias D = Sheets2.e100g
        return reversal2(id: "kodak.ektachromeE100G", name: "Ektachrome E100G", short: "E100G", era: "2003–2012",
                         notes: "Ektachrome's neutral, fine-grained (RMS 8) professional slide film — the direct ancestor of the 2018 E100.",
                         source: "Kodak E-4024 (vector). MTF not extracted — E100's per-layer MTF is used (estimate).",
                         colors: ("#F2C94C", "#2E5E3B", "#1D1D1D"),
                         curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
                         dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], rms: 8,
                         mtf: Sheets.e100.mtf, mtfData: Sheets.e100.mtfData, layerMTF: Sheets.e100_mtfLayers)
    }()

    public static let portra800: FilmStock = {
        typealias D = Sheets2.portra800
        var s = colorNegative(
            id: "kodak.portra800", name: "Portra 800", short: "PORTRA 800", maker: "Kodak", iso: 800, process: "C-41", era: "2006–",
            notes: "Kodak's fastest professional negative. Kodak publishes its measured curves at EI 1600 and 3200, so push here is data, not an estimate.",
            source: "Kodak E-4040 (2016, vector). Dye shapes: \(D.dyeBasis) fitted to the published neutral. Grain: PGI 48 (4×6).",
            colors: ("#E8DCC8", "#7A1F2B", "#2F2A26"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], dmin: D.dmin, greyLogH: -1.74,
            rms: [0.0049, 0.0063, 0.0110].map { $0 * pow(2, (48 + 22 - 50) / 26) }, mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(1, [0, 0, 0])], note: "Kodak: no correction from 1/10,000 to 1 s; longer — test."),
            push: PushPullSpec(speedPerStop: 1, contrastPerStop: 0, dmaxPerStop: 0, dminPerStop: 0, grainPerStop: 0.25,
                               layerSpeedPerStop: [0, 0, 0], minStops: 0, maxStops: 2,
                               note: "Push curves are Kodak's published EI 1600 and EI 3200 curves (grain increase estimated)."))
        s.pushSets = [PushSet(stops: 0, label: "EI 800", curves: [D.curveR, D.curveG, D.curveB]),
                      PushSet(stops: 1, label: "EI 1600", curves: [D.push1R, D.push1G, D.push1B]),
                      PushSet(stops: 2, label: "EI 3200", curves: [D.push2R, D.push2G, D.push2B])]
        s.layerMTF = D.mtfLayers
        s.layerMTFData = [D.mtfR, D.mtfG, D.mtfB]
        return s
    }()

    public static let pro400h: FilmStock = {
        typealias D = Sheets2.pro400h
        var s = colorNegative(
            id: "fuji.pro400h", name: "Pro 400H", short: "PRO 400H", maker: "Fujifilm", iso: 400, process: "C-41", era: "2004–2021",
            notes: "Fuji's wedding favourite: soft pastel colour and clean greens, with Fuji's fourth colour layer for natural rendering under mixed light.",
            source: "Fujifilm AF3-176E (vector), RMS 4. Dye shapes: \(D.dyeBasis) fitted to the published neutral. 4th-layer strength set by the CIE r̄ negative lobe.",
            colors: ("#7FB069", "#2E5E3B", "#FFFFFF"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], dmin: D.dmin, greyLogH: nil,
            rms: fuji400RMS, mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(1, [0, 0, 0]), .init(4, [0.15, 0.15, 0.15]), .init(16, [0.30, 0.30, 0.30])],
                                         note: "Fuji: none to 1 s; 4 s +½ stop; 16 s +1 stop."),
            push: noNegPush)
        s.fourthLayer = FourthLayer(logSensitivity: D.logSens_fourth, strength: nil)
        return s
    }()

    public static let superia400: FilmStock = {
        typealias D = Sheets2.superia400
        var s = colorNegative(
            id: "fuji.superia400", name: "Superia X-TRA 400", short: "SUPERIA 400", maker: "Fujifilm", iso: 400, process: "C-41", era: "1998–",
            notes: "Fuji's everyday 400: cool greens and punchy colour, with the fourth (cyan-sensitive) layer.",
            source: "Fujifilm AF3-151E (vector), RMS 4. Dye shapes: \(D.dyeBasis) fitted to the published neutral. 4th-layer strength set by the CIE r̄ negative lobe.",
            colors: ("#0B8E4E", "#E6007E", "#FFFFFF"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], dmin: D.dmin, greyLogH: nil,
            rms: fuji400RMS, mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(2, [0, 0, 0]), .init(4, [0.10, 0.10, 0.10]), .init(16, [0.20, 0.20, 0.20]), .init(64, [0.30, 0.30, 0.30])],
                                         note: "Fuji: none to 2 s; 4 s +⅓; 16 s +⅔; 64 s +1 stop."),
            push: noNegPush)
        s.fourthLayer = FourthLayer(logSensitivity: D.logSens_fourth, strength: nil)
        return s
    }()

    private static func vision3_500t(remjet: Bool) -> FilmStock {
        typealias D = Sheets2.vision3_500t
        var s = colorNegative(
            id: remjet ? "kodak.vision3_500t" : "kodak.vision3_500t_noremjet",
            name: remjet ? "VISION3 500T" : "500T, rem-jet removed", short: "5219", maker: "Kodak", iso: 500, process: "ECN-2",
            era: "2007–",
            notes: remjet ? "Kodak's tungsten-balanced cinema negative: huge latitude, clean shadows. Shot in daylight without an 85 filter it goes blue, as the real film does."
                          : "VISION3 500T with its carbon anti-halation backing removed (the film CineStill sells as 800T): bright highlights bloom with red halation.",
            source: "Kodak VISION3 500T 5219 (2022): curves in camera stops, sensitivities, individual dyes, per-layer MTF and granularity. Base density derived; halation " + (remjet ? "estimated." : "a physical estimate (back-surface reflection with no rem-jet)."),
            colors: remjet ? ("#F5C518", "#1D1D1D", "#1D1D1D") : ("#1D1D1D", "#D7263D", "#F5C518"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], dmin: D.dmin, greyLogH: 0,
            rms: [0.0065 * 0.78, 0.0065, 0.0155], mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(1, [0, 0, 0])], note: "Kodak: no correction from 1/1000 to 1 s."),
            push: noNegPush, balancedCCT: 3200)
        s.layerMTF = D.mtfLayers
        s.layerMTFData = [D.mtfR, D.mtfG, D.mtfB]
        // With rem-jet the carbon backing absorbs almost everything reaching the base. Without it, light
        // scattered past the critical angle (~42° for n ≈ 1.48, i.e. ~54% of diffuse light) is totally
        // reflected at the back of the ~125 µm base and returns 2·t·tanθ ≳ 225 µm away.
        s.halation = remjet ? HalationSpec(strength: 0.002, radiusMicrons: 150, greenShare: 0.25)
                            : HalationSpec(strength: 0.09, radiusMicrons: 200, greenShare: 0.3)
        // Cinema negatives are made to be printed on release print film; the rem-jet-removed version is used as a stills film.
        if remjet { s.printPaper = PaperStock.vision2383.id }
        return s
    }
    public static let vision3_500T = vision3_500t(remjet: true)
    public static let vision3_500T_noRemjet = vision3_500t(remjet: false)

    public static let trix400: FilmStock = {
        typealias D = Sheets2.trix400
        return blackAndWhite(
            id: "kodak.trix400", name: "Tri-X 400", short: "400TX", maker: "Kodak", iso: 400, era: "1954–",
            notes: "The photojournalist's film: cubic-grain, gritty and forgiving. Developed in D-76; push/pull follows Kodak's published development times.",
            source: "Kodak F-4017 (2016, vector): D-76 6/8/10/12 min curves, spectral sensitivity, MTF, RMS 17, reciprocity. Printed on Ilford Multigrade IV RC.",
            colors: ("#F5C518", "#1D1D1D", "#1D1D1D"), sens: D.logSens,
            developments: [("D-76 6 min", D.dev6), ("D-76 8 min", D.dev8), ("D-76 10 min", D.dev10), ("D-76 12 min", D.dev12)],
            rms: 17, mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(0.1, [0, 0, 0]), .init(1, [0.301, 0.301, 0.301]), .init(10, [0.602, 0.602, 0.602]), .init(100, [0.903, 0.903, 0.903])],
                                         note: "Kodak: none to 1/10 s; 1 s +1 stop; 10 s +2; 100 s +3."))
    }()

    public static let tmax400: FilmStock = {
        typealias D = Sheets2.tmax400
        return blackAndWhite(
            id: "kodak.tmax400", name: "T-Max 400", short: "TMY", maker: "Kodak", iso: 400, era: "1986–",
            notes: "Kodak's tabular-grain 400: much finer grain (RMS 10) and higher sharpness than Tri-X, with a straighter curve.",
            source: "Kodak F-4043 (2016, vector): D-76 6/8/11 min curves, spectral sensitivity, MTF, RMS 10, reciprocity. Printed on Ilford Multigrade IV RC.",
            colors: ("#1D1D1D", "#F5C518", "#F5C518"), sens: D.logSens,
            developments: [("D-76 6 min", D.dev6), ("D-76 8 min", D.dev8), ("D-76 11 min", D.dev11)],
            rms: 10, mtf: D.mtf, mtfData: D.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(1, [0, 0, 0]), .init(10, [0.1, 0.1, 0.1]), .init(100, [0.45, 0.45, 0.45])],
                                         note: "Kodak: none to 1 s; 10 s +⅓ stop; 100 s +1½."))
    }()

    public static let hp5plus: FilmStock = {
        typealias D = Sheets2.hp5
        // Ilford publishes a relative log-exposure axis; place it so the curve's ISO speed is the box speed.
        let rel = D.curve
        let shift = log10(isoSpeed(rel) / 400)
        let curve = rel.map { CurvePoint($0.logE + shift, $0.density) }
        var s = blackAndWhite(
            id: "ilford.hp5plus", name: "HP5 Plus", short: "HP5+", maker: "Ilford", iso: 400, era: "1989–",
            notes: "Ilford's classic 400: soft, wide-latitude cubic grain. Ilford publishes one curve and the sensitivity only — grain and sharpness are estimated from Tri-X.",
            source: "Ilford HP5 Plus (2018, scanned graphs): Ilfotec HC curve, spectral sensitivity (tungsten spectrogram with the 2850 K lamp divided out), reciprocity formula. Estimated: grain (Tri-X's RMS 17), MTF (Tri-X).",
            colors: ("#FFFFFF", "#1D1D1D", "#1D1D1D"), sens: Sheets3.hp5.logSens,
            developments: [("Ilfotec HC 1+31, 6½ min", curve)], rms: 17, mtf: Sheets2.trix400.mtf, mtfData: Sheets2.trix400.mtfData,
            reciprocity: ReciprocitySpec(points: [.init(1, [0, 0, 0]), .init(10, [0.31, 0.31, 0.31]), .init(100, [0.62, 0.62, 0.62])],
                                         note: "Ilford: adjusted time = metered time^1.31 beyond ½ s."))
        s.rmsGranularity = 17
        return s
    }()
}

extension PaperStock {
    public static let multigradeIV: PaperStock = {
        typealias D = Sheets2.multigrade
        let dummy = EmulsionLayer(logSensitivity: [DataPoint(380, 0), DataPoint(730, 0)], dyeDensity: flatSilver,
                                  curve: D.grade_2, crystalDiameter: 0.3, crystalsPerSquareMicron: 10, grainWeight: 1)
        var p = PaperStock(id: "ilford.multigradeIV", name: "Multigrade IV RC",
                           source: "Ilford Multigrade IV RC (2001, vector): characteristic curves for filters 00–5.",
                           layers: [dummy, dummy, dummy], printerCCT: 3200, viewingCCT: 5003, greyAim: 0.75)
        p.monochrome = true
        p.gradeCurves = [D.grade_00, D.grade_0, D.grade_1, D.grade_2, D.grade_3, D.grade_4, D.grade_5]
        return p
    }()
}
