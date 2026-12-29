import Darwin
import Domain
import Foundation

extension FileFailure {
    /// An error the system threw, as the Domain's failure — the one place in the app where an error object becomes a
    /// value, so no error object crosses a port. What the system said goes along as the failure's text: a POSIX call's
    /// bare code worded the way the C library words that code, any other error's own description.
    init(systemError error: any Error) {
        let error = error as NSError
        self.init(domain: error.domain, code: error.code, systemText: Self.systemText(of: error),
                  cause: error.domain == NSPOSIXErrorDomain ? Self.cause(of: Int32(error.code)) : nil)
    }

    /// A failed call's `errno`.
    init(posixCode code: Int32) {
        self.init(systemError: NSError(domain: NSPOSIXErrorDomain, code: Int(code)))
    }

    /// What a POSIX code says stood in the way. The C library words the codes in English alone, so the ones a file
    /// operation can meet are told apart here for the screens to word.
    private static func cause(of code: Int32) -> Cause? {
        switch code {
        case EEXIST, ENOTEMPTY:           .nameIsTaken
        case EPERM, EACCES, EAUTH:        .notAllowed
        case EROFS:                       .volumeIsReadOnly
        case ENOENT:                      .notFound
        case ENOSPC, EDQUOT:              .noSpace
        case ENAMETOOLONG:                .nameTooLong
        case EFBIG:                       .tooLarge
        case EBUSY, ETXTBSY, EAGAIN:      .inUse
        case ENXIO, ENODEV, ESTALE, ENOTCONN, ECONNRESET, ECONNREFUSED, ETIMEDOUT, EPIPE,
             EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH, ENETRESET: .unreachable
        case EIO:                         .deviceError
        default:                          nil
        }
    }

    private static func systemText(of error: NSError) -> String {
        let describes = error.userInfo[NSLocalizedDescriptionKey] != nil
        if error.domain == NSPOSIXErrorDomain, !describes {
            return String(cString: strerror(Int32(error.code)))
        }
        return error.localizedDescription
    }
}
