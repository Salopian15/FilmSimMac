import Foundation
import CoreImage
import FilmCore

func usage() -> Never {
    print("""
    filmsim-cli — film simulation from the command line

      filmsim-cli develop <input> <output> [options]
          --stock <id>        film stock id (default kodak.kodachrome64)
          --exposure <ev>     film exposure in stops
          --push <stops>      push processing
          --grain <x>         grain multiplier (default 1)
          --halation <x>      halation multiplier (default 1)
          --format <35|645|66|67|45>
          --wb <film|asshot>  white balance mode
          --view <lightbox|projector>
      --print <endura|2383>  colour negatives: print medium (default: the stock's)
          --size <px>         long edge of the output (default: full resolution)
          --scope <file>      also write a grain-microscope image (--scope-x/--scope-y, 0...1)
      filmsim-cli stocks                     list stocks
      filmsim-cli report [stock id]          validation report and tone / colour response
      filmsim-cli export-stock <id> <file>   write a stock as JSON (template for new stocks)
      filmsim-cli spectrum-table <file>      calculate the RGB → spectrum table (used by build-app.sh)
    """)
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else { usage() }
args.removeFirst()
let library = StockLibrary.loadAll()
for e in library.errors { FileHandle.standardError.write("warning: \(e)\n".data(using: .utf8)!) }

func stock(_ id: String) -> FilmStock {
    guard let s = library.stocks.first(where: { $0.id == id }) else {
        print("unknown stock \(id). Available: \(library.stocks.map(\.id).joined(separator: ", "))"); exit(1)
    }
    return s
}
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func f3(_ v: [Double], _ p: Int = 3) -> String { v.map { String(format: "%6.\(p)f", $0) }.joined(separator: " ") }
func srgb8(_ v: [Double]) -> [Int] {
    v.map { x in
        let c = max(0, min(1, x)); let e = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
        return Int((e * 255).rounded())
    }
}
func s8(_ v: [Double]) -> String { srgb8(v).map { String(format: "%3d", $0) }.joined(separator: " ") }
let d65 = [0.95047, 1.0, 1.08883]
func labOfLinearSRGB(_ rgb: [Double]) -> [Double] { Spectral.lab(Spectral.srgbToXYZ * rgb, white: d65) }
func deltaE(_ a: [Double], _ b: [Double]) -> Double { sqrt(zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }) }

