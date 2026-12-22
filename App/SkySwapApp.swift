//
//  StarsBackApp.swift
//  StarsBack — app entry point.
//
//  If you created an Xcode "App Playground" template, delete the template's
//  @main file and keep this one (there must be exactly one @main).
//

import SwiftUI

@main
struct StarsBackApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)      // the app owns its dark look
                .persistentSystemOverlays(.hidden) // hide the home indicator for immersion
        }
    }
}
