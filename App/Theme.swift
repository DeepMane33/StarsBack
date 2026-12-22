//
//  Theme.swift
//  StarsBack — design tokens & the glass / skeuomorphic building blocks.
//
//  Palette rule: deep purple-blacks only. No neon, no pure #FFF.
//  Everything "physical" (buttons, slider knobs) gets a soft bevel:
//  a light edge on top, a shadow below — the skeuomorphic touch.
//

import SwiftUI

enum Theme {
    // MARK: Colours (purple-black family)
    static let ink        = Color(red: 0.043, green: 0.027, blue: 0.063)  // #0B0710 near-black
    static let deepPurple = Color(red: 0.118, green: 0.075, blue: 0.176)  // #1E1328
    static let midPurple  = Color(red: 0.180, green: 0.129, blue: 0.251)  // #2E2140
    static let lavender   = Color(red: 0.725, green: 0.639, blue: 0.839)  // #B9A3D6 muted accent
    static let gold       = Color(red: 0.847, green: 0.769, blue: 0.541)  // #D8C48A badges / moon
    static let textPrimary   = Color(red: 0.929, green: 0.906, blue: 0.953) // #EDE7F3
    static let textSecondary = Color(red: 0.663, green: 0.612, blue: 0.722) // #A99CB8

    // MARK: Gradients
    static let panelGradient = LinearGradient(
        colors: [Color.white.opacity(0.10), Color.white.opacity(0.03)],
        startPoint: .top, endPoint: .bottom
    )
    static let horizonGlow = LinearGradient(      // used by the city-sky slider track
        colors: [Color(red: 0.42, green: 0.30, blue: 0.46), Theme.ink],
        startPoint: .leading, endPoint: .trailing
    )
}

// MARK: - Glass panel
// The signature look: blurred material + hairline border + top-light gradient.
// Skeuomorphic hint: a soft outer shadow so the panel feels like it floats.
struct GlassPanelModifier: ViewModifier {
    var cornerRadius: CGFloat = 22
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.panelGradient)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.06)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
    }
}

extension View {
    func glassPanel(cornerRadius: CGFloat = 22) -> some View {
        modifier(GlassPanelModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - Bevel button
// Capsule button that feels pressable: highlight arc on top, shade below,
// slight scale-down while pressed.
struct BevelButtonStyle: ButtonStyle {
    var accent: Color = Theme.lavender
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.05 : 0.10))
            )
            .overlay(
                Capsule(style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.35), accent.opacity(0.08)],
                                         startPoint: .top, endPoint: .bottom))
                    .blendMode(.plusLighter)
                    .opacity(configuration.isPressed ? 0.4 : 0.8)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(configuration.isPressed ? 0.10 : 0.18), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Skeuomorphic slider knob
// A small glossy sphere: radial gradient + specular highlight + drop shadow.
struct SphereKnob: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(red: 0.93, green: 0.90, blue: 0.97),
                                 Theme.lavender,
                                 Theme.midPurple],
                        center: .init(x: 0.35, y: 0.30), startRadius: 1, endRadius: 22
                    )
                )
            Circle()
                .fill(Color.white.opacity(0.55))
                .frame(width: 7, height: 7)
                .offset(x: -5, y: -6)
                .blur(radius: 1.5)
        }
        .frame(width: 28, height: 28)
        .shadow(color: .black.opacity(0.6), radius: 5, y: 3)
        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8))
    }
}

// MARK: - City → pristine slider
// A hand-built slider (not SliderStyle) so the knob geometry is exact:
// track measured with GeometryReader, knob dragged with a Gesture.
// Track shows the story: washed city glow on the left, deep night on the right.
struct SkySlider: View {
    @Binding var value: Double          //0 = city sky,1 = no light pollution
    var onChange: ((Double) -> Void)? = nil

    private let knobSize: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.width - knobSize)
            let knobX = value * Double(travel)

            HStack(spacing: 12) {
                Image(systemName: "building.2.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)

                ZStack(alignment: .leading) {
                    // Recessed groove
                    Capsule()
                        .fill(Color.black.opacity(0.55))
                        .frame(height: 12)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))

                    // Filled portion tells the story
                    Capsule()
                        .fill(Theme.horizonGlow)
                        .frame(width: max(12, CGFloat(knobX) + knobSize / 2))
                        .overlay(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Theme.lavender.opacity(0.0),
                                                 Theme.lavender.opacity(0.22)],
                                        startPoint: .leading, endPoint: .trailing
                                    )
                                )
                        )

                    SphereKnob()
                        .offset(x: CGFloat(knobX))
                }
                .frame(height: 28)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            let raw = Double((g.location.x - knobSize / 2) / travel)
                            let clamped = min(max(0, raw), 1)
                            guard abs(clamped - value) > 0.001 else { return }
                            value = clamped
                            onChange?(clamped)
                        }
                )

                Image(systemName: "sparkles")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.gold.opacity(0.85))
            }
        }
        .frame(height: 36)
    }
}
