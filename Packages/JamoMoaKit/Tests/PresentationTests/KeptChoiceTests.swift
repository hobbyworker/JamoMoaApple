@testable import Presentation
import Testing

/// The strings choices are kept under are what earlier versions wrote — a renamed one would drop what a user set.
struct KeptChoiceTests {
    private func names<Choice: KeptChoice>(_ choice: Choice.Type) -> [String] {
        Choice.allCases.map(\.keptName)
    }

    @Test func theKeptNamesStayAsTheyWere() {
        #expect(names(QuickOptionItem.self).sorted() == [
            "addFolderContents", "alwaysOnTop", "composeName", "includeExtension", "rowActions", "watchedAlwaysOnTop",
            "watchedRowActions",
        ])
        #expect(names(RowAction.self).sorted() == ["convert", "copyName", "remove", "revealInFinder"])
        #expect(names(UILanguage.self) == ["system", "en", "ko", "ja", "vi"])
        #expect(names(ItemSortComparator.Field.self) == [
            "name", "status", "kind", "size", "dateModified", "dateCreated", "dateAdded", "path",
        ])
    }

    @Test func aKeptNameReadsBackAsItsChoice() {
        for item in QuickOptionItem.allCases { #expect(QuickOptionItem(keptName: item.keptName) == item) }
        for action in RowAction.allCases { #expect(RowAction(keptName: action.keptName) == action) }
        for language in UILanguage.allCases { #expect(UILanguage(keptName: language.keptName) == language) }
        for field in ItemSortComparator.Field.allCases {
            #expect(ItemSortComparator.Field(keptName: field.keptName) == field)
        }
        #expect(RowAction(keptName: "bogus") == nil)
    }
}
