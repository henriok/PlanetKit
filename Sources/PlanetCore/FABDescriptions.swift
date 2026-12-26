import Foundation

/// Human-readable descriptions of each FAB axis, taken from the classification document.
public extension FABCode {
    /// Description of each physical letter, from the FAB document.
    static let physicalDescriptions: [Character: String] = [
        "M": "Micro body: asteroid or comet-sized",
        "A": "Mini, solid rock, dry: cratered and airless (Mercury, Moon)",
        "B": "Mini, rock and ice, surface liquids (Titan, Ceres)",
        "C": "Mini, ice crust over subsurface ocean (Europa, Enceladus)",
        "D": "Mini, ice-dominated, frozen (Pluto)",
        "E": "Mid, solid rock, dry desert (Mars-like)",
        "F": "Mid, solid rock, mixed land and sea (Earth)",
        "G": "Mid, ocean-dominated world",
        "H": "Mid, frozen terran with large ice sheets",
        "I": "Super-Earth, dry desert",
        "J": "Super-Earth, continents and oceans",
        "K": "Super-Earth ocean world",
        "L": "Super-Earth ice world",
        "N": "Solid protoplanet: glowing magma ocean, thin or no crust, steam / rock vapour / CO₂ on top (Earth after Theia)",
        "O": "Gas protoplanet: hot, swollen H/He envelope still accreting (young Jupiter)",
        "Q": "Ice giant, cold (Uranus, Neptune)",
        "R": "Ice giant, warm (hot Neptune)",
        "S": "Gas giant, cold, often ringed (Saturn)",
        "T": "Gas giant, medium (Jupiter)",
        "U": "Super-Jupiter, cold, under ~13 Jupiter masses",
        "V": "Hot or puffy Jupiter, tight orbit",
        "W": "Brown dwarf, deuterium fusion"
    ]

    /// Description of each atmosphere letter.
    static let atmosphereDescriptions: [Character: String] = [
        "A": "Air-like N₂/O₂, moderate pressure",
        "B": "Thin, needs pressurisation (Mars)",
        "C": "Practically vacuum, no weather",
        "D": "Thick but manageable, high pressure",
        "E": "Extremely toxic or corrosive (Venus)",
        "F": "Gas giant atmosphere, deep H₂/He",
        "G": "Exotic but stable: methane, ammonia, sulphur",
        "H": "Patchy, terraforming in progress"
    ]

    /// Description of each biology letter.
    static let biologyDescriptions: [Character: String] = [
        "A": "Sterile or nearly so",
        "B": "Simple life: microbes, simple flora",
        "C": "Standard biosphere, Earth-like diversity",
        "D": "Overproductive: dense biomass, hyper-competition",
        "E": "Exotic biosphere, non-standard chemistry",
        "F": "Terraformed or artificially managed",
        "G": "Collapsed: traces of former complex life"
    ]

    /// Multi-line explanation suitable for a tooltip.
    var explanation: String {
        """
        \(description)
        F \(physical): \(Self.physicalDescriptions[physical] ?? "?")
        A \(atmosphere): \(Self.atmosphereDescriptions[atmosphere] ?? "?")
        B \(biology): \(Self.biologyDescriptions[biology] ?? "?")
        """
    }
}
