import Foundation

/// A three-letter FAB classification: physical type, atmosphere type, biology type.
/// See the FAB classification document; rules live in `FABCode+Rules.swift`.
public struct FABCode: Hashable, Codable, Sendable, CustomStringConvertible {
    public let physical: Character
    public let atmosphere: Character
    public let biology: Character

    public static let physicalLetters = "ABCDEFGHIJKLMNOQRSTUVW"
    public static let atmosphereLetters = "ABCDEFGH"
    public static let biologyLetters = "ABCDEFG"
    /// Reserved F letters: P belts and swarms (populations), X–Z megastructures. Not planets.
    public static let reservedPhysicalLetters = "PXYZ"

    public enum ParseError: Error, Equatable, Sendable, CustomStringConvertible {
        case wrongLength(Int)
        case reservedPhysical(Character)
        case unknownPhysical(Character)
        case unknownAtmosphere(Character)
        case unknownBiology(Character)

        public var description: String {
            switch self {
            case .wrongLength(let n): "A FAB code has three letters, not \(n)."
            case .reservedPhysical(let c): "F:\(c) is reserved (P belts and swarms, X–Z megastructures), not a planet type."
            case .unknownPhysical(let c): "F:\(c) is not a physical type (A–O, Q–W)."
            case .unknownAtmosphere(let c): "A:\(c) is not an atmosphere type (A–H)."
            case .unknownBiology(let c): "B:\(c) is not a biology type (A–G)."
            }
        }
    }

    /// Parses a code, case-insensitively, with the reason when it fails.
    public static func parse(_ text: String) -> Result<FABCode, ParseError> {
        let chars = Array(text.trimmingCharacters(in: .whitespaces).uppercased())
        guard chars.count == 3 else { return .failure(.wrongLength(chars.count)) }
        if reservedPhysicalLetters.contains(chars[0]) { return .failure(.reservedPhysical(chars[0])) }
        guard physicalLetters.contains(chars[0]) else { return .failure(.unknownPhysical(chars[0])) }
        guard atmosphereLetters.contains(chars[1]) else { return .failure(.unknownAtmosphere(chars[1])) }
        guard biologyLetters.contains(chars[2]) else { return .failure(.unknownBiology(chars[2])) }
        return .success(FABCode(uncheckedPhysical: chars[0], atmosphere: chars[1], biology: chars[2]))
    }

    public init?(_ text: String) {
        guard case .success(let code) = Self.parse(text) else { return nil }
        self = code
    }

    private init(uncheckedPhysical p: Character, atmosphere a: Character, biology b: Character) {
        physical = p; atmosphere = a; biology = b
    }

    public var description: String { String([physical, atmosphere, biology]) }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        switch Self.parse(text) {
        case .success(let code): self = code
        case .failure(let error):
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid FAB code \(text): \(error)"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }

    /// Size block. Protoplanets (N–O) form their own block: the document says
    /// "proto beats size", so their eventual size lives in the note, not the code.
    public enum SizeClass: Sendable { case micro, mini, mid, superEarth, protoplanet, iceGiant, gasGiant, superGas, brownDwarf }

    public var sizeClass: SizeClass {
        switch physical {
        case "M": .micro
        case "A", "B", "C", "D": .mini
        case "E", "F", "G", "H": .mid
        case "I", "J", "K", "L": .superEarth
        case "N", "O": .protoplanet
        case "Q", "R": .iceGiant
        case "S", "T": .gasGiant
        case "U", "V": .superGas
        default: .brownDwarf
        }
    }

    public enum BodyKind: Sendable { case micro, solid, iceGiant, gasGiant, brownDwarf }

    /// Render kind. F:N (magma ocean) renders as a solid body with molten
    /// surface; F:O (accreting H/He envelope) renders as a gas giant.
    public var kind: BodyKind {
        switch sizeClass {
        case .micro: .micro
        case .mini, .mid, .superEarth: .solid
        case .protoplanet: physical == "N" ? .solid : .gasGiant
        case .iceGiant: .iceGiant
        case .gasGiant, .superGas: .gasGiant
        case .brownDwarf: .brownDwarf
        }
    }

    public var isGiant: Bool { kind == .iceGiant || kind == .gasGiant || kind == .brownDwarf }

    /// Unstabilised, self-glowing young body (F:N or F:O).
    public var isProtoplanet: Bool { sizeClass == .protoplanet }
}
