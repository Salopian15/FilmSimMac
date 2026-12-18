import SwiftUI
import AppKit
import CoreImage
import UniformTypeIdentifiers
import FilmCore

enum ScopeMode: String, CaseIterable, Identifiable {
    case crystals, loupe
    var id: String { rawValue }
    var label: String { self == .crystals ? "Microscope" : "Loupe 1:1" }
}

struct ExportOptions: Equatable {
    var format: ExportFormat = .jpeg
    var colorSpace: ExportColorSpace = .displayP3
    var quality: Double = 0.92
    var longEdge: Int? = nil          // nil = full resolution
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // Library
    @Published private(set) var stocks: [FilmStock] = []
    @Published private(set) var stockErrors: [String] = []
    @Published var stockID: String = FilmStock.kodachrome64.id { didSet { if stockID != oldValue { stockChanged() } } }

    // Document
    @Published private(set) var source: SourceImage?
    @Published var settings = DevelopSettings() { didSet { if settings != oldValue { requestDevelop() } } }

    // Output
    @Published private(set) var developed: CGImage?
    @Published private(set) var original: CGImage?
    @Published private(set) var film: CompiledFilm?
    @Published private(set) var isDeveloping = false
    @Published private(set) var lastDevelopTime: Double = 0
    @Published var showOriginal = false
    @Published var errorMessage: String?

    // Microscope / loupe
    @Published var focusPoint = CGPoint(x: 0.5, y: 0.5) { didSet { requestScope() } }
    @Published var scopeMode: ScopeMode = .crystals { didSet { requestScope() } }
    @Published var scopeField: Double = 40 { didSet { requestScope() } }       // µm (crystals)
    @Published var loupeZoom: Double = 2 { didSet { requestScope() } }          // × (loupe)
    @Published var scopeVisible = false { didSet { if scopeVisible { requestScope() } } }
    @Published private(set) var scopeImage: CGImage?
    @Published private(set) var scopeBusy = false

    // Export
    @Published var exportOptions = ExportOptions()
    @Published private(set) var exportProgress: String?

    let engine: FilmEngine?
    private let work = DispatchQueue(label: "film.develop", qos: .userInitiated)
    private let scopeQueue = DispatchQueue(label: "film.scope", qos: .userInitiated)
    private var running = false, rerun = false
    private var scopeRunning = false, scopeRerun = false
    private nonisolated(unsafe) var frame: DevelopedFrame?          // touched only on `work`/`scopeQueue` serially
    private nonisolated(unsafe) var sceneCache: (key: String, image: CIImage)?
    private nonisolated(unsafe) var fullCache: (key: String, image: CIImage)?
    nonisolated static let previewLongEdge = 2400

    init() {
        engine = try? FilmEngine()
        reloadStocks()
        if engine == nil { errorMessage = "Metal is unavailable on this Mac." }
    }

    var stock: FilmStock { stocks.first { $0.id == stockID } ?? .kodachrome64 }

    func reloadStocks() {
        let r = StockLibrary.loadAll()
        stocks = r.stocks
        stockErrors = r.errors
        if !stocks.contains(where: { $0.id == stockID }) { stockID = stocks.first?.id ?? FilmStock.kodachrome64.id }
    }

    private func stockChanged() {
        let pp = stock.pushPull
        settings.push = min(max(settings.push, pp.minStops), pp.maxStops)
        requestDevelop()
    }

    // MARK: Opening

    static let openTypes: [UTType] = [.rawImage, .image]

