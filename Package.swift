// swift-tools-version:5.7
//
//  Package.swift
//  StarsBack — App Playground manifest.
//
//  This is what makes the folder openable/buildable as an app playground
//  in Swift Playgrounds 4.6+ and Xcode 26 (the Swift Student Challenge
//  submission format is this package, zipped).
//
//  Structure choice: the Swift sources stay in App/, the bundled assets
//  stay in Resources/ — the target simply points at both, so nothing in
//  the repo had to move.
//

import PackageDescription
import AppleProductTypes

let package = Package(
    name: "StarsBack",
    platforms: [
        .iOS("16.0")
    ],
    products: [
        .iOSApplication(
            name: "StarsBack",
            targets: ["AppModule"],
            bundleIdentifier: "com.deepmane.starsback",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .moon),
            accentColor: .presetColor(.purple),
            supportedDeviceFamilies: [
                .pad,
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait
            ],
            // These generate the Info.plist usage-description keys —
            // no manual capability adding needed in Playgrounds/Xcode.
            capabilities: [
                .camera(purposeString:
                    "StarsBack uses the camera to find the sky in your view so only the sky gets replaced."),
                .locationWhenInUse(purposeString:
                    "StarsBack uses your location once to place the stars and Moon exactly where they are in your sky."),
                .motion(purposeString:
                    "StarsBack uses motion sensors to know which direction you are pointing.")
            ]
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: ".",
            exclude: [
                // Not part of the app target; keeps SwiftPM from warning
                // about unhandled files at the package root.
                "README.md",
                "LICENCES.md",
                ".gitignore",
                // Shipped precompiled (.mlmodelc) instead: Xcode's app
                // playground targets can't set COREML_CODEGEN_LANGUAGE,
                // so an .mlpackage breaks GUI builds with "No predominant
                // language detected". Keep the source package on disk,
                // excluded from the target.
                "Resources/SkySegSmall.mlpackage"
            ],
            sources: ["App"],
            resources: [
                // Precompiled model — copied verbatim, no coremlc codegen
                // step (that step is what fails in app playgrounds).
                .copy("Resources/SkySegSmall.mlmodelc"),
                .copy("Resources/DemoPhoto.jpg")
            ]
        )
    ]
)
