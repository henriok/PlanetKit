import Foundation

/// Approximate Harvard temperature class (O/B/A/F/G/K/M plus subclass) from
/// effective temperature (#27).
///
/// This is a temperature class only: it does not give a full MK spectral type,
/// a luminosity class, or a white-dwarf class (DA/DB depend on atmospheric
/// composition). Anchors are main-sequence effective temperatures, rounded
/// from Pecaut & Mamajek (2013, version 2022); subclasses are interpolated in
/// log T and rounded to 0.5. Outside 2400–41 400 K the class is unknown (`nil`).
public struct TemperatureClass: Sendable, Equatable, Codable, CustomStringConvertible {
    /// "O", "B", "A", "F", "G", "K" or "M".
    public var letter: String
    /// 0 (hottest) … 9.5 (coolest) within the letter.
    public var subclass: Double

    public var description: String {
        subclass == subclass.rounded() ? "\(letter)\(Int(subclass))" : "\(letter)\(subclass)"
    }

    /// Version of the anchor table; bump when it changes.
    public static let tableVersion = 1

    /// (letter, subclass, Teff K), hottest first.
    static let anchors: [(String, Double, Double)] = [
        ("O", 5, 41_400), ("B", 0, 31_400), ("B", 5, 15_700), ("B", 8, 12_500), ("A", 0, 9_700), ("A", 2, 8_840),
        ("A", 5, 8_080), ("F", 0, 7_220), ("F", 2, 6_810), ("F", 5, 6_510), ("F", 8, 6_170), ("G", 0, 5_920),
        ("G", 2, 5_770), ("G", 5, 5_660), ("G", 8, 5_490), ("K", 0, 5_280), ("K", 2, 5_040), ("K", 5, 4_450),
        ("M", 0, 3_850), ("M", 2, 3_560), ("M", 5, 3_060), ("M", 9.5, 2_400)
    ]
    static let letters = ["O", "B", "A", "F", "G", "K", "M"]

    /// The class for an effective temperature, or `nil` outside the table.
    public init?(temperatureK t: Double) {
        let a = Self.anchors
        guard t.isFinite, t <= a[0].2, t >= a[a.count - 1].2 else { return nil }
        // Continuous position: letter index * 10 + subclass.
        func pos(_ e: (String, Double, Double)) -> Double { Double(Self.letters.firstIndex(of: e.0)!) * 10 + e.1 }
        var p = pos(a[a.count - 1])
        for i in 0..<(a.count - 1) where t <= a[i].2 && t >= a[i + 1].2 {
            let f = log(a[i].2 / t) / log(a[i].2 / a[i + 1].2)
            p = pos(a[i]) + f * (pos(a[i + 1]) - pos(a[i]))
            break
        }
        let half = (p * 2).rounded() / 2
        var li = min(Int(half / 10), Self.letters.count - 1)
        var sub = half - Double(li) * 10
        if sub >= 10 { li += 1; sub -= 10 }
        letter = Self.letters[li]
        subclass = sub
    }
}
