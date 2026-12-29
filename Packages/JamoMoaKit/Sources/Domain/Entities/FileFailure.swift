import Foundation

/// Why a file operation failed — what a port throws instead of the system's error object, which never crosses into
/// the Domain. The Domain records that an operation failed and why; the words a person reads for it are the screens' —
/// for every ``Cause`` they know, and around ``systemText`` for the rest.
public nonisolated struct FileFailure: Error, Sendable, Equatable {
    /// What stood in the way, where the app knows it.
    public enum Cause: Sendable, Equatable, CaseIterable {
        /// Another item already has the name. What to do about it is the user's: the item in the way stays.
        case nameIsTaken
        /// A rename that wasn't tried because the volume might have lost the item over it: the item is as it was, and
        /// its name can be changed elsewhere.
        case mayLoseItem
        /// The folder lists the item, and the volume doesn't find it under the name: the volume is asked for every name
        /// composed, and another device stored this one decomposed. Its name can be changed elsewhere.
        case nameOutOfReach
        /// A rename that was made and taken back, or not made, because the mark that has macOS check a download couldn't
        /// be kept. Trying again comes to the same, unless the way to the item gets shorter.
        case losesDownloadMark
        /// A copy that wasn't made because the volume can't keep something the file comes with: a resource fork or an
        /// extended attribute. Nothing of the copy is left.
        case losesForkOrAttribute
        /// A copy that wasn't made because the volume can't store a symbolic link: the item, or one in the folder.
        /// Nothing of the copy is left.
        case losesLink
        /// A folder that was to go into itself, or into a folder in it.
        case goesIntoItself
        /// A socket, a pipe or a device: there is nothing in it to take.
        case hasNoContents
        /// The item is locked, or the app has no access.
        case notAllowed
        case volumeIsReadOnly
        case notFound
        case noSpace
        case nameTooLong
        case tooLarge
        case inUse
        /// The server or the disk doesn't answer.
        case unreachable
        /// The disk or the server answers with an error of its own.
        case deviceError
    }

    /// The system's name for the failure — its error domain and code. Nothing in the app branches on it.
    public let domain: String
    public let code: Int
    /// What the system said about the failure, in its own words — carried for the screen to show as the system's, never
    /// read, parsed or worded on the way. Empty where the Domain found the failure itself.
    public let systemText: String
    public let cause: Cause?

    public init(domain: String, code: Int, systemText: String, cause: Cause? = nil) {
        self.domain = domain
        self.code = code
        self.systemText = systemText
        self.cause = cause
    }

    /// The same failure, with what it came to: ``Cause/losesDownloadMark`` rather than what kept the mark from being
    /// put back.
    public func comingTo(_ cause: Cause) -> FileFailure {
        FileFailure(domain: domain, code: code, systemText: systemText, cause: cause)
    }

    /// A name its folder holds twice, in one form and the other, which the volume takes for one name: the other item
    /// has it. What a volume that could tell the two apart would answer a rename with.
    static let nameHeldTwice = FileFailure(domain: NSPOSIXErrorDomain, code: Int(POSIXError.EEXIST.rawValue),
                                           systemText: "", cause: .nameIsTaken)

    /// A folder that was to be copied into itself. A copy made there would go into the copy, and so on without end.
    static let goesIntoItself = FileFailure(domain: NSPOSIXErrorDomain, code: Int(POSIXError.EINVAL.rawValue),
                                            systemText: "", cause: .goesIntoItself)

    /// A socket, a pipe or a device that was to go into an archive, with nothing else: it has no contents to put there.
    static let hasNoContents = FileFailure(domain: NSPOSIXErrorDomain, code: Int(POSIXError.ENOTSUP.rawValue),
                                           systemText: "", cause: .hasNoContents)

    /// A folder whose volume was disconnected under it: nothing leads to it until the server or the disk is connected
    /// again. What the system answers once the device is gone.
    public static let volumeGone = FileFailure(domain: NSPOSIXErrorDomain, code: Int(POSIXError.ENXIO.rawValue),
                                               systemText: "", cause: .unreachable)

    /// The same failure: the same error domain, code and cause.
    public static func == (lhs: FileFailure, rhs: FileFailure) -> Bool {
        lhs.domain == rhs.domain && lhs.code == rhs.code && lhs.cause == rhs.cause
    }
}
