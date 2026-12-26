import Foundation

/// A three-letter FAB classification: physical type, atmosphere type, biology type.
/// See the FAB classification document; rules live in `FABCode+Rules.swift`.
public struct FABCode: Hashable, Codable, Sendable, CustomStringConvertible {
    /// Physical class letter (size and kind).
    public let physical: Character
    /// Atmosphere letter.
    public let atmosphere: Character
    /// Biology letter.
    public let biology: Character

    /// Letters valid as the physical class.
    public static let physicalLetters = "ABCDEFGHIJKLMNOQRSTUVW"
    /// Letters valid as the atmosphere.
    public static let atmosphereLetters = "ABCDEFGH"
    /// Letters valid as the biology.
    public static let biologyLetters = "ABCDEFG"
    /// Reserved F letters: P belts and swarms (populations), X–Z megastructures. Not planets.
    public static let reservedPhysicalLetters = "PXYZ"

    /// Why a FAB code did not parse.
    public enum ParseError: Error, Equatable, Sendable, CustomStringConvertible {
        /// Not three letters; the length found.
        case wrongLength(Int)
        /// A physical letter reserved by the document.
        case reservedPhysical(Character)
        /// Not a physical class letter.
        case unknownPhysical(Character)
        /// Not an atmosphere letter.
        case unknownAtmosphere(Character)
        /// Not a biology letter.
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

    /// Parses a code such as "FAC"; nil when invalid (`parse` says why).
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
    public enum SizeClass: Sendable {
        /// Small airless bodies (asteroids, small moons).
        case micro
        /// Mercury- to Mars-sized worlds.
        case mini
        /// Earth-sized worlds.
        case mid
        /// Super-Earths.
        case superEarth
        /// Still-forming protoplanets (N–O).
        case protoplanet
        /// Ice giants (Uranus, Neptune).
        case iceGiant
        /// Gas giants (Jupiter, Saturn).
        case gasGiant
        /// Super-Jupiters.
        case superGas
        /// Brown dwarfs.
        case brownDwarf
    }

    /// Size block of the physical letter.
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

    /// How the body is rendered.
    public enum BodyKind: Sendable {
        /// Small body rendered as a lumpy rock.
        case micro
        /// Rocky or icy planet with terrain.
        case solid
        /// Banded ice giant.
        case iceGiant
        /// Banded gas giant.
        case gasGiant
        /// Glowing brown dwarf.
        case brownDwarf
    }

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

    /// Ice giant, gas giant or brown dwarf.
    public var isGiant: Bool { kind == .iceGiant || kind == .gasGiant || kind == .brownDwarf }

    /// Unstabilised, self-glowing young body (F:N or F:O).
    public var isProtoplanet: Bool { sizeClass == .protoplanet }
}
