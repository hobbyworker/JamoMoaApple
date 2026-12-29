// swift-tools-version: 6.2
import PackageDescription

// The app's layers. Dependencies point inwards — DataLayer → Domain ← Presentation — so a layer that
// reaches outwards does not compile. The app target holds the SwiftUI and AppKit screens and the
// composition root (App/CompositionRoot.swift), the one place that links all three.
//
// The data layer is `DataLayer`, not `Data`: a module named Data would shadow Foundation's `Data`.
// A warning fails the build, and a file sees the members of a module only when it imports that module itself.
let strict: [SwiftSetting] = [.treatAllWarnings(as: .error), .enableUpcomingFeature("MemberImportVisibility")]

let package = Package(
    name: "JamoMoaKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Domain", targets: ["Domain"]),
        .library(name: "DataLayer", targets: ["DataLayer"]),
        .library(name: "Presentation", targets: ["Presentation"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "3.1.0"),
    ],
    targets: [
        .target(name: "Domain", swiftSettings: strict),
        .target(name: "DataLayer",
                dependencies: ["Domain", .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")],
                swiftSettings: strict),
        .target(name: "Presentation", dependencies: ["Domain"], swiftSettings: strict),
        // In-memory stand-ins for the Domain's ports, for the layers' tests. In no product, so the app can't link
        // them.
        .target(name: "Fakes", dependencies: ["Domain"], path: "Tests/Fakes", swiftSettings: strict),
        .testTarget(name: "DomainTests", dependencies: ["Domain", "Fakes"], swiftSettings: strict),
        .testTarget(name: "DataLayerTests", dependencies: ["DataLayer", "Domain"], swiftSettings: strict),
        .testTarget(name: "PresentationTests", dependencies: ["Presentation", "Domain", "Fakes"],
                    swiftSettings: strict),
    ]
)