switch cmd {
case "stocks":
    for s in library.stocks { print("\(s.id)\t\(s.name)\tISO \(s.iso)\t\(s.processName)") }

case "export-stock":
    guard args.count >= 2 else { usage() }
    try StockLibrary.encode(stock(args[0])).write(to: URL(fileURLWithPath: args[1]))
    print("wrote \(args[1])")

case "spectrum-table":
    // Always calculated, never copied from an existing table.
    guard let path = args.first else { usage() }
    let table = SpectralUpsampler.calculated()
    try table.tableData().write(to: URL(fileURLWithPath: path))
    guard let loaded = SpectralUpsampler(contentsOf: URL(fileURLWithPath: path)), loaded.coefficients == table.coefficients else {
        FileHandle.standardError.write("error: \(path) doesn't read back correctly\n".data(using: .utf8)!); exit(1)
    }
    print("wrote \(path)")

case "report":
    let st = stock(args.first ?? "kodak.kodachrome64")
    var settings = DevelopSettings()
    if args.contains("--projector") { settings.viewing = .projector }
    if args.contains("--neutral") { settings.autoBalance = true }
    if args.contains("--endura") { settings.printMedium = PaperStock.enduraPremier.id }
    if args.contains("--2383") { settings.printMedium = PaperStock.vision2383.id }
    let film = CompiledFilm(stock: st, settings: settings, pixelPitch: 6)
    let wl = Spectral.wavelengths
    print("== \(st.name)   [\(st.source)]\n")
    print("VALIDATION")

    // Sheets that normalise the dyes to "a visual neutral of density 1.0" give an extraction check.
    if let cct = st.dyeNeutralCCT {
        let L = cct >= 4000 ? Spectral.daylight(cct: cct) : wl.map { Spectral.planck($0, cct) }
        let obs = wl.indices.map { i in Spectral.cmf(index: i).map { $0 * L[i] } }
        let ySum = obs.reduce(0) { $0 + $1[1] }
        var xyz = [0.0, 0, 0], white = [0.0, 0, 0]
        for k in wl.indices {
            let t = pow(10, -(film.dyes[0][k] + film.dyes[1][k] + film.dyes[2][k]))
            for c in 0..<3 { xyz[c] += obs[k][c] * t / ySum; white[c] += obs[k][c] / ySum }
        }
        let sx = xyz.reduce(0, +), sw = white.reduce(0, +)
        print(String(format: "  dye normalisation   C+M+Y=1 @%.0fK → visual D %.3f (sheet: 1.000), Δxy from neutral %.4f",
                     cct, -log10(xyz[1]), hypot(xyz[0] / sx - white[0] / sw, xyz[1] / sx - white[1] / sw)))
    }
    let dens = st.densitometry == .statusM ? "Status M" : "Status A"
    print(String(format: "  %@ solve      worst residual along the curves: %.4f D", dens, film.statusSolveError))
    if film.isNegative && !film.isMonochrome {
        let dmin = st.layers.map { $0.curve.map(\.density).min()! }
        let raw = CompiledFilm.statusDensityRaw(stock: st)
        print(String(format: "  base + mask         %@ of published D-min spectrum %@  vs curve D-min %@", dens, f3(raw, 2), f3(dmin, 2)) +
              (film.baseGain != [1, 1, 1] ? String(format: "  → spectrum scaled ×%.2f/%.2f/%.2f (R/G/B) to match the curves", film.baseGain[0], film.baseGain[1], film.baseGain[2]) : ""))
    }
    if film.fourthLayerStrength > 0 {
        print(String(format: "  fourth layer        strength α = %.2f (red layer's negative lobe matched to CIE 1931 r̄)", film.fourthLayerStrength))
    }
    if film.isMonochrome || film.isNegative {
        print("  print               \(film.paperName ?? "-"): printer grey-balanced so the metered grey card prints neutral")
    }

    // Speed from the published curve (ISO 2240-style: H_m = √(H at Dmin+0.2 · H at Dmin+2.0), S = 10/H_m)
    let g = st.layers[1].curve.sorted { $0.logE < $1.logE }
    let dmin = g.map(\.density).min()!
    func logH(at d: Double) -> Double {
        for (a, b) in zip(g, g.dropFirst()) where (a.density - d) * (b.density - d) <= 0 {
            return a.logE + (d - a.density) / (b.density - a.density) * (b.logE - a.logE)
        }
        return .nan
    }
    if film.isNegative {
        print(String(format: "  speed reference     published Log H Ref %.3f (meter formula would give %.3f)", st.greyCardLogH, log10(0.65 * 12.5 / Double(st.iso))))
    } else {
        let hm = (logH(at: dmin + 0.2) + logH(at: dmin + 2.0)) / 2
        print(String(format: "  speed from curves   S = 10/H_m ≈ %.0f (box speed %d)", 10 / pow(10, hm), st.iso))
    }

    let mtfErr = sqrt(st.mtfData.reduce(0) { $0 + pow(st.mtf.response(cyclesPerMM: $1.x) - $1.y, 2) } / Double(st.mtfData.count))
    let f50 = (1...300).first { st.mtf.response(cyclesPerMM: Double($0)) < 0.5 } ?? 0
    let peak = (1...60).map { st.mtf.response(cyclesPerMM: Double($0)) }.max()!
    if let lm = st.layerMTF, let data = st.layerMTFData {
        let parts = (0..<3).map { l -> String in
            let e = sqrt(data[l].reduce(0) { $0 + pow(lm.response(layer: l, cyclesPerMM: $1.x) - $1.y, 2) } / Double(data[l].count))
            let f50 = (1...300).first { lm.response(layer: l, cyclesPerMM: Double($0)) < 0.5 } ?? 0
            return String(format: "%@ %.1f%% (50%% at %d)", ["R", "G", "B"][l], e * 100, f50)
        }
        print("  MTF per layer       rms error vs published R/G/B curves: " + parts.joined(separator: ", ") + " c/mm")
    } else {
        print(String(format: "  MTF model           rms error vs published curve %.1f%%; 50%% at %d c/mm; peak %.0f%%", mtfErr * 100, f50, peak * 100))
    }
    print(String(format: "  RGB→spectrum fit    worst CIELAB error, grid points inside sRGB: %.3f", SpectralUpsampler.shared.worstFitError))

    // Upsampling error measured *through the film*, on real ColorChecker spectra.
    let d65L = Spectral.daylight(cct: 6504)
    let d65Y = wl.indices.reduce(0.0) { $0 + d65L[$1] * SpectralTables.cmfY[$1] }
    var errs: [Double] = [], rows: [String] = []
    for (i, refl) in SpectralTables.colorChecker.enumerated() {
        var x = [0.0, 0, 0]
        for k in wl.indices { let c = Spectral.cmf(index: k); for j in 0..<3 { x[j] += refl[k] * d65L[k] * c[j] / d65Y } }
        let rgb = Spectral.xyzToSRGB * x
        let trueOut = film.develop(layerExposure: film.layerExposure(spectrum: refl))
        let upOut = film.develop(sceneRGB: rgb)
        let e = deltaE(labOfLinearSRGB(trueOut), labOfLinearSRGB(upOut))
        errs.append(e)
        let lab = labOfLinearSRGB(trueOut), labIn = labOfLinearSRGB(rgb)
        let name = SpectralTables.colorCheckerNames[i].padding(toLength: 14, withPad: " ", startingAt: 0)
        rows.append("  \(name) scene \(s8(rgb))  →  \(film.isNegative ? "print" : "slide") \(s8(trueOut))   " +
                    String(format: "L %4.0f→%4.0f  C %4.0f→%4.0f  h %4.0f→%4.0f   ΔE(upsampled) %.1f",
                           labIn[0], lab[0], hypot(labIn[1], labIn[2]), hypot(lab[1], lab[2]),
                           (atan2(labIn[2], labIn[1]) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360),
                           (atan2(lab[2], lab[1]) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360), e))
    }
    print(String(format: "  spectral upsampling vs real spectra, through the film (ColorChecker): mean ΔE %.2f, max %.2f",
                 errs.reduce(0, +) / Double(errs.count), errs.max()!))

    // Alternative: a 3×3 RGB→layer matrix trained on real reflectances (leave-one-out, so each
    // patch is predicted by a matrix that never saw it).
    var patchRGB: [[Double]] = [], patchH: [[Double]] = []
    for refl in SpectralTables.colorChecker {
        var x = [0.0, 0, 0]
        for k in wl.indices { let c = Spectral.cmf(index: k); for j in 0..<3 { x[j] += refl[k] * d65L[k] * c[j] / d65Y } }
        patchRGB.append(Spectral.xyzToSRGB * x)
        patchH.append(film.layerExposure(spectrum: refl))
    }
    var mErrs: [Double] = []
    for hold in patchRGB.indices {
        var ata = [[Double]](repeating: [0, 0, 0], count: 3), atb = [[Double]](repeating: [0, 0, 0], count: 3)
        for p in patchRGB.indices where p != hold {
            for i in 0..<3 { for j in 0..<3 { ata[i][j] += patchRGB[p][i] * patchRGB[p][j]; atb[i][j] += patchRGB[p][i] * patchH[p][j] } }
        }
        let inv = Mat3(ata).inverse
        let h = (0..<3).map { l in (0..<3).reduce(0.0) { acc, i in acc + (inv * atb.map { $0[l] })[i] * patchRGB[hold][i] } }
        let out = film.develop(layerExposure: h.map { max($0, 1e-6) })
        let truth = film.develop(layerExposure: patchH[hold])
        mErrs.append(deltaE(labOfLinearSRGB(out), labOfLinearSRGB(truth)))
    }
    print(String(format: "  3×3 matrix trained on ColorChecker (leave-one-out), same test:     mean ΔE %.2f, max %.2f",
                 mErrs.reduce(0, +) / Double(mErrs.count), mErrs.max()!))

    print("\nGREY SCALE  (stops from metered grey card → film visual density, film status density, output, a*/b* of the \(film.isNegative ? "print" : "slide"))")
    for stop in stride(from: -6.0, through: 4.0, by: 1.0) {
        let v = 0.18 * pow(2, stop)
        let a = film.dyeAmounts(forLogExposure: film.layerExposure(sceneRGB: [v, v, v]).map { log10($0) })
        let out = film.rgb(forDyes: a)
        let lab = labOfLinearSRGB(out)
        print(String(format: "  %+3.0f EV   Dv %.2f   status A %@   sRGB %@   a* %+5.1f  b* %+5.1f",
                     stop, film.visualDensity(dyes: a), f3(film.statusDensity(dyes: a), 2), s8(out), lab[1], lab[2]))
    }
    print("\nCOLORCHECKER  (measured spectra in daylight → \(st.name) → \(film.isNegative ? "print on " + (film.paperName ?? "") + (PaperLibrary.colorPaper(settings.printMedium ?? st.printPaper).isProjected && !film.isMonochrome ? ", xenon projection" : ", D50") : settings.viewing.label))")
    rows.forEach { print($0) }
    print(String(format: "\ncrystals per 35mm frame (estimate): %.1f billion", film.crystalsPerFrame / 1e9))

case "develop":
    guard args.count >= 2 else { usage() }
    let input = URL(fileURLWithPath: args[0]), output = URL(fileURLWithPath: args[1])
    let st = stock(option("--stock") ?? "kodak.kodachrome64")
    var s = DevelopSettings()
    if let v = option("--exposure").flatMap(Double.init) { s.exposure = v }
    if let v = option("--push").flatMap(Double.init) { s.push = v }
    if let v = option("--grain").flatMap(Double.init) { s.grain = v }
    if let v = option("--halation").flatMap(Double.init) { s.halation = v }
    if option("--wb") == "asshot" { s.whiteBalance = .asShot }
    if option("--view") == "projector" { s.viewing = .projector }
    if let p = option("--print") { s.printMedium = p == "2383" ? PaperStock.vision2383.id : PaperStock.enduraPremier.id }
    if let v = option("--format") { s.format = ["35": .mm35, "645": .mm645, "66": .mm66, "67": .mm67, "45": .in45][v] ?? .mm35 }
    let size = option("--size").flatMap(Int.init)

    let t0 = Date()
    let engine = try FilmEngine()
    let tEngine = Date()
    let src = try SourceImage(url: input)
    guard let scene = src.sceneImage(maxLongEdge: size, settings: s, filmBalance: st.balancedCCT) else { print("decode failed"); exit(1) }
    let long = Double(max(scene.extent.width, scene.extent.height))
    let film = CompiledFilm(stock: st, settings: s, pixelPitch: s.format.frameMM.long * 1000 / long,
                            exposureSeconds: src.filmExposureSeconds(filmISO: st.iso))
    let t1 = Date()
    let frame = try engine.develop(scene: scene, film: film)
    let t2 = Date()
    let fmt: ExportFormat = ["tif": .tiff16, "tiff": .tiff16, "heic": .heic][output.pathExtension.lowercased()] ?? .jpeg
    try engine.write(frame.image, to: output, format: fmt, colorSpace: .displayP3)
    print(String(format: "%@ %dx%d  pitch %.2f µm/px  engine init %.2fs  decode+compile %.2fs  develop %.2fs  write %.2fs",
                 src.isRAW ? "RAW" : "image", Int(frame.size.width), Int(frame.size.height), film.pixelPitch,
                 tEngine.timeIntervalSince(t0), t1.timeIntervalSince(tEngine), t2.timeIntervalSince(t1), Date().timeIntervalSince(t2)))
    if let fs = film.filmExposureSeconds {
        print(String(format: "film exposure %.4f s → reciprocity loss (log H) R %.3f G %.3f B %.3f", fs, film.reciprocityLoss[0], film.reciprocityLoss[1], film.reciprocityLoss[2]))
    }
    if let scopePath = option("--scope") {
        let sx = option("--scope-x").flatMap(Double.init) ?? 0.5, sy = option("--scope-y").flatMap(Double.init) ?? 0.5
        let img = try engine.microscope(frame, center: CGPoint(x: sx, y: sy), fieldMicrons: 40, size: 768)
        try engine.write(img, to: URL(fileURLWithPath: scopePath), format: .jpeg, colorSpace: .displayP3)
        print("microscope -> \(scopePath)")
    }

case "gamut":
    // How much of a RAW's scene colour lies outside sRGB, and what clamping costs.
    let engine = try FilmEngine()
    for path in args {
        let src = try SourceImage(url: URL(fileURLWithPath: path))
        var st = DevelopSettings(); st.whiteBalance = .asShot
        guard let img = src.sceneImage(maxLongEdge: 600, settings: st, filmBalance: 5500) else { continue }
        let w = Int(img.extent.width), h = Int(img.extent.height)
        var px = [Float](repeating: 0, count: w * h * 4)
        engine.ciContext.render(img, toBitmap: &px, rowBytes: w * 16, bounds: img.extent, format: .RGBAf, colorSpace: FilmEngine.linear)
        var out = 0, total = 0; var errs: [Double] = [], specErrs: [Double] = []
        let d65L = Spectral.daylight(cct: 6504)
        let d65Y = Spectral.wavelengths.indices.reduce(0.0) { $0 + d65L[$1] * SpectralTables.cmfY[$1] }
        for i in stride(from: 0, to: px.count, by: 4) {
            let c = [Double(px[i]), Double(px[i + 1]), Double(px[i + 2])]
            let m = c.max()!
            guard m > 0.002 else { continue }
            total += 1
            if c.min()! < -0.01 * m {
                out += 1
                let e = deltaE(labOfLinearSRGB(c.map { $0 / max(m, 1) }), labOfLinearSRGB(c.map { max(0, $0) / max(m, 1) }))
                errs.append(e)
                // colour of the reconstructed spectrum (the wide-gamut path) vs the scene colour
                let sp = SpectralUpsampler.shared.spectrum(srgb: c.map { $0 / max(m, 1) })
                var x = [0.0, 0, 0]
                for k in Spectral.wavelengths.indices { let cm = Spectral.cmf(index: k); for j in 0..<3 { x[j] += sp[k] * d65L[k] * cm[j] / d65Y } }
                specErrs.append(deltaE(Spectral.lab(x, white: d65), labOfLinearSRGB(c.map { $0 / max(m, 1) })))
            }
        }
        errs.sort(); specErrs.sort()
        if !specErrs.isEmpty {
            print(String(format: "   wide-gamut spectral path for the same pixels: median ΔE %.1f, 95th pct %.1f", specErrs[specErrs.count / 2], specErrs[specErrs.count * 95 / 100]))
        }
        print(String(format: "%@: %.1f%% of pixels outside sRGB; clamping error median ΔE %.1f, 95th pct %.1f",
                     (path as NSString).lastPathComponent, 100 * Double(out) / Double(max(total, 1)),
                     errs.isEmpty ? 0 : errs[errs.count / 2], errs.isEmpty ? 0 : errs[errs.count * 95 / 100]))
    }
    exit(0)

case "probe":
    let film = CompiledFilm(stock: stock("kodak.kodachrome64"), settings: DevelopSettings(), pixelPitch: 10)
    for c in [[0.18, 0.18, 0.18], [0.9, 0.9, 0.9], [0.99, 0.99, 0.99], [1, 1, 1], [1.5, 1.5, 1.5], [3, 3, 3], [0.9, 0.95, 1.0], [1.8, 1.9, 2.0], [0.97, 1.0, 0.98]] {
        let sp = SpectralUpsampler.shared.spectrum(rgb: c)
        let h = film.layerExposure(sceneRGB: c)
        print(String(format: "rgb %@  spectrum min %.3f max %.3f  H %@  out %@", f3(c, 2), sp.min()!, sp.max()!, f3(h.map { $0 * 0.18 }), s8(film.develop(sceneRGB: c))))
    }
    exit(0)

case "selftest":
    // GPU vs CPU: develop flat tiles (grain, MTF, halation off) and compare with the CPU model.
    let engine = try FilmEngine()
    var s = DevelopSettings()
    s.grain = 0; s.halation = 0; s.mtf = false
    var maxErr = 0.0
    for id in library.stocks.map(\.id) {
        let st = stock(id)
        let film = CompiledFilm(stock: st, settings: s, pixelPitch: 10)
        var colours: [[Double]] = SpectralTables.colorChecker.map { refl in
            var x = [0.0, 0, 0]
            let d = Spectral.daylight(cct: 6504)
            let ys = Spectral.wavelengths.indices.reduce(0.0) { $0 + d[$1] * SpectralTables.cmfY[$1] }
            for k in Spectral.wavelengths.indices { let c = Spectral.cmf(index: k); for j in 0..<3 { x[j] += refl[k] * d[k] * c[j] / ys } }
            return Spectral.xyzToSRGB * x
        }
        colours += [[2.5, 2.5, 2.5], [0.002, 0.002, 0.002], [1.4, 0.3, 0.05]]   // highlight, deep shadow, bright saturated
        var tiles = CIImage.empty()
        for (i, c) in colours.enumerated() {
            let tile = CIImage(color: CIColor(red: c[0], green: c[1], blue: c[2], alpha: 1, colorSpace: FilmEngine.linear)!)
                .cropped(to: CGRect(x: i * 8, y: 0, width: 8, height: 8))
            tiles = tile.composited(over: tiles)
        }
        let frame = try engine.develop(scene: tiles, film: film)
        var px = [Float](repeating: 0, count: colours.count * 8 * 8 * 4)
        engine.ciContext.render(frame.image, toBitmap: &px, rowBytes: colours.count * 8 * 16,
                                bounds: CGRect(x: 0, y: 0, width: colours.count * 8, height: 8), format: .RGBAf, colorSpace: FilmEngine.linear)
        var worst = 0.0
        for (i, c) in colours.enumerated() {
            let o = (4 * colours.count * 8 + i * 8 + 4) * 4
            let gpu = [Double(px[o]), Double(px[o + 1]), Double(px[o + 2])]
            let cpu = film.develop(sceneRGB: c)
            worst = max(worst, deltaE(labOfLinearSRGB(gpu), labOfLinearSRGB(cpu)))
        }
        maxErr = max(maxErr, worst)
        print(String(format: "%@: GPU vs CPU worst ΔE over %d tiles = %.3f", st.name, colours.count, worst))
    }
    print(maxErr < 1.0 ? "PASS" : "FAIL")
    exit(maxErr < 1.0 ? 0 : 1)

default:
    usage()
}
