import SwiftUI
import FilmCore

struct Inspector: View {
    @EnvironmentObject var model: AppModel
    @State private var chart = ChartKind.curves

    enum ChartKind: String, CaseIterable, Identifiable {
        case curves, spectral, mtf
        var id: String { rawValue }
        var label: String { switch self { case .curves: "Curves"; case .spectral: "Spectral"; case .mtf: "MTF" } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                stockHeader
                Divider().overlay(Theme.hairline)
                camera
                development
                emulsion
                scan
                HStack {
                    Spacer()
                    Button("Reset All") { model.resetSettings() }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.secondary)
                        .font(.system(size: 11))
                }
            }
            .padding(16)
        }
        .scrollIndicators(.never)
        .frame(width: 300)
        .background(Theme.panel)
    }

    // MARK: Stock

    private var stockHeader: some View {
        let st = model.stock
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(st.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Text("ISO \(st.iso)").font(Theme.mono).foregroundStyle(Theme.accent)
            }
            Text("\(st.manufacturer) · \(st.processName) \(st.process == .reversal ? "reversal" : (st.process == .blackAndWhite ? "black & white" : "negative")) · \(st.era)")
                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
            Text(st.notes).font(.system(size: 11)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)

            PillPicker(options: ChartKind.allCases, selection: $chart) { $0.label }
            Group {
                switch chart {
                case .curves:
                    if let film = model.film, film.stock.id == st.id { CurveChart(film: film) }
                    else { Text("Open an image to see the developed curves").font(.system(size: 10)).foregroundStyle(Theme.tertiary) }
                case .spectral: SpectralChart(stock: st)
                case .mtf: MTFChart(stock: st)
                }
            }
            .frame(height: 120)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.canvas))
            HStack(spacing: 10) {
                legend(0, "Red-sens. / cyan"); legend(1, "Green / magenta"); legend(2, "Blue / yellow")
            }
            .font(.system(size: 9))
            .foregroundStyle(Theme.tertiary)
            Text("Source: \(st.source)")
                .font(.system(size: 9)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func legend(_ i: Int, _ t: String) -> some View {
        HStack(spacing: 3) { Circle().fill(Theme.layerColors[i]).frame(width: 5, height: 5); Text(t) }
    }

    // MARK: Sections

    private var camera: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Exposure")
            FilmSlider(title: "Exposure", value: $model.settings.exposure, range: -3...3,
                       format: { String(format: "%+.1f EV", $0) })
            reciprocityInfo
            VStack(alignment: .leading, spacing: 4) {
                Text("White balance").font(.system(size: 12)).foregroundStyle(Theme.text)
                PillPicker(options: WhiteBalanceMode.allCases, selection: $model.settings.whiteBalance) { $0.label }
                Text(wbCaption).font(.system(size: 10)).foregroundStyle(Theme.tertiary)
            }
            if model.settings.whiteBalance == .custom {
                FilmSlider(title: "Temperature", value: $model.settings.temperature, range: 2500...10000, step: 50,
                           defaultValue: 5500, format: { "\(Int($0)) K" })
                FilmSlider(title: "Tint", value: $model.settings.tint, range: -100...100, step: 1,
                           format: { String(format: "%+.0f", $0) })
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Format").font(.system(size: 12)).foregroundStyle(Theme.text)
                PillPicker(options: FilmFormat.allCases, selection: $model.settings.format) { $0.label }
                Text("Sets the physical size of the frame — larger formats show finer grain and less halation.")
                    .font(.system(size: 10)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var reciprocityInfo: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(isOn: $model.settings.reciprocity) {
                Text("Reciprocity failure").font(.system(size: 12)).foregroundStyle(Theme.text)
            }
            .toggleStyle(.switch).controlSize(.mini).tint(Theme.accent)
            if let film = model.film, let t = film.filmExposureSeconds {
                let loss = film.reciprocityLoss
                let stops = (loss.reduce(0, +) / 3) / 0.30103
                Text(String(format: "Film shutter ≈ %@ at ISO %d", Self.shutter(t), model.stock.iso) +
                     (stops > 0.02 ? String(format: " → %.1f stop under, R/G/B loss %.2f/%.2f/%.2f log H", stops, loss[0], loss[1], loss[2]) : " → no failure"))
                    .font(.system(size: 10)).foregroundStyle(stops > 0.02 ? Theme.accent : Theme.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.stock.reciprocity.isBeyondData(seconds: t) {
                    let ref = model.stock.reciprocity.lastPublishedSeconds
                    let endsClean = model.stock.reciprocity.points.last?.loss.allSatisfy { $0 == 0 } ?? true
                    Text(endsClean ? "Longer than the data sheet covers (\(Self.shutter(ref))) — no failure simulated beyond it."
                                   : "Beyond the data sheet's last point (\(Self.shutter(ref))) — extrapolated" + (t > ref * 10 ? ", capped at \(Self.shutter(ref * 10))." : "."))
                        .font(.system(size: 10)).foregroundStyle(Color.orange).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("No shutter time in this file's metadata.").font(.system(size: 10)).foregroundStyle(Theme.tertiary)
            }
            Text(model.stock.reciprocity.note).font(.system(size: 10)).foregroundStyle(Theme.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func shutter(_ t: Double) -> String {
        t >= 0.5 ? String(format: "%.1f s", t) : "1/\(Int((1 / t).rounded())) s"
    }

    private var wbCaption: String {
        switch model.settings.whiteBalance {
        case .film: "Balanced for \(Int(model.stock.balancedCCT)) K daylight, like the real film. Tungsten goes warm, shade goes blue."
        case .asShot: "Uses the camera's white balance."
        case .custom: "Light source temperature for the RAW decode."
        }
    }

    private var development: some View {
        let pp = model.stock.pushPull
        let rated = Double(model.stock.iso) * pow(2, model.settings.push * pp.speedPerStop)
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Development", trailing: model.stock.processName)
            if pp.maxStops > pp.minStops {
                FilmSlider(title: "Push / Pull", value: $model.settings.push, range: pp.minStops...pp.maxStops,
                           step: model.stock.pushSets == nil ? 0.5 : nil,
                           format: { abs($0) < 0.01 ? "Normal" : String(format: "%+.2f stop", $0) })
            }
            if let label = model.film?.developmentLabel {
                Text("Published development: \(label)").font(.system(size: 10)).foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Effective speed ISO \(Int(rated.rounded())). \(pp.note)")
                .font(.system(size: 10)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var emulsion: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Emulsion", trailing: "RMS \(Int(model.stock.rmsGranularity))")
            FilmSlider(title: "Grain", value: $model.settings.grain, range: 0...3, defaultValue: 1,
                       format: { String(format: "%.2f×", $0) })
            FilmSlider(title: "Halation (estimate)", value: $model.settings.halation, range: 0...6, defaultValue: 1,
                       format: { String(format: "%.2f×", $0) })
            FilmSlider(title: "Interimage (estimate)", value: $model.settings.interimage, range: 0...2, defaultValue: 1,
                       format: { String(format: "%.2f×", $0) })
            Toggle(isOn: $model.settings.mtf) {
                Text("Sharpness from published MTF").font(.system(size: 12)).foregroundStyle(Theme.text)
            }
            .toggleStyle(.switch).controlSize(.mini).tint(Theme.accent)
            Text("Optical spread in the emulsion plus the K-14 development edge effect (MTF peak \(Int((1...60).map { model.stock.mtf.response(cyclesPerMM: Double($0)) }.max()! * 100))%).")
                .font(.system(size: 10)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var scan: some View {
        switch model.stock.process {
        case .negative: printSection
        case .blackAndWhite: bwPrintSection
        case .reversal: slideViewing
        }
    }

    private var bwPrintSection: some View {
        let names = ["00", "0", "1", "2", "3", "4", "5"]
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Print", trailing: PaperLibrary.paper(model.stock.printPaper).name)
            Text("Enlarged onto \(PaperLibrary.paper(model.stock.printPaper).name), exposed so the metered grey card prints at the aim density. Contrast uses Ilford's published curve for each Multigrade filter.")
                .font(.system(size: 10)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
            FilmSlider(title: "Multigrade filter", value: $model.settings.paperGrade, range: -1...5, step: 0.5, defaultValue: 2,
                       format: { g in
                           let i = Int((g + 1).rounded(.down))
                           return g.truncatingRemainder(dividingBy: 1) == 0 ? "grade \(names[i])" : "grade \(names[i])½"
                       })
            FilmSlider(title: "Print exposure", value: $model.settings.scanExposure, range: -1.5...1.5,
                       format: { String(format: "%+.2f stop", $0) })
        }
    }

    private var slideViewing: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Viewing & scan")
            PillPicker(options: ViewingMode.allCases, selection: $model.settings.viewing) { $0.label }
            Text(model.settings.viewing == .lightbox ? "5000 K lightbox, eye fully adapted (the viewing condition on Kodak and Fuji sheets)." : "Tungsten projection in a dark room; eye ~90% adapted (estimate).")
                .font(.system(size: 10)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
            FilmSlider(title: "Scan exposure", value: $model.settings.scanExposure, range: -2...2,
                       format: { String(format: "%+.2f EV", $0) })
            FilmSlider(title: "Warmth", value: $model.settings.scanWarmth, range: -1...1)
            FilmSlider(title: "Tint", value: $model.settings.scanTint, range: -1...1)
            FilmSlider(title: "Flare", value: $model.settings.scanFlare, range: 0...1.5, defaultValue: 0.15,
                       format: { String(format: "%.2f%%", $0) })
            Toggle(isOn: $model.settings.autoBalance) {
                Text("Neutralise grey card (scanner auto-balance)").font(.system(size: 12)).foregroundStyle(Theme.text)
            }
            .toggleStyle(.switch).controlSize(.mini).tint(Theme.accent)
        }
    }

    private var medium: PaperStock { PaperLibrary.colorPaper(model.settings.printMedium ?? model.stock.printPaper) }
    private var mediumBinding: Binding<PaperStock> {
        Binding(get: { medium }, set: { model.settings.printMedium = $0.id })
    }

    private var printSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Print", trailing: medium.name)
            PillPicker(options: PaperLibrary.color, selection: mediumBinding) { $0.isProjected ? "2383 projection" : "ENDURA paper" }
            Text(medium.isProjected
                 ? "Printed onto KODAK VISION 2383 release-print film with a 3200 K printer, timed so the metered grey hits the Laboratory Aim Density, and projected with a xenon lamp — the cinema print look."
                 : "Optically printed on \(medium.name) with a 3200 K printer lamp, grey-balanced like a lab so the metered grey card prints neutral, viewed under D50.")
                .font(.system(size: 10)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
            FilmSlider(title: "Print exposure", value: $model.settings.scanExposure, range: -1.5...1.5,
                       format: { String(format: "%+.2f stop", $0) })
            FilmSlider(title: "Filtration: warmth", value: $model.settings.scanWarmth, range: -1...1)
            FilmSlider(title: "Filtration: magenta", value: $model.settings.scanTint, range: -1...1)
            FilmSlider(title: medium.isProjected ? "Screen flare" : "Print surface flare", value: $model.settings.scanFlare, range: 0...1.5, defaultValue: 0.15,
                       format: { String(format: "%.2f%%", $0) })
        }
    }
}
