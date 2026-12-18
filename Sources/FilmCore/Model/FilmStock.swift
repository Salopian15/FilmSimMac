import Foundation

/// A tabulated (x, y) sample: wavelength → value for spectral data, cycles/mm → response for MTF.
public struct DataPoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

/// One point on a characteristic (D–log H) curve.
/// `logE` is absolute log10 exposure in lux-seconds, as printed on manufacturer data sheets.
public struct CurvePoint: Codable, Hashable, Sendable {
    public var logE: Double
    public var density: Double
    public init(_ logE: Double, _ density: Double) { self.logE = logE; self.density = density }
}

/// One emulsion layer. Layers are always red-, green-, blue-sensitive (forming cyan, magenta, yellow dye).
public struct EmulsionLayer: Codable, Hashable, Sendable {
    /// log10 spectral sensitivity (as published). Only the shape matters: layers are balanced
    /// to the stock's daylight balance and the characteristic curves carry the speed.
    public var logSensitivity: [DataPoint]
    /// Spectral diffuse density of this layer's dye (as published).
    public var dyeDensity: [DataPoint]
    /// Characteristic curve for this layer's channel (Status A by default).
    public var curve: [CurvePoint]
    /// Mean crystal / dye-cloud diameter in microns (estimate: not published).
    public var crystalDiameter: Double
    /// Projected crystals per square micron for this layer (estimate: not published).
    public var crystalsPerSquareMicron: Double
    /// Relative share of the stock's granularity carried by this layer.
    public var grainWeight: Double
}

public enum FilmProcess: String, Codable, Sendable { case reversal, negative, blackAndWhite }

/// Fuji's fourth colour layer: a cyan-sensitive layer whose development inhibits the red-sensitive
/// layer, giving it a negative lobe like the eye's red response. Modelled as
/// W_red,eff = (W_red − α·W_4) / (1 − α); α is not published, so by default it is set by the layer's
/// stated purpose: the red layer's negative lobe matches the CIE 1931 r̄ colour-matching function's.
public struct FourthLayer: Codable, Hashable, Sendable {
    public var logSensitivity: [DataPoint]
    public var strength: Double?
}

/// A published characteristic-curve set for one development (push/pull or B&W development time).
public struct PushSet: Codable, Hashable, Sendable {
    public var stops: Double              // effective speed change vs box speed
    public var label: String
    public var curves: [[CurvePoint]]     // R, G, B (B&W: three identical)
}

public enum Densitometry: String, Codable, Sendable {
    /// ISO 5-3 Status A (transparency films, prints).
    case statusA
    /// ISO 5-3 Status M (colour negatives).
    case statusM
}

/// Modulation transfer: optical spread of light in the emulsion (two Gaussians, microns) multiplied by
/// the development adjacency effect, `1 + k·(1 − exp(−2π²r²f²))`, which lifts response above 100%.
public struct MTFModel: Codable, Hashable, Sendable {
    public var sigma1: Double
    public var sigma2: Double
    public var weight1: Double
    public var adjacencyStrength: Double
    public var adjacencyRadius: Double

    public func response(cyclesPerMM f: Double) -> Double {
        let fm = f / 1000
        func g(_ s: Double) -> Double { exp(-2 * .pi * .pi * s * s * fm * fm) }
        let optical = weight1 * g(sigma1) + (1 - weight1) * g(sigma2)
        return optical * (1 + adjacencyStrength * (1 - g(adjacencyRadius)))
    }
}

/// Per-layer MTF (R, G, B layers) for sheets that publish separate curves: shared blur widths and
/// edge-effect radius, per-layer optical mix and adjacency strength.
public struct LayerMTF: Codable, Hashable, Sendable {
    public var sigma1: Double
    public var sigma2: Double
    public var adjacencyRadius: Double
    public var weight1: [Double]
    public var adjacencyStrength: [Double]

