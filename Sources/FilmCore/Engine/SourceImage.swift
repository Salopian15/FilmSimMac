import Foundation
import CoreImage
import UniformTypeIdentifiers
import ImageIO

/// A RAW (or ordinary) image file, decoded to scene-referred linear light.
/// RAW files are decoded with every "look" option disabled — no tone curve, no boost,
/// no local tone mapping — so the film sees the light the sensor saw.
public final class SourceImage: @unchecked Sendable {
    public let url: URL
    public let isRAW: Bool
    public let pixelSize: CGSize              // oriented, full resolution
    public let cameraName: String?
    /// Shutter time and ISO from EXIF (used for reciprocity failure).
    public let exposureTime: Double?
    public let isoSpeed: Double?
    private let lock = NSLock()

    public init(url: URL) throws {
        self.url = url
        if let raw = CIRAWFilter(imageURL: url), let img = raw.outputImage {
            isRAW = true
            pixelSize = img.extent.integral.size
        } else {
            guard let img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
                throw NSError(domain: "FilmSim", code: 2, userInfo: [NSLocalizedDescriptionKey: "Can't read \(url.lastPathComponent) as an image."])
            }
            isRAW = false
            pixelSize = img.extent.integral.size
        }
        var name: String?, time: Double?, iso: Double?
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                let make = tiff[kCGImagePropertyTIFFMake] as? String ?? ""
                let model = tiff[kCGImagePropertyTIFFModel] as? String ?? ""
                name = model.hasPrefix(make) ? model : "\(make) \(model)".trimmingCharacters(in: .whitespaces)
            }
            if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                time = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
                iso = ((exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first)?.doubleValue
            }
        }
        cameraName = name
        exposureTime = time
        isoSpeed = iso
    }

    public var longEdge: Double { Double(max(pixelSize.width, pixelSize.height)) }

    /// Shutter time the film would have needed for the same exposure at its own speed
    /// (same aperture, scene metered the same way).
    public func filmExposureSeconds(filmISO: Int) -> Double? {
        guard let t = exposureTime else { return nil }
        return t * (isoSpeed ?? Double(filmISO)) / Double(filmISO)
    }

    /// Scene-linear image, scaled so the long edge is at most `maxLongEdge` (nil = full size).
    /// Origin is at (0,0).
    public func sceneImage(maxLongEdge: Int?, settings: DevelopSettings, filmBalance: Double) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        let scale = maxLongEdge.map { min(1, Double($0) / longEdge) } ?? 1
        var img: CIImage?
        if isRAW, let raw = CIRAWFilter(imageURL: url) {
            raw.boostAmount = 0
            raw.boostShadowAmount = 0
            raw.localToneMapAmount = 0
            raw.isGamutMappingEnabled = false
            raw.scaleFactor = Float(scale)
            switch settings.whiteBalance {
            case .film:
                raw.neutralTemperature = Float(filmBalance)
                raw.neutralTint = 0
            case .custom:
                raw.neutralTemperature = Float(settings.temperature)
                raw.neutralTint = Float(settings.tint)
            case .asShot:
                break
            }
            img = raw.outputImage
        } else if var i = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) {
            if scale < 1 {
                i = i.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
            }
            if settings.whiteBalance == .custom {
                i = i.applyingFilter("CITemperatureAndTint", parameters: [
                    "inputNeutral": CIVector(x: CGFloat(settings.temperature), y: CGFloat(settings.tint)),
                    "inputTargetNeutral": CIVector(x: 6500, y: 0)])
            }
            img = i
        }
        guard let out = img else { return nil }
        let e = out.extent.integral
        return out.cropped(to: e).transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }
}

public enum ExportFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case jpeg, heic, tiff16, tiff32
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .jpeg: "JPEG"
        case .heic: "HEIC (10-bit)"
        case .tiff16: "TIFF 16-bit"
        case .tiff32: "TIFF 32-bit float (linear)"
        }
    }
    public var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .heic: "heic"
        case .tiff16, .tiff32: "tif"
        }
    }
}

public enum ExportColorSpace: String, CaseIterable, Identifiable, Codable, Sendable {
    case sRGB, displayP3, adobeRGB
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .sRGB: "sRGB"
        case .displayP3: "Display P3"
        case .adobeRGB: "Adobe RGB"
        }
    }
    public var cgSpace: CGColorSpace {
        switch self {
        case .sRGB: CGColorSpace(name: CGColorSpace.sRGB)!
        case .displayP3: CGColorSpace(name: CGColorSpace.displayP3)!
        case .adobeRGB: CGColorSpace(name: CGColorSpace.adobeRGB1998)!
        }
    }
    public var linearSpace: CGColorSpace {
        switch self {
        case .sRGB: CGColorSpace(name: CGColorSpace.linearSRGB)!
        case .displayP3: CGColorSpace(name: CGColorSpace.linearDisplayP3)!
        case .adobeRGB: CGColorSpace(name: CGColorSpace.adobeRGB1998)!   // no linear variant shipped
        }
    }
}

extension FilmEngine {
    public func write(_ image: CIImage, to url: URL, format: ExportFormat, colorSpace: ExportColorSpace, quality: Double = 0.92) throws {
        let img = image.clampedToExtent().cropped(to: image.extent)
        switch format {
        case .jpeg:
            try ciContext.writeJPEGRepresentation(of: img, to: url, colorSpace: colorSpace.cgSpace,
                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality])
        case .heic:
            try ciContext.writeHEIF10Representation(of: img, to: url, colorSpace: colorSpace.cgSpace,
                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality])
        case .tiff16:
            try ciContext.writeTIFFRepresentation(of: img, to: url, format: .RGBA16, colorSpace: colorSpace.cgSpace)
        case .tiff32:
            try ciContext.writeTIFFRepresentation(of: img, to: url, format: .RGBAf, colorSpace: colorSpace.linearSpace)
        }
    }
}
