//
//  Missions.swift
//  StarsBack — the guided 3-minute experience: missions, badges, facts.
//
//  A mission is a small goal the sky layer highlights and the engine
//  scores. Progress persists in UserDefaults so badges survive relaunch.
//  Everything is driven by `tick(...)` — the UI calls it each frame with
//  the current world state; the engine decides what completed.
//

import SwiftUI
import CoreGraphics

// MARK: - Mission model

enum MissionKind {
    case swapSky            // see the replacement sky appear
    case findObject(ObjectKind)
    case traceConstellation(String)   // constellation id, tap stars in order
    case darken             // slider above threshold
    case calibrateDrag      // drag the Moon a meaningful distance

    enum ObjectKind {
        case moon, venus, jupiter, brightestStar
    }
}

struct Mission: Identifiable {
    let id: String
    let title: String
    let brief: String
    let badge: String        // SF Symbol name
    let kind: MissionKind
    let fact: String         // shown on completion (offline, curated)
}

enum MissionList {
    static let all: [Mission] = [
        Mission(
            id: "swap",
            title: "Swap the Sky",
            brief: "Point at the sky. Watch the city wash fade into a real night sky.",
            badge: "sparkles",
            kind: .swapSky,
            fact: "StarsBack replaces only the sky — buildings, trees and people stay exactly where they are."
        ),
        Mission(
            id: "moon",
            title: "Catch the Moon",
            brief: "The gold reticle marks the Moon. Tap right on it.",
            badge: "moon.circle.fill",
            kind: .findObject(.moon),
            fact: "The Moon is about 384,400 km away — roughly 30 Earths lined up."
        ),
        Mission(
            id: "darken",
            title: "Kill the Light Pollution",
            brief: "Drag the sky slider toward the sparkles until the faint stars appear.",
            badge: "slider.horizontal.3",
            kind: .darken,
            fact: "Over 80% of the world's population lives under light-polluted skies. Dark sites show ~2,500 stars at once."
        ),
        Mission(
            id: "trace",
            title: "Trace Orion",
            brief: "Tap Orion's stars in order: 1 → 7. Follow the rings.",
            badge: "number.circle.fill",
            kind: .traceConstellation("Ori"),
            fact: "Orion's belt stars are 1,200–2,000 light-years away. Their light left before the Roman Empire."
        ),
        Mission(
            id: "calibrate",
            title: "Align the Moon",
            brief: "Grab the Moon and drag it until the sky feels locked to your view.",
            badge: "hand.draw.fill",
            kind: .calibrateDrag,
            fact: "The Moon drifts eastward about its own width across the sky every hour."
        )
    ]
}

// MARK: - Persisted progress

final class ProgressStore {
    private let key = "starsback.progress.v1"
    private(set) var completed: Set<String>

    init() {
        completed = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    @discardableResult
    func complete(_ id: String) -> Bool {
        guard !completed.contains(id) else { return false }
        completed.insert(id)
        UserDefaults.standard.set(Array(completed), forKey: key)
        return true
    }

    func isDone(_ id: String) -> Bool { completed.contains(id) }
}

// MARK: - Engine

/// Per-frame snapshot the UI feeds the engine.
struct MissionContext {
    var darkness: Double
    var skyVisible: Bool          // replacement sky actually rendered
    var moonDragDistance: Double  // accumulated drag in points this session
    var tapPoint: CGPoint?        // set on tap frames, else nil
    var viewSize: CGSize
    /// Screen positions of interesting objects, filled by the view layer.
    var objectPositions: [MissionKind.ObjectKind: CGPoint] = [:]
    var tracePositions: [CGPoint] = []
}

final class MissionEngine: ObservableObject {

    @Published private(set) var activeIndex = 0
    @Published private(set) var justCompleted: Mission?
    @Published private(set) var celebrated = false

    let missions = MissionList.all
    let store = ProgressStore()

    private var skySeenFor: Double = 0
    private var traceFound = 0
    private let tapRadius: CGFloat = 44   // generous kid-friendly hit area

    var active: Mission { missions[min(activeIndex, missions.count - 1)] }
    var allDone: Bool { activeIndex >= missions.count }

    // MARK: Frame tick

    func tick(_ ctx: MissionContext) {
        guard !allDone, !celebrated else { return }

        switch active.kind {
        case .swapSky:
            if ctx.skyVisible {
                skySeenFor += 1.0 / 10.0    // tick runs at 10 Hz
                if skySeenFor > 1.5 { complete() }
            }

        case .findObject(let obj):
            guard let tap = ctx.tapPoint,
                  let target = ctx.objectPositions[obj] else { return }
            if distance(tap, target) <= tapRadius { complete() }

        case .darken:
            if ctx.darkness > 0.7 { complete() }

        case .traceConstellation:
            guard let tap = ctx.tapPoint, traceFound < ctx.tracePositions.count else { return }
            let expected = ctx.tracePositions[traceFound]
            if distance(tap, expected) <= tapRadius {
                traceFound += 1
                if traceFound >= ctx.tracePositions.count { complete() }
            }

        case .calibrateDrag:
            if ctx.moonDragDistance > 80 { complete() }
        }
    }

    /// Called by the sky layer so it can draw rings for the trace mission.
    var currentTraceFound: Int {
        if case .traceConstellation = active.kind { return traceFound }
        return 0
    }

    var isActiveTrace: Bool {
        if case .traceConstellation = active.kind { return !celebrated }
        return false
    }

    // MARK: Flow

    private func complete() {
        let done = missions[activeIndex]
        store.complete(done.id)
        justCompleted = done
        celebrated = true
    }

    func dismissCelebration() {
        celebrated = false
        justCompleted = nil
        traceFound = 0
        skySeenFor = 0
        activeIndex = min(activeIndex + 1, missions.count)
    }

    /// Jump to a mission (used by the mission list sheet).
    func select(index: Int) {
        activeIndex = min(max(0, index), missions.count)
        celebrated = false
        justCompleted = nil
        traceFound = 0
        skySeenFor = 0
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}

// MARK: - Facts shown in the tips sheet

enum SkyFacts {
    static let tips: [(String, String)] = [
        ("Why does the Moon dim the stars?",
         "Moonlight scatters in the atmosphere and lifts the sky's background glow. Faint stars drown in it — exactly what the slider and star limit simulate."),
        ("How are star brightnesses chosen?",
         "Every star's size and glow follow its real apparent magnitude from the Hipparcos catalogue. Sirius (mag −1.4) is drawn far stronger than Polaris-class stars."),
        ("What is the Milky Way made of here?",
         "A procedural band along the real galactic equator — no image, no licence. ~200 billion stars too far away to resolve individually."),
        ("Why must I calibrate?",
         "Phone compasses drift a few degrees. Dragging the drawn Moon teaches the app your personal offset — yaw and pitch — until the sky locks to your view."),
        ("What are the planets doing in the list?",
         "Mercury, Venus, Mars, Jupiter and Saturn positions come from low-precision orbital mechanics computed live — no network, no ephemeris file."),
        ("Why is demo mode real?",
         "Demo mode runs the same sky engine over a still photo, with drag-to-look. Judges without a camera still get the full experience.")
    ]
}
