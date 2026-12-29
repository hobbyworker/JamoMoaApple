/// A choice kept between launches under a string of its own — a table from the cases, so a case can be renamed without
/// losing what a user set. The strings are what every earlier build wrote: never change one without a migration.
///
/// Not `Sendable` itself — each choice says so. A protocol that inherits it takes the app target's extensions of a
/// conforming type (``RowAction``'s measured widths) off the main actor.
public protocol KeptChoice: CaseIterable {
    /// What the choice is kept as.
    var keptName: String { get }
}

extension KeptChoice {
    /// The choice kept as `keptName` — `nil` for one this build doesn't have.
    public init?(keptName: String) {
        guard let choice = Self.allCases.first(where: { $0.keptName == keptName }) else { return nil }
        self = choice
    }
}
