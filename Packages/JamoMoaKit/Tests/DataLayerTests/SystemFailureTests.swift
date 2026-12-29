import Darwin
@testable import DataLayer
import Domain
import Foundation
import Testing

/// The one place an error object becomes the Domain's failure: the same failure by domain and code, and the system's
/// words for it exactly as the screens showed them before — a POSIX call's bare code worded by the C library, any other
/// error's own description.
struct SystemFailureTests {
    @Test func aBarePOSIXCodeIsWordedByTheCLibrary() {
        let failure = FileFailure(systemError: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)))
        #expect(failure.domain == NSPOSIXErrorDomain)
        #expect(failure.code == Int(EACCES))
        #expect(failure.systemText == String(cString: strerror(EACCES)))
    }

    @Test func anyOtherErrorKeepsItsOwnDescription() {
        let cocoa = CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/tmp/a"])
        #expect(FileFailure(systemError: cocoa).systemText == cocoa.localizedDescription)

        let described = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT),
                                userInfo: [NSLocalizedDescriptionKey: "said otherwise"])
        #expect(FileFailure(systemError: described).systemText == "said otherwise")
    }

    /// What the C library has only English words for is told apart, for the screens to word. Any other error says it
    /// in the user's language itself.
    @Test func whatStoodInTheWayIsToldFromTheCode() {
        func cause(_ code: Int32) -> FileFailure.Cause? { FileFailure(posixCode: code).cause }
        #expect(cause(EEXIST) == .nameIsTaken)
        #expect([EPERM, EACCES].allSatisfy { cause($0) == .notAllowed })
        #expect(cause(EROFS) == .volumeIsReadOnly)
        #expect(cause(ENOENT) == .notFound)
        #expect([ENOSPC, EDQUOT].allSatisfy { cause($0) == .noSpace })
        #expect(cause(ENAMETOOLONG) == .nameTooLong)
        #expect(cause(EFBIG) == .tooLarge)
        #expect(cause(EBUSY) == .inUse)
        #expect([ETIMEDOUT, ESTALE, ENOTCONN, EHOSTDOWN, ENXIO].allSatisfy { cause($0) == .unreachable })
        #expect(cause(EIO) == .deviceError)
        #expect(cause(ENOTSUP) == nil)
        #expect(FileFailure(systemError: CocoaError(.fileWriteNoPermission)).cause == nil)
    }

    @Test func theSameFailureIsTheSameDomainAndCode() {
        let first = FileFailure(systemError: CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "/a"]))
        let second = FileFailure(systemError: CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "/b"]))
        #expect(first == second)
        #expect(first != FileFailure(systemError: CocoaError(.fileReadNoPermission)))
    }

    /// What the real gateway throws for a missing file.
    @Test func theGatewayThrowsTheFailure() throws {
        let missing = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        #expect(throws: FileFailure(systemError: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT)))) {
            try FileSystemRepository().rawEntry(at: missing)
        }
    }
}
