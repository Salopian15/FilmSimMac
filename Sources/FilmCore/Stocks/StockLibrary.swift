import Foundation

/// Registry of film stocks.
///
/// Built-in stocks are listed in `builtIn`. Users can drop additional `.json` stock files
/// (the same schema as `FilmStock`, e.g. produced with `filmsim-cli --export-stock`) into
/// `~/Library/Application Support/FilmSim/Stocks/` and they appear in the picker.
public enum StockLibrary {
    public static let builtIn: [FilmStock] = [
        .kodachrome25, .kodachrome64, .kodachrome200,
        .velvia50, .velvia100, .provia100f, .astia100f, .ektachromeE100,
        .ektachromeE100VS, .ektachromeE100G,
        .portra160, .portra400, .portra800, .ektar100, .gold200, .ultramax400, .pro400h, .superia400,
        .vision3_50D, .vision3_250D, .vision3_200T, .vision3_500T, .vision3_50D_noRemjet, .vision3_500T_noRemjet,
        .trix400, .tmax100, .tmax400, .doubleX, .acros100,
        .hp5plus, .fp4plus, .panfplus, .delta100, .delta400, .delta3200,
    ]

    public static var userStockDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("FilmSim/Stocks", isDirectory: true)
    }

    public struct LoadResult: Sendable {
        public var stocks: [FilmStock]
        public var errors: [String]
    }

    public static func loadAll() -> LoadResult {
        var stocks = builtIn
        var errors: [String] = []
        let dir = userStockDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension.lowercased() == "json" {
            do {
                let stock = try decode(Data(contentsOf: url))
                try stock.validate()
                if let i = stocks.firstIndex(where: { $0.id == stock.id }) { stocks[i] = stock } else { stocks.append(stock) }
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return LoadResult(stocks: stocks, errors: errors)
    }

    public static func decode(_ data: Data) throws -> FilmStock {
        try JSONDecoder().decode(FilmStock.self, from: data)
    }

    public static func encode(_ stock: FilmStock) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(stock)
    }
}
