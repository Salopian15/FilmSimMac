import Foundation

// Kodak colour negative films (C-41), printed on KODAK PROFESSIONAL ENDURA Premier paper.
//
// PUBLISHED, from each data sheet (SheetsData.swift):
//   Status M characteristic curves and "Log H Ref" (grey-card exposure), spectral sensitivities,
//   minimum-density (base + mask) and midscale-neutral spectra, MTF, reciprocity range, Print Grain Index.
// DERIVED:
//   Individual dye spectra. Kodak's still-film sheets publish only the neutral, so the cyan, magenta and
//   yellow shapes come from KODAK VISION3 500T (5219), shifted in wavelength and fitted to each film's
//   own published neutral (fit error is reported in the app and by `filmsim-cli report`).
//   Granularity: Kodak publishes Print Grain Index for these films, not RMS. Relative grain between
//   stocks follows their PGI (≈26 PGI per doubling of print magnification, from Kodak's own tables);
//   the absolute level is anchored to VISION3 250D's published per-layer RMS for Portra 160.
// ESTIMATED: interimage, halation, push response, crystal geometry.

/// VISION3 250D per-layer RMS granularity at mid-scale (σ_D, 48 µm), read from its data sheet.
private let vision3_250dRMS = [0.0049, 0.0063, 0.0110]
private func scaledRMS(_ k: Double) -> [Double] { vision3_250dRMS.map { $0 * k } }
/// σ ratio from a PGI difference at the same magnification.
private func pgiRatio(_ dPGI: Double) -> Double { pow(2, dPGI / 26) }

private func negativePush(max: Double, note: String) -> PushPullSpec {
    PushPullSpec(speedPerStop: 0.7, contrastPerStop: 0.08, dmaxPerStop: 0.10, dminPerStop: 0.03,
                 grainPerStop: 0.25, layerSpeedPerStop: [0, 0, 0], minStops: 0, maxStops: max, note: note)
}

private func negativeStock(id: String, name: String, short: String, iso: Int, era: String, notes: String, source: String,
                           colors: (String, String, String),
                           curves: [[CurvePoint]], sens: [[DataPoint]], dyes: [[DataPoint]], dmin: [DataPoint],
                           logHRef: Double, rms: [Double], mtf: MTFModel, mtfData: [DataPoint], push: PushPullSpec) -> FilmStock {
    let c = crystalLayers(rms: 10 * rms[1] / 0.0063 * 0.6)
    let layers = (0..<3).map { i in
        EmulsionLayer(logSensitivity: sens[i], dyeDensity: dyes[i], curve: curves[i],
                      crystalDiameter: c.diameter[i], crystalsPerSquareMicron: c.perUM2[i], grainWeight: 1)
    }
    var s = FilmStock(id: id, name: name, shortName: short, manufacturer: "Kodak", iso: iso, process: .negative,
                      processName: "C-41", era: era, notes: notes, source: source,
                      appearance: StockAppearance(primary: colors.0, secondary: colors.1, ink: colors.2),
                      layers: layers, densitometry: .statusM, interlayer: e6Interimage, rmsGranularity: 0,
                      mtf: mtf, mtfData: mtfData, halation: defaultHalation,
                      reciprocity: ReciprocitySpec(points: [.init(1, [0, 0, 0])], note: "Kodak: no correction from 1/10,000 to 1 s; longer — test."),
                      pushPull: push, balancedCCT: 5500)
    s.baseDensity = dmin
    s.layerGranularity = rms
    s.printPaper = PaperStock.enduraPremier.id
    s.publishedGreyLogH = logHRef
    return s
}

extension FilmStock {
    public static let portra160: FilmStock = {
        typealias D = Sheets.portra160
        var s = negativeStock(
            id: "kodak.portra160", name: "Portra 160", short: "PORTRA 160", iso: 160, era: "2010–",
            notes: "Kodak's low-contrast portrait negative: smooth skin, soft neutral colour and huge exposure latitude. Printed on ENDURA Premier.",
            source: "Kodak E-4051 (2016, vector). Dye shapes: VISION3 500T fitted to the published neutral. Grain: PGI 28 (4×6), anchored to VISION3 250D.",
            colors: ("#E8DCC8", "#2F2A26", "#2F2A26"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], dmin: D.dmin, logHRef: -1.051,
            rms: scaledRMS(1.0), mtf: D.mtf, mtfData: D.mtfData,
            push: negativePush(max: 1, note: "Push response is an estimate."))
        s.layerMTF = Sheets.portra160_mtfLayers
        s.layerMTFData = [Sheets.portra160_mtfR, Sheets.portra160_mtfG, Sheets.portra160_mtfB]
        return s
    }()

