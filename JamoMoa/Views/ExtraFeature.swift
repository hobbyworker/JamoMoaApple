//
//  ExtraFeature.swift
//  JamoMoa — Views
//
//  A feature that is not part of this repository and reaches into several of the app's places: the menu bar's menu
//  and the app menu, the quick-options bar, Settings ▸ General, Settings ▸ About, the settings export, and the app's
//  events it watches. A build that has one names it in its own `BrandComposition`; this repository names none, so a
//  checkout draws those places as they are without it.
//

import SwiftUI

/// What a feature from outside the repository is told about the app it is in, when it is made.
struct ExtraFeatureContext {
    /// The app's marketing version.
    let version: String
    /// Where the feature keeps what it remembers — the app's settings, under the keys it lists
    /// (``ExtraFeature/keptKeys``) and no other.
    let settings: any ExtraPaneSettings
}

/// A button of the feature's in the quick-options bar: its SF Symbol, its name — already in the app's language, read
/// aloud and shown as the gear's is — and the pane of Settings it opens (``ExtraPane/id``).
struct ExtraBarButton {
    let symbol: String
    let name: String
    let pane: String
}

/// A feature from outside the repository, in the places the app keeps for one.
protocol ExtraFeature: AnyObject {
    /// Made once, last, by the composition root — the feature may start its own work then.
    static func make(in context: ExtraFeatureContext) -> Self
    /// Every key the feature keeps a value under through its context's settings — the contract opens these and no
    /// other.
    nonisolated static var keptKeys: Set<String> { get }
    /// The feature's switches a settings export carries — named by the feature, whose keys they are.
    nonisolated static var archivedBoolKeys: [String] { get }
    /// An event of the app's: the windows the launch opens have been asked for — once, whichever they are, or none. For a
    /// feature that may show a window of its own at launch, which would otherwise come up behind them.
    func launchWindowsOpened()
    /// Rows for the menus — the menu bar's and the app menu — above **Settings…**.
    func menuItems() -> AnyView
    /// Rows for Settings ▸ General's **App** section, below **Launch at login**.
    func generalRows() -> AnyView
    /// Buttons for Settings ▸ About, first in its stack and as wide as the rest.
    func aboutButtons() -> AnyView
    /// A button for the quick-options bar of both feature windows, just before its gear; pressed, it opens its pane of
    /// Settings the way the gear opens Settings. `nil` for none. The bar asks as it draws, and draws again when an
    /// observable value the answer was read from changes.
    func optionsBarButton() -> ExtraBarButton?
    /// An event of the app's: a pane from outside the repository wrote or removed the value under one of its keys. For
    /// a feature that shows something which follows such a value.
    func paneValueChanged(forKey key: String)
    /// An event of the app's: how many conversions the Manual Convert window has finished this session, as its view
    /// model counts them. What the feature does with it is the feature's; the view it gives back is kept behind that
    /// window. `nil` when the feature doesn't watch it.
    func observer(conversionsCompleted: Int) -> AnyView?
}