    func openPanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = Self.openTypes
        p.allowsMultipleSelection = false
        p.message = "Choose a RAW file (or any photo) to develop"
        if p.runModal() == .OK, let url = p.url { open(url) }
    }

    func open(_ url: URL) {
        do {
            let src = try SourceImage(url: url)
            source = src
            sceneCache = nil
            fullCache = nil
            developed = nil
            original = nil
            focusPoint = CGPoint(x: 0.5, y: 0.5)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            requestDevelop()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Developing

    private func sceneKey(_ s: DevelopSettings, _ edge: Int?) -> String {
        "\(source?.url.path ?? "")|\(s.whiteBalance)|\(s.temperature)|\(s.tint)|\(stock.balancedCCT)|\(edge ?? 0)"
    }

    func requestDevelop() {
        guard let src = source, let engine else { return }
        if running { rerun = true; return }
        running = true
        isDeveloping = true
        let s = settings, st = stock, key = sceneKey(s, Self.previewLongEdge)
        work.async { [weak self] in
            guard let self else { return }
            let t0 = Date()
            var result: (CGImage, CGImage?, CompiledFilm)?
            var err: String?
            do {
                var newOriginal: CGImage?
                let scene: CIImage
                if let c = self.sceneCache, c.key == key { scene = c.image } else {
                    guard let img = src.sceneImage(maxLongEdge: Self.previewLongEdge, settings: s, filmBalance: st.balancedCCT) else {
                        throw NSError(domain: "FilmSim", code: 3, userInfo: [NSLocalizedDescriptionKey: "Couldn't decode \(src.url.lastPathComponent)."])
                    }
                    // Materialise once so slider changes don't re-run the RAW decode.
                    let cached = try self.materialise(img, engine: engine)
                    self.sceneCache = (key, cached)
                    scene = cached
                }
                let long = Double(max(scene.extent.width, scene.extent.height))
                let film = CompiledFilm(stock: st, settings: s, pixelPitch: s.format.frameMM.long * 1000 / long,
                                        exposureSeconds: s.exposureTimeOverride ?? src.filmExposureSeconds(filmISO: st.iso))
                let f = try engine.develop(scene: scene, film: film)
                self.frame = f
                guard let cg = engine.cgImage(f.image) else { throw EngineError.texture }
                // "Digital" reference: the same linear scene, same exposure, straight to the display.
                let ref = scene.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: s.exposure])
                newOriginal = engine.cgImage(ref)
                result = (cg, newOriginal, film)
            } catch {
                err = error.localizedDescription
            }
            let elapsed = Date().timeIntervalSince(t0)
            DispatchQueue.main.async {
                self.running = false
                if let r = result {
                    self.developed = r.0
                    self.original = r.1
                    self.film = r.2
                    self.lastDevelopTime = elapsed
                }
                if let err { self.errorMessage = err }
                if self.rerun { self.rerun = false; self.requestDevelop() } else {
                    self.isDeveloping = false
                    self.requestScope()
                }
            }
        }
    }

    /// Renders a CIImage into a GPU-backed image once so later uses are cheap.
    private nonisolated func materialise(_ img: CIImage, engine: FilmEngine) throws -> CIImage {
        guard let cg = engine.ciContext.createCGImage(img, from: img.extent, format: .RGBAh, colorSpace: FilmEngine.linear) else {
            throw EngineError.texture
        }
        return CIImage(cgImage: cg)
    }

    // MARK: Microscope

    func requestScope() {
        guard scopeVisible, source != nil, let engine else { return }
        if scopeRunning { scopeRerun = true; return }
        scopeRunning = true
        scopeBusy = true
        let mode = scopeMode, field = scopeField, zoom = loupeZoom, pt = focusPoint
        let s = settings, st = stock, src = source!, key = sceneKey(settings, nil)
        work.async { [weak self] in        // serial with develop: shares `frame`
            guard let self else { return }
            var image: CGImage?
            do {
                switch mode {
                case .crystals:
                    if let f = self.frame {
                        let ci = try engine.microscope(f, center: pt, fieldMicrons: field, size: 640)
                        image = engine.cgImage(ci)
                    }
                case .loupe:
                    image = try self.renderLoupe(src: src, settings: s, stock: st, key: key, point: pt, zoom: zoom, engine: engine)
                }
            } catch {}
            DispatchQueue.main.async {
                self.scopeRunning = false
                if let image { self.scopeImage = image }
                if self.scopeRerun { self.scopeRerun = false; self.requestScope() } else { self.scopeBusy = false }
            }
        }
    }

    /// Develops a full-resolution crop around `point`, with the same grain the export will have.
    private nonisolated func renderLoupe(src: SourceImage, settings s: DevelopSettings, stock st: FilmStock, key: String,
                                         point: CGPoint, zoom: Double, engine: FilmEngine) throws -> CGImage? {
        let full: CIImage
        if let c = fullCache, c.key == key { full = c.image } else {
            guard let img = src.sceneImage(maxLongEdge: nil, settings: s, filmBalance: st.balancedCCT) else { return nil }
            full = img
            fullCache = (key, img)
        }
        let W = full.extent.width, H = full.extent.height
        let pitch = s.format.frameMM.long * 1000 / Double(max(W, H))
        let film = CompiledFilm(stock: st, settings: s, pixelPitch: pitch,
                                exposureSeconds: s.exposureTimeOverride ?? src.filmExposureSeconds(filmISO: st.iso))
        let view = CGFloat(640 / zoom)
        let margin = CGFloat(min(256, ceil(film.halationSigmaPx * 3 + 8)))
        // Crop in top-left coordinates, then convert to Core Image's bottom-left.
        let cx = point.x * W, cy = point.y * H
        var inner = CGRect(x: cx - view / 2, y: cy - view / 2, width: view, height: view).integral
        inner.origin.x = min(max(0, inner.minX), W - inner.width)
        inner.origin.y = min(max(0, inner.minY), H - inner.height)
        let outer = inner.insetBy(dx: -margin, dy: -margin).intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
        let ciOuter = CGRect(x: outer.minX, y: H - outer.maxY, width: outer.width, height: outer.height)
        let crop = full.cropped(to: ciOuter)
        let f = try engine.develop(scene: crop, film: film, grainOrigin: SIMD2(UInt32(outer.minX), UInt32(outer.minY)))
        let innerCI = CGRect(x: inner.minX - outer.minX, y: outer.maxY - inner.maxY, width: inner.width, height: inner.height)
        return engine.cgImage(f.image.cropped(to: innerCI))
    }

    // MARK: Export

    var suggestedExportName: String {
        let base = source?.url.deletingPathExtension().lastPathComponent ?? "Developed"
        return "\(base) – \(stock.name).\(exportOptions.format.fileExtension)"
    }

    func export(to url: URL) {
        guard let src = source, let engine else { return }
        let s = settings, st = stock, opts = exportOptions
        exportProgress = "Developing full resolution…"
        work.async { [weak self] in
            var err: String?
            do {
                guard let scene = src.sceneImage(maxLongEdge: opts.longEdge, settings: s, filmBalance: st.balancedCCT) else {
                    throw NSError(domain: "FilmSim", code: 3, userInfo: [NSLocalizedDescriptionKey: "Decode failed."])
                }
                let long = Double(max(scene.extent.width, scene.extent.height))
                // Grain and optics are physical: they're computed at the real film scale for this output size.
                let film = CompiledFilm(stock: st, settings: s, pixelPitch: s.format.frameMM.long * 1000 / long,
                                        exposureSeconds: s.exposureTimeOverride ?? src.filmExposureSeconds(filmISO: st.iso))
                let f = try engine.develop(scene: scene, film: film)
                DispatchQueue.main.async { self?.exportProgress = "Writing \(url.lastPathComponent)…" }
                try engine.write(f.image, to: url, format: opts.format, colorSpace: opts.colorSpace, quality: opts.quality)
            } catch { err = error.localizedDescription }
            DispatchQueue.main.async {
                self?.exportProgress = nil
                if let err { self?.errorMessage = "Export failed: \(err)" }
                else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    func exportWithPanel() {
        guard source != nil else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = suggestedExportName
        p.allowedContentTypes = [UTType(filenameExtension: exportOptions.format.fileExtension) ?? .image]
        p.canCreateDirectories = true
        if p.runModal() == .OK, let url = p.url { export(to: url) }
    }

    // MARK: Stocks folder

    func revealStocksFolder() {
        let dir = StockLibrary.userStockDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let template = dir.appendingPathComponent("_template-kodachrome64.json.txt")
        if !FileManager.default.fileExists(atPath: template.path), let data = try? StockLibrary.encode(.kodachrome64) {
            try? data.write(to: template)
        }
        NSWorkspace.shared.activateFileViewerSelecting([template])
    }

    func saveStockJSON() {
        let p = NSSavePanel()
        p.nameFieldStringValue = "\(stock.name).json"
        p.allowedContentTypes = [.json]
        if p.runModal() == .OK, let url = p.url, let data = try? StockLibrary.encode(stock) {
            try? data.write(to: url)
        }
    }

    func resetSettings() {
        var s = DevelopSettings()
        s.format = settings.format
        settings = s
    }
}