    public func response(layer l: Int, cyclesPerMM f: Double) -> Double {
        MTFModel(sigma1: sigma1, sigma2: sigma2, weight1: weight1[l], adjacencyStrength: adjacencyStrength[l],
                 adjacencyRadius: adjacencyRadius).response(cyclesPerMM: f)
    }
}

public struct HalationSpec: Codable, Hashable, Sendable {
    public var strength: Double
    public var radiusMicrons: Double
    public var greenShare: Double
}

public struct ReciprocityPoint: Codable, Hashable, Sendable {
    public var seconds: Double
    public var loss: [Double]        // extra log H each layer needs (R, G, B)
    public init(_ seconds: Double, _ loss: [Double]) { self.seconds = seconds; self.loss = loss }
}

/// Reciprocity-law failure from the data sheet's table, interpolated in log time.
/// A table's colour-compensating filter and exposure increase are converted to per-layer log-H
/// losses (e.g. "+⅓ stop with CC05R" = red layer 0.10, green and blue 0.05).
public struct ReciprocitySpec: Codable, Hashable, Sendable {
    /// Ascending in time; the first point is the longest time needing no correction.
    public var points: [ReciprocityPoint]
    public var note: String

    public init(points: [ReciprocityPoint], note: String) { self.points = points; self.note = note }

    /// Beyond the last point the last segment is continued (log-linear), capped at 10× its time;
    /// a table that ends with "no correction" gives no loss (and `isBeyondData` reports it).
    public func loss(seconds t: Double) -> [Double] {
        guard let first = points.first, t > first.seconds else { return [0, 0, 0] }
        if points.count == 1 { return [0, 0, 0] }
        let lt = log10(min(t, points.last!.seconds * 10))
        for (a, b) in zip(points, points.dropFirst()) where lt <= log10(b.seconds) {
            let f = (lt - log10(a.seconds)) / (log10(b.seconds) - log10(a.seconds))
            return (0..<3).map { a.loss[$0] + (b.loss[$0] - a.loss[$0]) * f }
        }
        let a = points[points.count - 2], b = points[points.count - 1]
        let f = (lt - log10(a.seconds)) / (log10(b.seconds) - log10(a.seconds))
        return (0..<3).map { max(0, a.loss[$0] + (b.loss[$0] - a.loss[$0]) * f) }
    }

    public var lastPublishedSeconds: Double { points.last?.seconds ?? 0 }
    public func isBeyondData(seconds t: Double) -> Bool { t > lastPublishedSeconds * 1.01 }
}

public struct PushPullSpec: Codable, Hashable, Sendable {
    public var speedPerStop: Double
    public var contrastPerStop: Double
    public var dmaxPerStop: Double
    public var dminPerStop: Double
    public var grainPerStop: Double
    /// Extra speed per stop per layer (log H), giving the colour shift of push processing.
    public var layerSpeedPerStop: [Double]
    public var minStops: Double
    public var maxStops: Double
    public var note: String
}

public struct StockAppearance: Codable, Hashable, Sendable {
    public var primary: String
    public var secondary: String
    public var ink: String
}

