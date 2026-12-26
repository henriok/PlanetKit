import Foundation

/// One result of checking a FAB code or a planet spec against the rules.
public struct FABFinding: Hashable, Sendable, CustomStringConvertible {
    /// How serious a finding is.
    public enum Severity: Int, Comparable, Sendable {
        /// Allowed, but worth knowing (for example a condition the code cannot express).
        case note
        /// Unlikely but allowed; the document asks for a sentence of lore.
        case unlikely
        /// Forbidden combination or invalid value.
        case error

        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    /// How serious it is.
    public let severity: Severity
    /// What is wrong, in English.
    public let message: String

    /// A finding.
    public init(_ severity: Severity, _ message: String) {
        self.severity = severity
        self.message = message
    }

    public var description: String { "\(severity): \(message)" }
}

public extension Array where Element == FABFinding {
    var errors: [FABFinding] { filter { $0.severity == .error } }
    var hasErrors: Bool { contains { $0.severity == .error } }
}

/// Rules from the FAB document, section "Olagliga och osannolika kombinationer".
public extension FABCode {
    /// Rule check of the code alone: forbidden and unlikely combinations.
    var findings: [FABFinding] {
        var out: [FABFinding] = []
        // Protoplanets have their own rows; the generic solid/giant rows exclude them.
        let proto = isProtoplanet
        let giant = isGiant && !proto
        let solidOrMicro = !isGiant && !proto

        // Forbidden combinations.
        if solidOrMicro && atmosphere == "F" {
            out.append(.init(.error, "Solid, icy and micro bodies (F:A–M) cannot have a gas giant atmosphere (A:F)."))
        }
        if giant && "ABCDH".contains(atmosphere) {
            out.append(.init(.error, "Giants and brown dwarfs (F:Q–W) use A:F, or A:G when cloud chemistry is the point; not A:\(atmosphere)."))
        }
        if physical == "N" && "AFH".contains(atmosphere) {
            let message: String
            switch atmosphere {
            case "A": message = "A magma ocean world (F:N) has no air-like standard atmosphere (A:A); use A:E or A:G (steam, rock vapour)."
            case "F": message = "A solid protoplanet (F:N) with an H/He envelope (A:F) is a gas protoplanet: use F:O."
            default: message = "Terraforming pockets (A:H) are meaningless on a magma ocean (F:N); use A:E or A:G."
            }
            out.append(.init(.error, message))
        }
        if physical == "O" && atmosphere != "F" {
            out.append(.init(.error, "A gas protoplanet (F:O) always has A:F, not A:\(atmosphere)."))
        }
        if proto && biology != "A" {
            out.append(.init(.error, "Protoplanets (F:N, O) are too hot and too young for life: use B:A, not B:\(biology)."))
        }
        if "FJ".contains(physical) && atmosphere == "C" {
            out.append(.init(.error, "F:\(physical) has surface seas, and a free surface ocean needs some atmosphere (not A:C)."))
        }
        if physical == "M" && "AD".contains(atmosphere) {
            out.append(.init(.error, "Micro bodies (F:M) cannot hold thick air (A:A or A:D)."))
        }

        // Allowed only under a condition the code cannot express.
        if "GK".contains(physical) && atmosphere == "C" {
            out.append(.init(.note, "F:\(physical) with vacuum is only allowed if the ocean is subglacial."))
        }
        if giant && atmosphere == "E" {
            out.append(.init(.unlikely, "Giants normally use A:F; A:E is not listed as forbidden but needs a reason."))
        }

        // Unlikely but allowed: needs a sentence in the lore.
        if physical == "A" && atmosphere == "A" {
            out.append(.init(.unlikely, "A small dry world with Earth-like air (F:A + A:A) needs a sentence of lore."))
        }
        if physical == "N" && atmosphere == "C" {
            out.append(.init(.unlikely, "A magma ocean in practical vacuum (F:N + A:C) only fits a mini body or planetesimal that loses its outgassing fast; state the size in the note."))
        }
        if giant && biology == "C" {
            out.append(.init(.unlikely, "Complex life in giant or brown dwarf clouds (F:Q–W + B:C) needs a sentence of lore."))
        }

        // Rendering limits.
        if physical == "M" {
            out.append(.init(.note, "Micro bodies are not generated as planets; they show as a small uniform mesh."))
        }
        return out
    }

    /// First forbidden reason, or nil if the code is allowed.
    var violation: String? { findings.errors.first?.message }

    /// Whether PlanetGen generates a full planet for this code.
    var isGenerated: Bool { physical != "M" }
}