    public static let portra400: FilmStock = {
        typealias D = Sheets.portra400
        var s = negativeStock(
            id: "kodak.portra400", name: "Portra 400", short: "PORTRA 400", iso: 400, era: "2010–",
            notes: "The most-used professional negative: natural skin tones, generous latitude and fine grain for its speed. Printed on ENDURA Premier.",
            source: "Kodak E-4050 (2016, vector). Dye shapes: VISION3 500T fitted to the published neutral. Grain: PGI 37 (4×6) vs Portra 160's 28.",
            colors: ("#E8DCC8", "#C4572A", "#2F2A26"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], dmin: D.dmin, logHRef: -1.44,
            rms: scaledRMS(pgiRatio(59 - 50)), mtf: D.mtf, mtfData: D.mtfData,
            push: negativePush(max: 2, note: "Pushes to EI 800–1600; response magnitudes are estimates."))
        s.layerMTF = Sheets.portra400_mtfLayers
        s.layerMTFData = [Sheets.portra400_mtfR, Sheets.portra400_mtfG, Sheets.portra400_mtfB]
        return s
    }()

    public static let ektar100: FilmStock = {
        typealias D = Sheets.ektar100
        var s = negativeStock(
            id: "kodak.ektar100", name: "Ektar 100", short: "EKTAR 100", iso: 100, era: "2008–",
            notes: "Kodak's highest-saturation, finest-grain negative (PGI below the visibility threshold at 4×6). Printed on ENDURA Premier.",
            source: "Kodak E-4046 (2016, vector). Dye shapes: VISION3 500T fitted to the published neutral. Grain: PGI 38 vs Portra 160's 50 at 8×10.",
            colors: ("#F2B705", "#B71C1C", "#1D1D1D"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], dmin: D.dmin, logHRef: -0.84,
            rms: scaledRMS(pgiRatio(38 - 50)), mtf: D.mtf, mtfData: D.mtfData,
            push: negativePush(max: 1, note: "Kodak doesn't recommend pushing Ektar; the response is an estimate."))
        s.layerMTF = Sheets.ektar100_mtfLayers
        s.layerMTFData = [Sheets.ektar100_mtfR, Sheets.ektar100_mtfG, Sheets.ektar100_mtfB]
        return s
    }()

    public static let gold200: FilmStock = {
        typealias D = Sheets.gold200
        typealias P = Sheets.portra400
        var s = negativeStock(
            id: "kodak.gold200", name: "Gold 200", short: "GOLD 200", iso: 200, era: "1988–",
            notes: "Kodak's consumer negative: warm, saturated, visibly grainier (PGI 44 at 4×6). Printed on ENDURA Premier.",
            source: "Kodak E-7022 (2016, vector). Dye shapes: VISION3 500T fitted to the published neutral. No MTF published — Portra 400's is used.",
            colors: ("#F5C518", "#D2232A", "#1D1D1D"),
            curves: [D.curveR, D.curveG, D.curveB], sens: [D.logSens_red, D.logSens_green, D.logSens_blue],
            dyes: [D.dye_cyan, D.dye_magenta, D.dye_yellow], dmin: D.dmin, logHRef: -1.14,
            rms: scaledRMS(pgiRatio(44 + 22 - 50)), mtf: P.mtf, mtfData: P.mtfData,
            push: negativePush(max: 1, note: "Kodak doesn't recommend pushing Gold; the response is an estimate."))
        s.layerMTF = Sheets.portra400_mtfLayers
        s.layerMTFData = [Sheets.portra400_mtfR, Sheets.portra400_mtfG, Sheets.portra400_mtfB]
        return s
    }()
}

extension PaperStock {
    public static let enduraPremier: PaperStock = {
        typealias D = Sheets.endura_premier
        let layers = [(D.logSens_red, D.dye_cyan, D.curveR), (D.logSens_green, D.dye_magenta, D.curveG), (D.logSens_blue, D.dye_yellow, D.curveB)]
            .map { EmulsionLayer(logSensitivity: $0.0, dyeDensity: $0.1, curve: $0.2, crystalDiameter: 0.3, crystalsPerSquareMicron: 10, grainWeight: 1) }
        return PaperStock(id: "kodak.enduraPremier", name: "ENDURA Premier",
                          source: "Kodak E-4070 (2017, vector): Status A curves, spectral sensitivity, dye densities.",
                          layers: layers, printerCCT: 3200, viewingCCT: 5003, greyAim: 0.75)
    }()
}

public enum PaperLibrary {
    public static let all: [PaperStock] = [.enduraPremier, .vision2383, .multigradeIV]
    /// Media a colour negative can be printed on.
    public static let color: [PaperStock] = [.enduraPremier, .vision2383]
    public static func paper(_ id: String?) -> PaperStock { all.first { $0.id == id } ?? .enduraPremier }
    public static func colorPaper(_ id: String?) -> PaperStock { color.first { $0.id == id } ?? .enduraPremier }
}
