@testable import DataLayer
import Foundation
import Testing

/// Whether the folder a bookmark leads to is the one it was made of — by its server and its number there.
struct FolderBookmarkTests {
    private typealias Place = SecurityScopedFolderBookmarks.Place

    private func place(_ server: String?, _ number: UInt64?) -> Place {
        Place(server: server.flatMap(URL.init(string:)), number: number)
    }

    @Test func aFolderOnAnotherServerIsAnotherFolder() {
        let kept = place("smb://me@office.local/share", 21)
        #expect(place("smb://home.local/share", 40).isAnother(than: kept))
        #expect(place("smb://office.local:4451/share", 40).isAnother(than: kept))
        #expect(place("nfs://office.local/share", 40).isAnother(than: kept))
        // A disk of this Mac's with the name of the share, and the other way round.
        #expect(place(nil, 40).isAnother(than: kept))
        #expect(kept.isAnother(than: place(nil, 40)))
    }

    /// The same server under another name, or signed in to as somebody else.
    @Test func aServerCanBeCalledByAnotherName() {
        let kept = place("smb://me@office.local/share", 21)
        #expect(!place("smb://192.168.0.5/share", 21).isAnother(than: kept))
        #expect(!place("smb://guest:@OFFICE.local/Share", 40).isAnother(than: kept))
    }

    /// A folder made anew, or a disk put in another's place, is still where the user chose it to be.
    @Test func aFolderInItsPlaceIsTheSame() {
        #expect(!place("smb://office.local/share", 40).isAnother(than: place("smb://office.local/share", 21)))
        #expect(!place(nil, 40).isAnother(than: place(nil, 21)))
    }

    /// A bookmark made before the place went along with it says nothing, nor does a volume that has no numbers.
    @Test func whatIsNotKnownRefusesNothing() {
        #expect(!place("smb://home.local/share", 40).isAnother(than: place(nil, nil)))
        #expect(!place("smb://home.local/share", nil).isAnother(than: place("smb://office.local/share", 21)))
    }

    /// What tells the two apart goes along with a bookmark.
    @Test func aBookmarkKeepsThePlace() throws {
        let folder = try TemporaryFolder()
        let data = try folder.url.bookmarkData(options: [], includingResourceValuesForKeys: Place.keys, relativeTo: nil)
        let kept = Place(URL.resourceValues(forKeys: Place.keys, fromBookmarkData: data))
        let found = Place(try folder.url.resourceValues(forKeys: Place.keys))
        #expect(kept.number != nil && kept.number == found.number)
        #expect(kept.server == nil)
    }
}
