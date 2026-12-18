import SwiftUI
import FilmCore

/// The film picker: a strip of film boxes along the bottom of the window.
struct StockStrip: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach([FilmProcess.reversal, .negative, .blackAndWhite], id: \.self) { process in
                    let group = model.stocks.filter { $0.process == process }
                    if !group.isEmpty {
                        Text(process == .reversal ? "SLIDE" : (process == .negative ? "NEGATIVE" : "B&W"))
                            .font(.system(size: 9, weight: .bold)).tracking(1.5)
                            .foregroundStyle(Theme.tertiary)
                            .rotationEffect(.degrees(-90))
                            .fixedSize()
                            .frame(width: 14)
                        ForEach(group) { stock in
                            StockCard(stock: stock, selected: stock.id == model.stockID)
                                .onTapGesture { model.stockID = stock.id }
                        }
                    }
                }
                AddStockCard()
                    .onTapGesture { model.revealStocksFolder() }
                    .help("Film stocks are JSON files. Opens the stocks folder with a template; add a file and choose Film ▸ Reload Stocks.")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(height: 128)
        .background(Theme.panel)
    }
}

struct StockCard: View {
    let stock: FilmStock
    let selected: Bool

    var body: some View {
        let primary = Color(hex: stock.appearance.primary)
        let secondary = Color(hex: stock.appearance.secondary)
        let ink = Color(hex: stock.appearance.ink)
        VStack(spacing: 0) {
            // The "box": two-tone band with the speed
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [primary, primary], startPoint: .top, endPoint: .bottom)
                Rectangle().fill(secondary).frame(height: 14).frame(maxHeight: .infinity, alignment: .bottom)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(stock.iso)").font(.system(size: 26, weight: .black, design: .rounded))
                    Text(stock.process == .reversal ? "SLIDE" : (stock.process == .negative ? "NEG" : "B&W")).font(.system(size: 7, weight: .bold)).tracking(1)
                }
                .foregroundStyle(ink)
                .padding(.leading, 8)
                .padding(.bottom, 16)
            }
            .frame(height: 56)
            VStack(alignment: .leading, spacing: 1) {
                Text(stock.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text("\(stock.processName) · \(stock.era)").font(.system(size: 9)).foregroundStyle(Theme.tertiary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Theme.raised)
        }
        .frame(width: 128)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Theme.accent : Theme.hairline, lineWidth: selected ? 2 : 1))
        .shadow(color: .black.opacity(0.4), radius: selected ? 6 : 2, y: 2)
        .scaleEffect(selected ? 1.0 : 0.97)
        .animation(.easeOut(duration: 0.15), value: selected)
        .contentShape(Rectangle())
    }
}

struct AddStockCard: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "plus").font(.system(size: 18, weight: .light))
            Text("Add stock").font(.system(size: 10))
        }
        .foregroundStyle(Theme.tertiary)
        .frame(width: 92, height: 92)
        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .contentShape(Rectangle())
    }
}
