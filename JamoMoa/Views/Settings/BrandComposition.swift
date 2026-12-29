/// What this build adds from outside the repository: nothing. A build with Settings panes or a feature of its own
/// compiles its own `BrandComposition` in place of this file — what goes in is decided when the app is compiled — and
/// the composition root hands them to the screens.
enum BrandComposition {
    static var extraPaneProvider: (any ExtraPaneProvider.Type)? { nil }
    static var extraFeature: (any ExtraFeature.Type)? { nil }
}