/// A complete, self-describing film stock. The engine never special-cases a stock.
public struct FilmStock: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var shortName: String
    public var manufacturer: String
    public var iso: Int
    public var process: FilmProcess
    public var processName: String
    public var era: String
    public var notes: String
    /// Where the numbers come from.
    public var source: String
    public var appearance: StockAppearance

    public var layers: [EmulsionLayer]
    public var densitometry: Densitometry
    /// Interimage effects (3x3, log-exposure space, rows sum to 1). Not published by
    /// manufacturers for K-14 — an estimate.
    public var interlayer: [[Double]]
    /// Diffuse RMS granularity ×1000 at visual density 1.0, 48 µm aperture.
    public var rmsGranularity: Double
    public var mtf: MTFModel
    /// Published MTF points the model was fitted to (cycles/mm, response 1 = 100%).
    public var mtfData: [DataPoint]
    public var halation: HalationSpec
    public var reciprocity: ReciprocitySpec
    public var pushPull: PushPullSpec
    /// Daylight colour temperature the film is balanced for.
    public var balancedCCT: Double

    // Colour negative only
    /// Minimum (base + fog + coloured-coupler mask) spectral density, as published.
    public var baseDensity: [DataPoint]? = nil
    /// Per-layer RMS granularity (σ_D at 48 µm, R/G/B) for negatives, where manufacturers publish
    /// Print Grain Index instead of a single visual RMS value.
    public var layerGranularity: [Double]? = nil
    /// Paper the negative is printed on (id in `PaperLibrary`).
    public var printPaper: String? = nil
    /// If the sheet says the dyes are "normalised to form a visual neutral of density 1.0" under a
    /// given illuminant, its colour temperature — used as an extraction check.
    public var dyeNeutralCCT: Double? = nil
    /// Fuji fourth (cyan-sensitive) layer.
    public var fourthLayer: FourthLayer? = nil
    /// Published curve sets for different development; replaces the estimated push model.
    public var pushSets: [PushSet]? = nil
    /// Per-layer MTF when the sheet publishes R/G/B curves (overrides `mtf` for rendering).
    public var layerMTF: LayerMTF? = nil
    /// Published per-layer MTF points (R, G, B) for charts.
    public var layerMTFData: [[DataPoint]]? = nil
    /// Published exposure of a metered grey card (Kodak "Log H Ref"); overrides the meter formula.
    public var publishedGreyLogH: Double? = nil

    public func validate() throws {
        func fail(_ m: String) -> Error { NSError(domain: "FilmStock", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(name): \(m)"]) }
        guard layers.count == 3 else { throw fail("needs exactly 3 layers (R, G, B sensitive)") }
        guard interlayer.count == 3, interlayer.allSatisfy({ $0.count == 3 }) else { throw fail("interlayer must be 3x3") }
        for (i, l) in layers.enumerated() {
            guard l.curve.count >= 3 else { throw fail("layer \(i) curve needs at least 3 points") }
            guard l.logSensitivity.count >= 3, l.dyeDensity.count >= 3 else { throw fail("layer \(i) needs sensitivity and dye data") }
        }
        if process == .negative {
            guard baseDensity != nil, printPaper != nil else { throw fail("negative stocks need baseDensity and printPaper") }
        }
        if process == .blackAndWhite {
            guard printPaper != nil else { throw fail("black-and-white stocks need printPaper") }
        }
    }

    /// Exposure (log10 lux-seconds) that a reflected-light meter set to the box speed gives an
    /// 18% grey card: H = q·K / S with q = 0.65 (lens), K = 12.5 (meter calibration, ISO 2720).
    public var greyCardLogH: Double { publishedGreyLogH ?? log10(0.65 * 12.5 / Double(iso)) }
}

/// A colour print paper, described by the same published data as a film.
public struct PaperStock: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var source: String
    /// Cyan-, magenta-, yellow-forming layers = red-, green-, blue-sensitive.
    public var layers: [EmulsionLayer]
    /// Printer lamp colour temperature (tungsten-halogen).
    public var printerCCT: Double
    /// Illuminant the print is viewed under.
    public var viewingCCT: Double
    /// Reflection density a metered grey card is printed to (lab aim).
    public var greyAim: Double
    /// Black-and-white paper: neutral silver image, curves per contrast grade (00, 0, 1 … 5).
    public var monochrome: Bool = false
    public var gradeCurves: [[CurvePoint]]? = nil
    /// Absolute log H range covered by the print LUT (default −4 … 1, paper).
    public var logExposureRange: [Double]? = nil
    /// A transparent print film projected onto a screen (e.g. 2383) rather than a reflection print.
    public var projected: Bool? = nil
    /// Colour print media a colour negative can be printed on (UI choice).
    public var isProjected: Bool { projected ?? false }
}
