import SwiftUI
import AppKit
import FilmCore

@main
struct FilmSimApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window("FilmSim", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 980, minHeight: 640)
                .preferredColorScheme(.dark)
        }
        .windowToolbarStyle(.unifiedCompact)
        .commands { FilmCommands(model: model) }

        Window("Grain Microscope", id: "microscope") {
            MicroscopeView()
                .environmentObject(model)
        }
        .defaultSize(width: 420, height: 640)
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        _ = Updater.shared
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        // Debug: FILMSIM_SNAPSHOT=<dir> writes PNGs of the app's own windows after a delay.
        if let dir = ProcessInfo.processInfo.environment["FILMSIM_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                for (i, w) in NSApp.windows.enumerated() where w.isVisible {
                    guard let v = w.contentView?.superview ?? w.contentView,
                          let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/window\(i).png"))
                }
            }
        }
        #endif
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        if let u = urls.first { Task { @MainActor in AppModel.shared.open(u) } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct FilmCommands: Commands {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Updater.shared.checkForUpdates() }
                .disabled(!Updater.shared.available)
        }
        CommandGroup(replacing: .newItem) {
            Button("Open…") { model.openPanel() }.keyboardShortcut("o")
        }
        CommandGroup(after: .saveItem) {
            Button("Export…") { model.exportWithPanel() }
                .keyboardShortcut("e")
                .disabled(model.source == nil)
        }
        CommandMenu("Film") {
            Button(model.showOriginal ? "Show Film" : "Compare with Digital") { model.showOriginal.toggle() }
                .keyboardShortcut("\\", modifiers: [])
            Button("Grain Microscope") { openWindow(id: "microscope") }.keyboardShortcut("m", modifiers: [.command, .shift])
            Divider()
            Button("Reset Development") { model.resetSettings() }.keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
            Button("Reload Stocks") { model.reloadStocks() }
            Button("Show Stocks Folder") { model.revealStocksFolder() }
            Button("Save Current Stock as JSON…") { model.saveStockJSON() }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var showExport = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                CanvasView()
                Rectangle().fill(Theme.hairline).frame(height: 1)
                StockStrip()
            }
            Rectangle().fill(Theme.hairline).frame(width: 1)
            Inspector()
        }
        .background(Theme.window)
        .navigationTitle(model.source?.url.lastPathComponent ?? "FilmSim")
        .navigationSubtitle(model.stock.name)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { model.openPanel() } label: { Label("Open", systemImage: "folder") }
                    .help("Open a RAW file (⌘O)")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle(isOn: $model.showOriginal) { Label("Compare", systemImage: "rectangle.lefthalf.inset.filled") }
                    .help("Compare with the digital original (\\)")
                    .disabled(model.developed == nil)
                Button { openWindow(id: "microscope") } label: { Label("Microscope", systemImage: "circle.dotted.circle") }
                    .help("Grain Microscope (⇧⌘M)")
                Button { showExport = true } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .help("Export (⌘E)")
                    .disabled(model.source == nil)
            }
        }
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.environment["FILMSIM_SCOPE"] != nil { openWindow(id: "microscope") }
            if let id = ProcessInfo.processInfo.environment["FILMSIM_STOCK"] { model.stockID = id }
            if let f = ProcessInfo.processInfo.environment["FILMSIM_OPEN"] { model.open(URL(fileURLWithPath: f)) }
            #endif
        }
        .sheet(isPresented: $showExport) { ExportSheet(isPresented: $showExport) }
        .alert("FilmSim", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
}

struct ExportSheet: View {
    @EnvironmentObject var model: AppModel
    @Binding var isPresented: Bool
    @State private var sizeChoice = 0
    private let sizes: [(String, Int?)] = [("Full resolution", nil), ("6000 px", 6000), ("4096 px", 4096), ("2048 px", 2048)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export").font(.system(size: 15, weight: .semibold))
            Form {
                Picker("Format", selection: $model.exportOptions.format) {
                    ForEach(ExportFormat.allCases) { Text($0.label).tag($0) }
                }
                Picker("Colour space", selection: $model.exportOptions.colorSpace) {
                    ForEach(ExportColorSpace.allCases) { Text($0.label).tag($0) }
                }
                if model.exportOptions.format == .jpeg || model.exportOptions.format == .heic {
                    Slider(value: $model.exportOptions.quality, in: 0.6...1) {
                        Text("Quality \(Int(model.exportOptions.quality * 100))")
                    }
                }
                Picker("Size", selection: $sizeChoice) {
                    ForEach(sizes.indices, id: \.self) { Text(sizes[$0].0).tag($0) }
                }
            }
            Text("Grain, halation and emulsion scatter are computed at the physical film scale for the chosen size, so a smaller export is an optical reduction — not a resampled full-size image.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }.keyboardShortcut(.cancelAction)
                Button("Export…") {
                    model.exportOptions.longEdge = sizes[sizeChoice].1
                    isPresented = false
                    DispatchQueue.main.async { model.exportWithPanel() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
