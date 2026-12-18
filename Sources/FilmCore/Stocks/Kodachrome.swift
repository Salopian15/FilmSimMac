import Foundation

// The Kodachrome family (Process K-14, 1974–2009).
//
// PUBLISHED (Kodak E-55, June 2009 — extracted from the PDF's vector curves, see E55Data.swift):
//   characteristic curves (Status A), spectral sensitivities, spectral dye densities, MTF,
//   RMS granularity, ISO speed, reciprocity adjustments, push behaviour (K200).
// ESTIMATED (not published by Kodak; marked as such in the UI):
//   interimage effects, halation, crystal size / count (microscope only), push response of K25/K64.

private let kodakSource = "Kodak E-55 (June 2009): curves, spectra, MTF, granularity, reciprocity. Estimated: interimage, halation, crystal geometry."

private func layer(_ sens: [DataPoint], _ dye: [DataPoint], _ curve: [CurvePoint], crystal: Double, perUM2: Double, weight: Double) -> EmulsionLayer {
    EmulsionLayer(logSensitivity: sens, dyeDensity: dye, curve: curve, crystalDiameter: crystal,
                  crystalsPerSquareMicron: perUM2, grainWeight: weight)
}

/// Interimage estimate shared by the family: moderate mutual inhibition in log-exposure space.
private let k14Interimage: [[Double]] = [
    [1.10, -0.06, -0.04],
    [-0.05, 1.10, -0.05],
    [-0.03, -0.07, 1.10],
]

private let noPush = PushPullSpec(speedPerStop: 0.8, contrastPerStop: 0.10, dmaxPerStop: -0.15, dminPerStop: 0.02,
                                  grainPerStop: 0.20, layerSpeedPerStop: [0, 0, 0], minStops: 0, maxStops: 1,
                                  note: "Kodak did not recommend pushing; the +1 response is an estimate.")

extension FilmStock {
    public static let kodachrome25: FilmStock = {
        typealias D = E55.kodachrome25
        return FilmStock(
            id: "kodak.kodachrome25", name: "Kodachrome 25", shortName: "PKM 25", manufacturer: "Kodak", iso: 25,
            process: .reversal, processName: "K-14", era: "1974–2009",
            notes: "The slowest and sharpest Kodachrome: extremely fine grain, the highest MTF of the family and the deepest maximum density.",
            source: kodakSource,
            appearance: StockAppearance(primary: "#F5C518", secondary: "#8A1C1C", ink: "#141414"),
            layers: [
                layer(D.logSens_red, D.dye_cyan, D.curveR, crystal: 0.65, perUM2: 6.0, weight: 1.0),
                layer(D.logSens_green, D.dye_magenta, D.curveG, crystal: 0.60, perUM2: 6.5, weight: 1.0),
                layer(D.logSens_blue, D.dye_yellow, D.curveB, crystal: 0.70, perUM2: 4.5, weight: 1.1),
            ],
            densitometry: .statusA, interlayer: k14Interimage, rmsGranularity: 9,
            mtf: D.mtf, mtfData: D.mtfData,
            halation: HalationSpec(strength: 0.015, radiusMicrons: 90, greenShare: 0.25),
            reciprocity: ReciprocitySpec(points: [.init(0.1, [0, 0, 0]), .init(1, [0.15, 0.15, 0.15])],
                                         note: "E-55: +½ stop, no filter at 1 s; 10 s not recommended."),
            pushPull: noPush, balancedCCT: 5500, dyeNeutralCCT: 3200)
    }()

    public static let kodachrome64: FilmStock = {
        typealias D = E55.kodachrome64
        return FilmStock(
            id: "kodak.kodachrome64", name: "Kodachrome 64", shortName: "PKR 64", manufacturer: "Kodak", iso: 64,
            process: .reversal, processName: "K-14", era: "1974–2009",
            notes: "Non-substantive reversal film: the dyes are added during development, so the emulsion is thin, sharp and fine-grained. Dense blacks, saturated reds, deep blues.",
            source: kodakSource,
            appearance: StockAppearance(primary: "#F5C518", secondary: "#C8102E", ink: "#141414"),
            layers: [
                layer(D.logSens_red, D.dye_cyan, D.curveR, crystal: 0.80, perUM2: 4.5, weight: 1.0),
                layer(D.logSens_green, D.dye_magenta, D.curveG, crystal: 0.75, perUM2: 5.0, weight: 1.0),
                layer(D.logSens_blue, D.dye_yellow, D.curveB, crystal: 0.90, perUM2: 3.5, weight: 1.1),
            ],
            densitometry: .statusA, interlayer: k14Interimage, rmsGranularity: 10,
            mtf: D.mtf, mtfData: D.mtfData,
            halation: HalationSpec(strength: 0.018, radiusMicrons: 90, greenShare: 0.25),
            reciprocity: ReciprocitySpec(points: [.init(0.01, [0, 0, 0]), .init(0.1, [0.10, 0.05, 0.05])],
                                         note: "E-55: +⅓ stop and CC05R at 1/10 s; 1 s and longer not recommended."),
            pushPull: noPush, balancedCCT: 5500, dyeNeutralCCT: 3200)
    }()

    public static let kodachrome200: FilmStock = {
        typealias D = E55.kodachrome200
        return FilmStock(
            id: "kodak.kodachrome200", name: "Kodachrome 200", shortName: "PKL 200", manufacturer: "Kodak", iso: 200,
            process: .reversal, processName: "K-14", era: "1986–2007",
            notes: "The fast Kodachrome: visibly grainier (RMS 16) and a little softer in the blacks, with Kodachrome colour. Pushes to EI 500–800 with a magenta-red shift.",
            source: kodakSource + " E-55 reuses the K64 MTF graph for K200.",
            appearance: StockAppearance(primary: "#F5C518", secondary: "#1F3A93", ink: "#141414"),
            layers: [
                layer(D.logSens_red, D.dye_cyan, D.curveR, crystal: 1.10, perUM2: 3.0, weight: 1.0),
                layer(D.logSens_green, D.dye_magenta, D.curveG, crystal: 1.00, perUM2: 3.4, weight: 1.0),
                layer(D.logSens_blue, D.dye_yellow, D.curveB, crystal: 1.20, perUM2: 2.4, weight: 1.1),
            ],
            densitometry: .statusA, interlayer: k14Interimage, rmsGranularity: 16,
            mtf: D.mtf, mtfData: D.mtfData,
            halation: HalationSpec(strength: 0.022, radiusMicrons: 100, greenShare: 0.25),
            reciprocity: ReciprocitySpec(points: [.init(0.1, [0, 0, 0]), .init(1, [0.15, 0.15, 0.05])],
                                         note: "E-55: +½ stop and CC10Y at 1 s; 10 s not recommended."),
            pushPull: PushPullSpec(speedPerStop: 0.85, contrastPerStop: 0.10, dmaxPerStop: -0.15, dminPerStop: 0.02,
                                   grainPerStop: 0.20, layerSpeedPerStop: [0.03, -0.02, 0], minStops: 0, maxStops: 2,
                                   note: "E-55: pushes well to EI 500 and 800; colour shifts magenta-red. Magnitudes estimated."),
            balancedCCT: 5500, dyeNeutralCCT: 3200)
    }()
}
