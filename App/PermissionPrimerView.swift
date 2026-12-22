//
//  PermissionPrimerView.swift
//  StarsBack — explains WHY we need camera / location / motion in kid
//  language BEFORE the system alerts appear.
//
//  Apple's guidance: ask when the person first tries to use the feature,
//  with a purpose string they understand. This screen is that moment —
//  the system prompts only fire after the user taps "Allow & start".
//

import SwiftUI

struct PermissionPrimerView: View {
    var onAccept: () -> Void
    var onSkip: () -> Void

    var body: some View {
        ZStack {
            // Dim the app behind so the choice feels important
            Color.black.opacity(0.72)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                // Title
                VStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(Theme.gold)
                    Text("Before we start")
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("StarsBack needs three things from your phone.\nNothing ever leaves the device.")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }

                // The three asks, each with a plain-language reason
                VStack(spacing: 10) {
                    permissionRow(
                        icon: "camera.fill",
                        title: "Camera",
                        text: "To find the sky in your view — only sky pixels get replaced."
                    )
                    permissionRow(
                        icon: "location.fill",
                        title: "Location",
                        text: "Once, to put the stars and the Moon in exactly the right place."
                    )
                    permissionRow(
                        icon: "gyroscope",
                        title: "Motion",
                        text: "To know which direction you're pointing as you look around."
                    )
                }

                Text("Demo mode needs none of these — you can try it first.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)

                VStack(spacing: 10) {
                    Button(action: onAccept) {
                        Text("Allow & start")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BevelButtonStyle(accent: Theme.gold))

                    Button(action: onSkip) {
                        Text("Explore in demo mode")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BevelButtonStyle(accent: Theme.lavender))
                }
            }
            .padding(24)
            .glassPanel(cornerRadius: 28)
            .padding(.horizontal, 28)
        }
    }

    private func permissionRow(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(Color.white.opacity(0.08))
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.lavender)
            }
            .frame(width: 36, height: 36)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.15)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(text)
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        )
    }
}
