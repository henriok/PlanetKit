import Foundation

/// A three-letter FAB classification: physical type, atmosphere type, biology type.
public struct FABCode: Hashable, Codable, Sendable, CustomStringConvertible {
    public let physical: Character
    public let atmosphere: Character
    public let biology: Character

    public init?(_ text: String) {
        let chars = Array(text.uppercased())
        guard chars.count == 3,
              "ABCDEFGHIJKLMQRSTUVW".contains(chars[0]),
              "ABCDEFGH".contains(chars[1]),
              "ABCDEFG".contains(chars[2]) else { return nil }
        physical = chars[0]; atmosphere = chars[1]; biology = chars[2]
    }

    public var description: String { String([physical, atmosphere, biology]) }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let code = FABCode(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid FAB code \(text)"))
        }
        self = code
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }

    public enum BodyKind: Sendable { case micro, solid, iceGiant, gasGiant, brownDwarf }

    public var kind: BodyKind {
        switch physical {
        case "M": .micro
        case "Q", "R": .iceGiant
        case "W": .brownDwarf
        case "S", "T", "U", "V": .gasGiant
        default: .solid
        }
    }

    public var isGiant: Bool { kind == .iceGiant || kind == .gasGiant || kind == .brownDwarf }

    /// Forbidden combinations from the FAB document. Returns a reason, or nil if allowed.
    public var violation: String? {
        if !isGiant && atmosphere == "F" { return "Solid and micro bodies cannot have a gas giant atmosphere (A:F)." }
        if isGiant && !"FG".contains(atmosphere) { return "Giants and brown dwarfs use A:F (or A:G for cloud chemistry)." }
        if physical == "M" && "AD".contains(atmosphere) { return "Micro bodies cannot hold thick air." }
        if "FJ".contains(physical) && atmosphere == "C" { return "A surface ocean requires some atmosphere." }
        return nil
    }
}
