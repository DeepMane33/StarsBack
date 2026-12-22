//
//  StarCatalogue.swift
//  StarsBack — bright-star access + constellation patterns for tracing.
//
//  The raw data (StarCatalogueData.swift, generated from the HYG database)
//  meets the app here: name lookup and constellation line patterns.
//  Lines are SIMPLIFIED patterns (a subset of the official IAU lines) —
//  drawn only between stars we actually have, so nothing ever breaks.
//

import Foundation

struct Star {
    let ra: Double    // right ascension, degrees
    let dec: Double   // declination, degrees
    let mag: Double   // apparent magnitude (lower = brighter)
    let bv: Double    // B−V colour index (negative = blue-white, high = orange)
    let name: String  // "" for unnamed stars
    let con: String   // constellation abbreviation, e.g. "Ori"
}

struct Constellation {
    let id: String          // "Ori"
    let name: String        // "Orion"
    let segments: [(String, String)]  // line pieces, by star name
    let trace: [String]     // tap order for the tracing mission
}

enum StarCatalogue {

    /// All bundled stars (from the generated HYG subset).
    static let stars: [Star] = catalogStars

    /// Fast name → star lookup (lowercased keys).
    static let byName: [String: Star] = {
        var map: [String: Star] = [:]
        for s in stars where !s.name.isEmpty {
            map[s.name.lowercased()] = s
        }
        return map
    }()

    static func star(named name: String) -> Star? {
        byName[name.lowercased()]
    }

    /// Resolve a constellation's segment names into index pairs into `stars`.
    /// Missing names are skipped per-segment — a gap never crashes a mission.
    static func resolvedSegments(_ c: Constellation) -> [(Star, Star)] {
        var out: [(Star, Star)] = []
        for (a, b) in c.segments {
            if let sa = star(named: a), let sb = star(named: b) {
                out.append((sa, sb))
            }
        }
        return out
    }

    /// Resolve the tap sequence, dropping unknown names.
    static func resolvedTrace(_ c: Constellation) -> [Star] {
        c.trace.compactMap { star(named: $0) }
    }

    // MARK: - Constellation patterns (simplified, by star name)

    static let constellations: [Constellation] = [
        Constellation(
            id: "Ori", name: "Orion",
            segments: [
                ("Betelgeuse", "Bellatrix"), ("Bellatrix", "Mintaka"),
                ("Mintaka", "Alnilam"), ("Alnilam", "Alnitak"),
                ("Alnitak", "Betelgeuse"), ("Alnitak", "Saiph"),
                ("Saiph", "Rigel"), ("Rigel", "Mintaka")
            ],
            trace: ["Betelgeuse", "Bellatrix", "Mintaka", "Alnilam", "Alnitak", "Saiph", "Rigel"]
        ),
        Constellation(
            id: "UMa", name: "Big Dipper",
            segments: [
                ("Dubhe", "Merak"), ("Merak", "Phecda"), ("Phecda", "Megrez"),
                ("Megrez", "Dubhe"), ("Megrez", "Alioth"), ("Alioth", "Mizar"),
                ("Mizar", "Alkaid")
            ],
            trace: ["Dubhe", "Merak", "Phecda", "Megrez", "Alioth", "Mizar", "Alkaid"]
        ),
        Constellation(
            id: "Cas", name: "Cassiopeia",
            segments: [
                ("Caph", "Schedar"), ("Schedar", "Ruchbah"), ("Ruchbah", "Segin")
            ],
            trace: ["Caph", "Schedar", "Ruchbah", "Segin"]
        ),
        Constellation(
            id: "Cyg", name: "Cygnus",
            segments: [("Deneb", "Sadr"), ("Sadr", "Albireo")],
            trace: ["Deneb", "Sadr", "Albireo"]
        ),
        Constellation(
            id: "Leo", name: "Leo",
            segments: [
                ("Regulus", "Algieba"), ("Algieba", "Zosma"), ("Zosma", "Denebola"),
                ("Denebola", "Chertan"), ("Chertan", "Regulus")
            ],
            trace: ["Regulus", "Algieba", "Zosma", "Denebola", "Chertan"]
        ),
        Constellation(
            id: "Sco", name: "Scorpius",
            segments: [
                ("Acrab", "Dschubba"), ("Dschubba", "Antares"),
                ("Antares", "Sargas"), ("Sargas", "Shaula")
            ],
            trace: ["Acrab", "Dschubba", "Antares", "Sargas", "Shaula"]
        ),
        Constellation(
            id: "Tau", name: "Taurus",
            segments: [("Elnath", "Aldebaran")],
            trace: ["Elnath", "Aldebaran", "Alcyone"]
        ),
        Constellation(
            id: "Gem", name: "Gemini",
            segments: [
                ("Castor", "Mebsuta"), ("Mebsuta", "Alhena"),
                ("Pollux", "Wasat"), ("Wasat", "Alhena")
            ],
            trace: ["Castor", "Mebsuta", "Alhena", "Wasat", "Pollux"]
        ),
        Constellation(
            id: "CMa", name: "Great Dog",
            segments: [
                ("Mirzam", "Sirius"), ("Sirius", "Wezen"),
                ("Wezen", "Adhara"), ("Wezen", "Aludra")
            ],
            trace: ["Mirzam", "Sirius", "Wezen", "Adhara", "Aludra"]
        ),
        Constellation(
            id: "Lyr", name: "Lyra",
            segments: [("Vega", "Sheliak"), ("Sheliak", "Sulafat"), ("Sulafat", "Vega")],
            trace: ["Vega", "Sheliak", "Sulafat"]
        ),
        Constellation(
            id: "Aql", name: "Eagle",
            segments: [("Tarazed", "Altair"), ("Altair", "Alshain")],
            trace: ["Tarazed", "Altair", "Alshain"]
        )
    ]
}
