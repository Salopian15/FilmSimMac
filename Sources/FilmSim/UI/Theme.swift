import SwiftUI

enum Theme {
    static let window = Color(red: 0.067, green: 0.067, blue: 0.071)
    static let canvas = Color(red: 0.045, green: 0.045, blue: 0.05)
    static let panel = Color(red: 0.095, green: 0.095, blue: 0.10)
    static let raised = Color(red: 0.14, green: 0.14, blue: 0.15)
    static let hairline = Color.white.opacity(0.08)
    static let text = Color.white.opacity(0.92)
    static let secondary = Color.white.opacity(0.55)
    static let tertiary = Color.white.opacity(0.32)
    static let accent = Color(red: 0.96, green: 0.66, blue: 0.24)
    static let layerColors: [Color] = [
        Color(red: 0.95, green: 0.33, blue: 0.30),
        Color(red: 0.35, green: 0.82, blue: 0.45),
        Color(red: 0.35, green: 0.55, blue: 1.0),
    ]
    static let mono = Font.system(size: 11, weight: .medium, design: .monospaced)
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x888888
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// Small-caps section header used in the inspector.
struct SectionHeader: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(Theme.secondary)
            Spacer()
            if let trailing {
                Text(trailing).font(Theme.mono).foregroundStyle(Theme.tertiary)
            }
        }
        .padding(.top, 6)
    }
}

/// Labelled slider with a value readout; double-click the label to reset.
struct FilmSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var defaultValue: Double = 0
    var format: (Double) -> String = { String(format: "%+.2f", $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.system(size: 12)).foregroundStyle(Theme.text)
                Spacer()
                Text(format(value))
                    .font(Theme.mono)
                    .foregroundStyle(abs(value - defaultValue) < 1e-6 ? Theme.tertiary : Theme.accent)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { value = defaultValue }
            .help("Double-click to reset")
            if let step {
                Slider(value: $value, in: range, step: step)
            } else {
                Slider(value: $value, in: range)
            }
        }
        .controlSize(.small)
        .tint(Theme.accent)
    }
}

struct PillPicker<T: Hashable & Identifiable>: View {
    let options: [T]
    @Binding var selection: T
    let label: (T) -> String
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { o in
                let on = o == selection
                Text(label(o))
                    .font(.system(size: 11, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? Color.black : Theme.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(on ? Theme.accent : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { selection = o }
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.raised))
    }
}
