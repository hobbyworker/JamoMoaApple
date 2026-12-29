//
//  ExtraPanes.swift
//  JamoMoa — Views
//
//  Settings panes that are not part of this repository. A build that has them names their provider in its own
//  `BrandComposition`; this repository names none, so a checkout simply has fewer panes. What such a pane remembers
//  goes through the screens' contract `ExtraPaneSettings`, which the composition root connects to the data layer.
//

import SwiftUI
import Presentation

/// One settings pane from outside the repository. Its title arrives already
/// localized — the provider owns its own string table.
struct ExtraPane: Identifiable {
    /// Also the stored value of the selected settings tab.
    let id: String
    let title: String
    let systemImage: String
    let color: Color
    let content: () -> AnyView
}

/// Where a pane or a feature from outside the repository keeps its own values — the app's settings, under the keys it
/// lists (``ExtraPaneProvider/keptKeys``, ``ExtraFeature/keptKeys``). The composition root connects it to the data
/// layer, which opens only those, never the app's own. Missing means "as at first".
protocol ExtraPaneSettings: AnyObject {
    func string(forKey key: String) -> String?
    func setString(_ value: String, forKey key: String)
    func bool(forKey key: String) -> Bool?
    func setBool(_ value: Bool, forKey key: String)
    func int(forKey key: String) -> Int?
    func setInt(_ value: Int, forKey key: String)
    func removeValue(forKey key: String)
}

/// The Settings panes a build adds from outside the repository — panes only; what else a build adds is an
/// ``ExtraFeature``.
protocol ExtraPaneProvider {
    /// Settings panes, listed after the built-in ones. `appInfo` is the app's
    /// facts — its name, its site — for a pane that shows them; `settings` is
    /// where the panes keep what they remember.
    static func panes(appInfo: AppInfo, settings: any ExtraPaneSettings) -> [ExtraPane]
    /// Every key the panes keep a value under through `settings` — the contract
    /// opens these and no other.
    static var keptKeys: Set<String> { get }
    /// The settings the panes keep for themselves that travel with a settings
    /// export — named by the provider, whose keys they are.
    static var portableKeys: Set<String> { get }
}

/// The extra panes a build has — handed to the screens by the composition root.
struct ExtraPanes {
    let provider: (any ExtraPaneProvider.Type)?
    let appInfo: AppInfo
    /// Where the panes keep what they remember.
    let settings: any ExtraPaneSettings

    var panes: [ExtraPane] { provider?.panes(appInfo: appInfo, settings: settings) ?? [] }

    /// What the panes keep that travels with a settings export — none without a provider.
    var portableKeys: Set<String> { provider?.portableKeys ?? [] }
}
