//
//  ContentView.swift
//  StarsBack — the whole interface: sky canvas + glass overlays.
//
//  Layer order (bottom → top):
//     1. SkyView (MTKView, live composited frames)
//     2. Full-screen gesture layer (drag = calibrate / look, tap = score)
//     3. Glass chrome: top bar, slider, mission card
//     4. Modals: missions, tips, credits, celebration, permission
//

import SwiftUI
import CoreImage

struct ContentView: View {
    @StateObject private var model = AppModel()
    @State private var activeSheet: AppSheet?
    @State private var dragTranslation = CGSize.zero
    @State private var showHintToast = false
    private let renderContext = CIContext()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.ink.ignoresSafeArea()

                // 1 + 2 — sky canvas and its gesture layer
                SkyView(pipeline: model.pipeline,
                        ciContext: renderContext,
                        mode: model.mode,
                        onMoonDrag: { _, _ in },
                        onSkyDrag: { _, _ in },
                        onTap: { _, _ in })
                    .ignoresSafeArea()
                    .overlay(gestureLayer(size: geo.size))

                // 3 — chrome
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    if model.showCalibrationHint { calibrationChip }
                    sliderRow
                    missionCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                // 4 — modals
                overlays
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            model.startOnAppear()
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .missions: MissionsSheet(model: model)
            case .tips:     TipsSheet()
            case .credits:  CreditsSheet()
            }
        }
    }

    // MARK: - Gesture layer

    private func gestureLayer(size: CGSize) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        model.dragChanged(location: g.location,
                                          translation: g.translation,
                                          viewSize: size)
                    }
                    .onEnded { _ in
                        model.dragEnded()
                    }
            )
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { g in
                        model.tap(at: g.location, viewSize: size)
                    }
            )
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            // Brand pill
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.gold)
                Text("StarsBack")
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .glassPanel(cornerRadius: 18)

            Spacer()

            // LIVE / DEMO toggle
            HStack(spacing: 2) {
                modeSegment(.live, label: "LIVE")
                modeSegment(.demo, label: "DEMO")
            }
            .padding(3)
            .background(Capsule().fill(Color.black.opacity(0.45)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))

            circleButton("list.bullet.rectangle") { activeSheet = .missions }
            circleButton("lightbulb") { activeSheet = .tips }
            circleButton("info.circle") { activeSheet = .credits }
        }
    }

    private func modeSegment(_ m: AppMode, label: String) -> some View {
        let selected = model.mode == m
        return Button {
            model.setMode(m)
        } label: {
            Text(label)
                .font(.system(.caption2, design: .rounded).weight(.bold))
                .foregroundStyle(selected ? Theme.ink : Theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(selected ? Theme.lavender : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private func circleButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.16)))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Slider

    private var sliderRow: some View {
        VStack(spacing: 4) {
            SkySlider(value: $model.darkness)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .glassPanel(cornerRadius: 20)

            HStack {
                Text("City glow")
                Spacer()
                Text(model.darkness > 0.7 ? "Pristine dark" : "Hometown night")
            }
            .font(.system(.caption2, design: .rounded))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 6)
        }
        .padding(.bottom, 10)
    }

    // MARK: - Mission card

    private var missionCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [Theme.lavender.opacity(0.45),
                                                  Theme.midPurple],
                                         startPoint: .top, endPoint: .bottom))
                Image(systemName: model.missions.active.badge)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(width: 44, height: 44)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.25)))
            .shadow(color: .black.opacity(0.4), radius: 4, y: 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.missions.active.title)
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                    if model.missions.store.isDone(model.missions.active.id) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.gold)
                    }
                }
                Text(model.missions.active.brief)
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            if case .traceConstellation = model.missions.active.kind {
                Text("\(model.missions.currentTraceFound)/7")
                    .font(.system(.headline, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.gold)
            }
        }
        .padding(14)
        .glassPanel(cornerRadius: 24)
    }

    private var calibrationChip: some View {
        HStack(spacing: 7) {
            Image(systemName: "hand.draw.fill")
                .font(.system(size: 12))
            Text("Drag the Moon to align the sky")
                .font(.system(.caption, design: .rounded).weight(.medium))
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color.black.opacity(0.5)))
        .overlay(Capsule().strokeBorder(Theme.gold.opacity(0.5)))
        .padding(.bottom, 12)
    }

    // MARK: - Modals & states

    @ViewBuilder
    private var overlays: some View {
        // First-run permission primer (blocks everything until answered)
        if model.showPrimer {
            PermissionPrimerView(
                onAccept: { model.primerAccepted() },
                onSkip: { model.primerSkipped() }
            )
            .zIndex(20)
        }

        // Mission celebration
        if let done = model.missions.justCompleted, model.missions.celebrated {
            celebration(for: done)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
        }

        // Camera permission / model loading
        if model.mode == .live, model.cameraAuthorized == false {
            stateCard(icon: "camera.fill",
                      title: "Camera access needed",
                      message: "StarsBack needs the camera to find the sky in your view. You can explore everything in Demo mode instead.",
                      buttonTitle: "Continue in Demo Mode") {
                model.setMode(.demo)
            }
        } else if !model.modelReady, model.modelError == nil {
            stateCard(icon: "circle.dotted",
                      title: "Loading sky engine…",
                      message: "Preparing the sky-segmentation model.",
                      buttonTitle: nil) { }
        } else if let err = model.modelError {
            stateCard(icon: "exclamationmark.triangle.fill",
                      title: "Sky model unavailable",
                      message: err + " The app falls back to a horizon mask — stars still work.",
                      buttonTitle: model.mode == .live ? "Switch to Demo" : nil) {
                model.setMode(.demo)
            }
        }
    }

    private func celebration(for mission: Mission) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [Theme.gold.opacity(0.55),
                                                      Theme.gold.opacity(0.05)],
                                             center: .center, startRadius: 4, endRadius: 70))
                        .frame(width: 110, height: 110)
                    Image(systemName: mission.badge)
                        .font(.system(size: 40, weight: .medium))
                        .foregroundStyle(Theme.gold)
                }
                Text("Mission complete!")
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                Text(mission.title)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(Theme.lavender)
                Text(mission.fact)
                    .font(.system(.footnote, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        model.missions.dismissCelebration()
                    }
                } label: {
                    Text("Next mission")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(BevelButtonStyle(accent: Theme.gold))
                .padding(.top, 4)
            }
            .padding(24)
            .glassPanel(cornerRadius: 28)
            .padding(.horizontal, 36)
        }
    }

    private func stateCard(icon: String, title: String, message: String,
                           buttonTitle: String?, action: @escaping () -> Void) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.lavender)
                Text(title)
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(message)
                    .font(.system(.footnote, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let buttonTitle {
                    Button(buttonTitle, action: action)
                        .buttonStyle(BevelButtonStyle())
                }
            }
            .padding(24)
            .glassPanel(cornerRadius: 26)
            .padding(.horizontal, 40)
        }
    }
}

