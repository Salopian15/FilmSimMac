import Foundation

public enum FilmFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case mm35, mm645, mm66, mm67, in45
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .mm35: "35mm"
        case .mm645: "6×4.5"
        case .mm66: "6×6"
        case .mm67: "6×7"
        case .in45: "4×5"
        }
    }
    /// Frame size in millimetres (long edge, short edge).
    public var frameMM: (long: Double, short: Double) {
        switch self {
        case .mm35: (36, 24)
        case .mm645: (56, 41.5)
        case .mm66: (56, 56)
        case .mm67: (70, 56)
        case .in45: (121, 97)
        }
    }
}

public enum WhiteBalanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The film's own colour balance (e.g. 5500 K for daylight stock). Tungsten light goes orange,
    /// shade goes blue — exactly as on real film.
    case film
    /// The camera's as-shot white balance.
    case asShot
    /// Custom temperature / tint.
    case custom
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .film: "Film"
        case .asShot: "As Shot"
        case .custom: "Custom"
        }
    }
}

public enum ViewingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 5000 K (CIE D50) lightbox / scanner light, eye fully adapted — Kodak's stated viewing condition.
    case lightbox
    /// 3200 K tungsten projector in a dark room, eye ~90% adapted (adaptation degree is an estimate).
    case projector
    public var id: String { rawValue }
    public var label: String { self == .lightbox ? "Lightbox 5000 K" : "Projector 3200 K" }
    public var adaptationDegree: Double { self == .lightbox ? 1.0 : 0.9 }
}

/// Everything the user can change. Exposure / development happen "on the film";
/// scan settings happen afterwards, when the developed film is digitised.
public struct DevelopSettings: Codable, Equatable, Sendable {
    // Capture
    public var exposure: Double = 0            // stops, post-capture exposure of the film
    public var whiteBalance: WhiteBalanceMode = .film
    public var temperature: Double = 5500
    public var tint: Double = 0
    public var format: FilmFormat = .mm35

    // Development
    public var push: Double = 0                // stops of push (+) / pull (-)

    // Emulsion character (multipliers on the stock's physical values)
    public var grain: Double = 1
    public var halation: Double = 1
    /// Apply the published MTF (optical spread + development adjacency effect).
    public var mtf: Bool = true
    /// Multiplier on the (estimated) interimage effects.
    public var interimage: Double = 1
    /// Apply the learned metamerism correction to reconstructed spectra.
    public var metamerCorrection: Bool = true
    /// Simulate reciprocity failure for long exposures.
    public var reciprocity: Bool = true
    /// Film exposure time in seconds; nil = derive from the RAW's EXIF.
    public var exposureTimeOverride: Double? = nil

    // Scan
    public var scanExposure: Double = 0        // stops
    public var scanWarmth: Double = 0          // -1 ... 1
    public var scanTint: Double = 0            // -1 ... 1 (+ = magenta)
    public var scanFlare: Double = 0.15        // percent of white light scattered into the scan
    public var autoBalance: Bool = false       // scanner neutralises the grey card
    public var viewing: ViewingMode = .lightbox
    /// Variable-contrast paper grade for B&W prints: −1 = 00, 0 … 5 (fractional = between filters).
    public var paperGrade: Double = 2
    /// Colour negatives: print medium id (ENDURA paper or 2383 print film); nil = the stock's default.
    public var printMedium: String? = nil

    public var grainSeed: UInt32 = 0x5EED

    public init() {}
}
