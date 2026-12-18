import SwiftUI
import UniformTypeIdentifiers
import FilmCore

/// The image area: shows the developed frame, handles drag & drop, compare and focus picking.
struct CanvasView: View {
    @EnvironmentObject var model: AppModel
    @State private var dropTargeted = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.canvas
                if let img = model.showOriginal ? (model.original ?? model.developed) : model.developed {
                    let fit = fitRect(CGSize(width: img.width, height: img.height), in: geo.size.insetBy(28))
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: fit.width, height: fit.height)
                        .shadow(color: .black.opacity(0.6), radius: 18, y: 6)
                        .overlay(alignment: .topLeading) { focusMarker(in: fit) }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            guard model.scopeVisible else { return }
                            model.focusPoint = CGPoint(x: min(max(v.location.x / fit.width, 0), 1),
                                                       y: min(max(v.location.y / fit.height, 0), 1))
                        })
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                } else if model.source == nil {
                    EmptyState()
                }
                overlays
            }
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6])).padding(10)
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first else { return false }
            model.open(u)
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    @ViewBuilder private func focusMarker(in size: CGSize) -> some View {
        if model.scopeVisible {
            let p = CGPoint(x: model.focusPoint.x * size.width, y: model.focusPoint.y * size.height)
            ZStack {
                Circle().stroke(Color.white, lineWidth: 1.5).frame(width: 26, height: 26)
                Circle().stroke(Color.black.opacity(0.6), lineWidth: 1).frame(width: 29, height: 29)
                Rectangle().fill(Color.white).frame(width: 1, height: 8)
                Rectangle().fill(Color.white).frame(width: 8, height: 1)
            }
            .position(p)
            .allowsHitTesting(false)
        }
    }

    private var overlays: some View {
        VStack {
            HStack {
                if model.showOriginal && model.developed != nil {
                    badge("DIGITAL — before film", color: .white)
                }
                Spacer()
            }
            Spacer()
            HStack(alignment: .bottom) {
                if model.isDeveloping || model.exportProgress != nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(model.exportProgress ?? "Developing…").font(.system(size: 11)).foregroundStyle(Theme.text)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(.black.opacity(0.6)))
                }
                Spacer()
                if let film = model.film, let src = model.source {
                    Text(infoLine(film, src)).font(Theme.mono).foregroundStyle(Theme.tertiary)
                }
            }
        }
        .padding(14)
    }

    private func infoLine(_ film: CompiledFilm, _ src: SourceImage) -> String {
        let cam = src.cameraName.map { "\($0) · " } ?? ""
        return "\(cam)\(Int(src.pixelSize.width))×\(Int(src.pixelSize.height)) · \(film.settings.format.label) · " +
            String(format: "%.1fB crystals · %.0f ms", film.crystalsPerFrame / 1e9, model.lastDevelopTime * 1000)
    }

    private func badge(_ t: String, color: Color) -> some View {
        Text(t).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(.black.opacity(0.55)))
    }

    private func fitRect(_ img: CGSize, in box: CGSize) -> CGSize {
        let s = min(box.width / img.width, box.height / img.height)
        return CGSize(width: img.width * s, height: img.height * s)
    }
}

private extension CGSize {
    func insetBy(_ d: CGFloat) -> CGSize { CGSize(width: max(1, width - 2 * d), height: max(1, height - 2 * d)) }
}

struct EmptyState: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "film.stack").font(.system(size: 44, weight: .ultraLight)).foregroundStyle(Theme.tertiary)
            Text("Drop a RAW file to develop").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.text)
            Text("DNG, ProRAW, CR2/CR3, NEF, ARW, RAF and more — or any photo.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Button { model.openPanel() } label: {
                Text("Open…").padding(.horizontal, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .keyboardShortcut("o")
        }
    }
}
