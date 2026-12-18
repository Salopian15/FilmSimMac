import SwiftUI
import FilmCore

private func label(_ ctx: GraphicsContext, _ s: String, _ p: CGPoint, _ c: Color = Theme.tertiary) {
    ctx.draw(Text(s).font(.system(size: 8.5)).foregroundColor(c), at: p)
}

/// Published Status A characteristic curves (after push/pull), relative to the metered grey card.
struct CurveChart: View {
    let film: CompiledFilm
    var body: some View {
        Canvas { ctx, size in
            let xr = film.isNegative ? (-3.0, 3.0) : (-3.0, 2.0), yr = (0.0, 4.0)
            func pt(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: (x - xr.0) / (xr.1 - xr.0) * size.width, y: size.height - (y - yr.0) / (yr.1 - yr.0) * size.height)
            }
            for gx in stride(from: xr.0, through: xr.1, by: 1.0) {
                var p = Path(); p.move(to: pt(gx, 0)); p.addLine(to: pt(gx, 4))
                ctx.stroke(p, with: .color(Theme.hairline), lineWidth: 1)
            }
            for gy in stride(from: 1.0, through: 3.0, by: 1.0) {
                var p = Path(); p.move(to: pt(xr.0, gy)); p.addLine(to: pt(xr.1, gy))
                ctx.stroke(p, with: .color(Theme.hairline), lineWidth: 1)
            }
            var grey = Path(); grey.move(to: pt(0, 0)); grey.addLine(to: pt(0, 4))
            ctx.stroke(grey, with: .color(Theme.accent.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            let n = CompiledFilm.lutSize
            for c in 0..<3 {
                var p = Path(), started = false
                for i in stride(from: 0, to: n, by: 4) {
                    let x = CompiledFilm.lutLogMin + (CompiledFilm.lutLogMax - CompiledFilm.lutLogMin) * Double(i) / Double(n - 1)
                    guard x >= xr.0, x <= xr.1 else { continue }
                    let q = pt(x, film.statusCurves[c][i])
                    started ? p.addLine(to: q) : p.move(to: q); started = true
                }
                ctx.stroke(p, with: .color(Theme.layerColors[c].opacity(0.9)), lineWidth: 1.5)
            }
            label(ctx, film.isMonochrome ? "Diffuse visual" : (film.stock.densitometry == .statusM ? "Status M" : "Status A"), CGPoint(x: 26, y: 8))
            label(ctx, "log H (rel.)", CGPoint(x: size.width - 26, y: size.height - 8))
            label(ctx, "grey card", CGPoint(x: pt(0, 0).x + 22, y: 8), Theme.accent.opacity(0.7))
        }
    }
}

/// Published spectral sensitivities (solid, normalised) and dye densities (dashed).
struct SpectralChart: View {
    let stock: FilmStock
    var body: some View {
        Canvas { ctx, size in
            let wl = Spectral.wavelengths
            func pt(_ i: Int, _ v: Double) -> CGPoint {
                CGPoint(x: Double(i) / Double(wl.count - 1) * size.width, y: size.height - 5 - v * (size.height - 16))
            }
            let strip = CGRect(x: 0, y: size.height - 3, width: size.width, height: 3)
            ctx.fill(Path(strip), with: .linearGradient(
                Gradient(colors: [.purple, .blue, .cyan, .green, .yellow, .orange, .red, Color(red: 0.4, green: 0, blue: 0)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
            let dyes = stock.layers.map { Spectral.resample($0.dyeDensity) }
            let dyeMax = dyes.flatMap { $0 }.max() ?? 1
            for c in 0..<3 {
                let s = Spectral.sensitivity(fromLog: stock.layers[c].logSensitivity)
                let sm = s.max() ?? 1
                var ps = Path(), pd = Path()
                for i in wl.indices {
                    let a = pt(i, s[i] / sm), b = pt(i, dyes[c][i] / dyeMax)
                    i == 0 ? ps.move(to: a) : ps.addLine(to: a)
                    i == 0 ? pd.move(to: b) : pd.addLine(to: b)
                }
                ctx.stroke(ps, with: .color(Theme.layerColors[c]), lineWidth: 1.5)
                ctx.stroke(pd, with: .color(Theme.layerColors[c].opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            label(ctx, "380", CGPoint(x: 10, y: 6)); label(ctx, "730 nm", CGPoint(x: size.width - 18, y: 6))
            label(ctx, "— sensitivity   - - dye density", CGPoint(x: size.width / 2, y: 6))
        }
    }
}

/// Published MTF points (dots) and the fitted optical × adjacency model (line), log–log.
struct MTFChart: View {
    let stock: FilmStock
    var body: some View {
        Canvas { ctx, size in
            let fx = (log10(1.0), log10(200.0)), ry = (log10(0.05), log10(1.6))
            func pt(_ f: Double, _ r: Double) -> CGPoint {
                CGPoint(x: (log10(f) - fx.0) / (fx.1 - fx.0) * size.width,
                        y: size.height - (log10(max(r, 0.05)) - ry.0) / (ry.1 - ry.0) * size.height)
            }
            for f in [1.0, 10, 100] {
                var p = Path(); p.move(to: pt(f, 0.05)); p.addLine(to: pt(f, 1.6))
                ctx.stroke(p, with: .color(Theme.hairline), lineWidth: 1)
                label(ctx, "\(Int(f))", CGPoint(x: pt(f, 0.05).x + 6, y: size.height - 7))
            }
            var hundred = Path(); hundred.move(to: pt(1, 1)); hundred.addLine(to: pt(200, 1))
            ctx.stroke(hundred, with: .color(Theme.accent.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            label(ctx, "100%", CGPoint(x: 14, y: pt(1, 1).y - 7), Theme.accent.opacity(0.7))
            func curve(_ r: (Double) -> Double) -> Path {
                var p = Path()
                for i in 0...120 {
                    let f = pow(10, fx.0 + (fx.1 - fx.0) * Double(i) / 120)
                    let q = pt(f, r(f))
                    i == 0 ? p.move(to: q) : p.addLine(to: q)
                }
                return p
            }
            if let lm = stock.layerMTF, let data = stock.layerMTFData {
                for l in 0..<3 {
                    ctx.stroke(curve { lm.response(layer: l, cyclesPerMM: $0) }, with: .color(Theme.layerColors[l]), lineWidth: 1.3)
                    for d in data[l] where d.x >= 1 {
                        let q = pt(d.x, d.y)
                        ctx.fill(Path(ellipseIn: CGRect(x: q.x - 1.3, y: q.y - 1.3, width: 2.6, height: 2.6)), with: .color(Theme.layerColors[l].opacity(0.55)))
                    }
                }
            } else {
                ctx.stroke(curve { stock.mtf.response(cyclesPerMM: $0) }, with: .color(Theme.text.opacity(0.8)), lineWidth: 1.5)
                for d in stock.mtfData {
                    let q = pt(d.x, d.y)
                    ctx.fill(Path(ellipseIn: CGRect(x: q.x - 1.8, y: q.y - 1.8, width: 3.6, height: 3.6)), with: .color(Theme.accent))
                }
            }
            label(ctx, "cycles/mm", CGPoint(x: size.width - 24, y: size.height - 18))
            label(ctx, "• Kodak E-55   — model", CGPoint(x: size.width - 52, y: 8))
        }
    }
}