// MARK: - Sheet routing

enum AppSheet: String, Identifiable {
    case missions, tips, credits
    var id: String { rawValue }
}

// MARK: - Missions sheet

struct MissionsSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text("Missions")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .foregroundStyle(Theme.textPrimary)

                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(Array(MissionList.all.enumerated()), id: \.element.id) { idx, m in
                            let done = model.missions.store.isDone(m.id)
                            let active = model.missions.active.id == m.id
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle().fill(active ? Theme.lavender.opacity(0.35)
                                                         : Color.white.opacity(0.07))
                                    Image(systemName: m.badge)
                                        .font(.system(size: 15))
                                        .foregroundStyle(done ? Theme.gold : Theme.textSecondary)
                                }
                                .frame(width: 38, height: 38)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.title)
                                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(m.brief)
                                        .font(.system(.caption2, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                if done {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Theme.gold)
                                } else if active {
                                    Text("NOW")
                                        .font(.system(.caption2, design: .rounded).weight(.bold))
                                        .foregroundStyle(Theme.lavender)
                                }
                            }
                            .padding(12)
                            .glassPanel(cornerRadius: 18)
                            .onTapGesture {
                                model.missions.select(index: idx)
                                dismiss()
                            }
                        }
                    }
                }

                Button("Back to the sky") { dismiss() }
                    .buttonStyle(BevelButtonStyle())
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
        }
    }
}

// MARK: - Tips sheet

struct TipsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text("Tips & Facts")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .foregroundStyle(Theme.textPrimary)

                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(SkyFacts.tips, id: \.0) { tip in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(tip.0)
                                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                    .foregroundStyle(Theme.lavender)
                                Text(tip.1)
                                    .font(.system(.caption, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .glassPanel(cornerRadius: 18)
                        }
                    }
                }

                Button("Back to the sky") { dismiss() }
                    .buttonStyle(BevelButtonStyle())
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
        }
    }
}

// MARK: - Credits / licences sheet

struct CreditsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text("Credits & Licences")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .foregroundStyle(Theme.textPrimary)

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(LicenceLedger.entries) { entry in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(entry.name)
                                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                    Text(entry.license)
                                        .font(.system(.caption2, design: .rounded).weight(.bold))
                                        .foregroundStyle(Theme.gold)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(Color.white.opacity(0.08)))
                                }
                                Text(entry.detail)
                                    .font(.system(.caption2, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if !entry.url.isEmpty, let url = URL(string: entry.url) {
                                    Link(destination: url) {
                                        Text(entry.url)
                                            .font(.system(.caption2, design: .rounded))
                                            .foregroundStyle(Theme.lavender)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .padding(14)
                            .glassPanel(cornerRadius: 18)
                        }

                        Text("Full licence texts: LICENCES.md in the project repository.")
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.top, 4)
                    }
                }

                Button("Back to the sky") { dismiss() }
                    .buttonStyle(BevelButtonStyle())
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
        }
    }
}
