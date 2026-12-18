import SwiftUI
import FilmCore

/// Grain Microscope window: either every crystal / dye cloud in a few tens of microns of film,
/// or a 1:1 loupe of the full-resolution develop.
struct MicroscopeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
            ZStack {
                Color.black
                if let img = model.scopeImage {
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .interpolation(model.scopeMode == .loupe ? .none : .high)
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(model.scopeMode == .crystals ? AnyShape(Circle()) : AnyShape(Rectangle()))
                        .padding(model.scopeMode == .crystals ? 18 : 0)
                } else {
                    Text(model.source == nil ? "Open an image first" : "Click the photo to place the microscope")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        if model.scopeMode == .crystals && model.scopeImage != nil {
                            scaleBar(disc: min(geo.size.width, geo.size.height) - 36)
                        }
                        Spacer()
                        if model.scopeBusy { ProgressView().controlSize(.small) }
                    }
                }
                .padding(12)
            }
            }
            .frame(width: 460, height: 460)

            VStack(alignment: .leading, spacing: 10) {
                PillPicker(options: ScopeMode.allCases, selection: $model.scopeMode) { $0.label }
                if model.scopeMode == .crystals {
                    FilmSlider(title: "Field of view", value: $model.scopeField, range: 10...160, defaultValue: 40,
                               format: { String(format: "%.0f µm", $0) })
                    if let film = model.film {
                        let field = model.scopeField * model.scopeField
                        let inView = film.crystalDensity.reduce(0, +) * field
                        stat("Crystals in view", String(format: "%.0f", inView))
                        stat("Crystals in this frame", String(format: "%.1f billion", film.crystalsPerFrame / 1e9))
                        stat("Mean crystal size", film.crystalRadius.map { String(format: "%.2f", $0 * 2) }.joined(separator: " / ") + " µm")
                    }
                    Text(model.stock.process == .negative
                         ? "The negative itself — dye clouds on the orange masked base, before printing. Click or drag on the photo to move the film under the lens."
                         : "Each dye cloud forms around a silver-halide crystal that survived the first developer. Click or drag on the photo to move the slide under the lens.")
                        .font(.system(size: 10)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
                } else {
                    FilmSlider(title: "Magnification", value: $model.loupeZoom, range: 1...8, step: 1, defaultValue: 2,
                               format: { String(format: "%.0f×", $0) })
                    Text("Full-resolution develop of the area under the cursor, with exactly the grain the export will have.")
                        .font(.system(size: 10)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .background(Theme.panel)
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.window)
        .preferredColorScheme(.dark)
        .onAppear { model.scopeVisible = true }
        .onDisappear { model.scopeVisible = false }
    }

    /// 10 µm bar, scaled to the rendered disc.
    private func scaleBar(disc: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Rectangle().fill(Color.white).frame(width: max(4, disc * 10 / model.scopeField), height: 2)
            Text("10 µm").font(.system(size: 9, weight: .medium)).foregroundStyle(.white)
        }
    }

    private func stat(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            Spacer()
            Text(v).font(Theme.mono).foregroundStyle(Theme.text)
        }
    }
}
