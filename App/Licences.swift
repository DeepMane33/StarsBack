//
//  Licences.swift
//  StarsBack — the in-app licence ledger (shown in Credits).
//
//  Rule for this project: EVERY third-party item appears here and in
//  LICENCES.md (which carries the full licence texts).
//

import Foundation

struct LicenceEntry: Identifiable {
    let id = UUID()
    let name: String
    let license: String
    let detail: String
    let url: String
}

enum LicenceLedger {
    static let entries: [LicenceEntry] = [
        LicenceEntry(
            name: "SkySegSmall.mlpackage",
            license: "MIT",
            detail: "Sky segmentation Core ML model from the fotometis-sky project (U²-Net-small architecture, 2.5 MB). Bundled in Resources/.",
            url: "https://huggingface.co/twistlabs/fotometis-sky"
        ),
        LicenceEntry(
            name: "HYG Database v4.1",
            license: "CC BY-SA 4.0",
            detail: "Star positions, magnitudes and colours. App contains a derived subset (stars ≤ mag 4.5 + named stars) compiled into StarCatalogueData.swift. ShareAlike applies to the derived data.",
            url: "https://github.com/astronexus/HYG-Database"
        ),
        LicenceEntry(
            name: "Hipparcos Catalogue (ESA)",
            license: "CC BY-SA 3.0 / ESA",
            detail: "Primary astrometric source used by the HYG Database. Attribution carried through from HYG.",
            url: "https://www.cosmos.esa.int/web/hipparcos"
        ),
        LicenceEntry(
            name: "Constellation line patterns",
            license: "Facts (PD)",
            detail: "Simplified star-to-star patterns drawn from the public-domain IAU constellation asterisms; only stars present in the bundled catalogue are used.",
            url: "https://www.iau.org/public/themes/constellations/"
        ),
        LicenceEntry(
            name: "Moon & planet positions",
            license: "Public domain",
            detail: "Computed in-app from classic low-precision orbital elements (Meeus-style algorithm, implemented from scratch in Ephemeris.swift). No ephemeris data files bundled.",
            url: "https://github.com/search?q=low+precision+ephemeris+algorithm"
        ),
        LicenceEntry(
            name: "Milky Way rendering",
            license: "Original (CC0)",
            detail: "Fully procedural band along the galactic equator — no imagery, no textures, no third-party assets.",
            url: ""
        ),
        LicenceEntry(
            name: "Demo placeholder photo",
            license: "Original (CC0)",
            detail: "Generated artwork created for this project (city skyline silhouette under a purple dusk sky). Replaceable with your own photo.",
            url: ""
        ),
        LicenceEntry(
            name: "Apple frameworks",
            license: "Apple SDK",
            detail: "SwiftUI, Core ML, Vision, AVFoundation, Core Motion, Core Location, Core Image, MetalKit — used under the Apple Developer SDK Agreement.",
            url: "https://developer.apple.com/support/"
        ),
        LicenceEntry(
            name: "SF Symbols",
            license: "Apple",
            detail: "Icons used from the SF Symbols set, per Apple's SF Symbols licence (app UI use).",
            url: "https://developer.apple.com/sf-symbols/"
        )
    ]
}
