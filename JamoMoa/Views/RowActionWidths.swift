import AppKit
import Presentation

extension RowAction {
    /// Width this action takes in the table column. Summed by
    /// `NormalizationTable.actionsWidth` so hiding a button actually narrows
    /// the column instead of leaving a hole.
    ///
    /// **Measured from the real controls, not guessed.** Hard-coded widths
    /// left the column carrying too much dead space: the old constants were
    /// 70pt for the convert slot and 20pt per icon, and AppKit's own
    /// `fittingSize` says both were wrong — the slot in every direction at
    /// once:
    ///
    /// | | needs | had |
    /// |---|---|---|
    /// | `합치기` / `분해` | 49 / 40 | 70 — 21pt of air |
    /// | `結合` / `分解` | 40 / 40 | 70 — 30pt of air |
    /// | `Ghép` / `Tách` | 48 / 45 | 70 — 22pt of air |
    /// | `Compose` / **`Decompose`** | 70 / **83** | 70 — **13pt short, so the English label truncated** |
    /// | the three icons | 15–16.5 | 20 each |
    ///
    /// A hard-coded slot can't be right in four locales at once, which is why
    /// this asks the controls instead. **Measured once per launch** — as often
    /// as the answer can change, since the labels move only with the app's
    /// language and changing that relaunches (``LanguagePicker``).
    ///
    /// The convert slot stays a *reserved* fixed width: Compose and Decompose
    /// are mutually exclusive on a row but differ in size, so the slot takes
    /// the wider of the two and both kinds of row keep their trailing icons
    /// on the same x. The other three contribute only while they're visible,
    /// so turning one off in Settings genuinely narrows the column.
    ///
    /// A `switch` over stored widths rather than a lookup with a fallback —
    /// a new case then can't compile until someone says how wide it is,
    /// where a dictionary would have quietly handed back a default.
    var columnWidth: CGFloat {
        switch self {
        case .convert:        Self.convertSlotWidth
        case .copyName:       Self.copyWidth
        case .revealInFinder: Self.revealWidth
        case .remove:         Self.removeWidth
        }
    }

    private static let copyWidth = iconWidth(for: RowAction.copyName.symbol)
    private static let revealWidth = iconWidth(for: RowAction.revealInFinder.symbol)
    private static let removeWidth = iconWidth(for: RowAction.remove.symbol)

    /// The convert slot: whichever of the two localized labels is wider, so
    /// a Compose row and a Decompose row keep the trailing icons on the same
    /// x. Also read by `NormalizationTable` for the button's own frame.
    ///
    /// Both are measured by direct call rather than `map(buttonWidth)` —
    /// passing the method as a function value drops its `MainActor`
    /// isolation, which Swift 6 rejects outright (and rightly: `NSButton`
    /// is main-thread-only).
    static let convertSlotWidth: CGFloat = max(
        buttonWidth(titled: String(localized: "Compose")),
        buttonWidth(titled: String(localized: "Decompose"))
    )

    /// What AppKit lays a small bordered push button out at — the same shape
    /// SwiftUI's `.bordered`/`.borderedProminent` at `.controlSize(.small)`
    /// draws, so the number is the button's own, not an estimate of it.
    private static func buttonWidth(titled title: String) -> CGFloat {
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        return button.fittingSize.width.rounded(.up)
    }

    /// An icon button is just the symbol — `.borderless` adds no chrome — so
    /// the glyph's own width at the cell's body font is the whole answer.
    private static func iconWidth(for symbol: String) -> CGFloat {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        else { return 16 }
        let configuration = NSImage.SymbolConfiguration(
            pointSize: NSFont.systemFontSize, weight: .regular)
        let sized = image.withSymbolConfiguration(configuration) ?? image
        return sized.size.width.rounded(.up)
    }
}
