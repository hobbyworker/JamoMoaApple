import Foundation

/// A name as an archive carries it to another system: composed, and one Windows allows. One it doesn't is enough to stop
/// Windows from unpacking the rest of the archive, and some it doesn't even list.
nonisolated enum PortableName {
    /// `name` composed (``NameForm``), with an underscore — what Windows itself puts there — for each character it
    /// refuses: the reserved ones, control characters, and a space or a full stop at the end. (A slash in a name shown
    /// by Finder is a colon on disk, so it is among them.) A name Windows keeps for a device, whatever its extension,
    /// gets one after it: `aux.txt` is `aux_.txt`.
    static func of(_ name: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in NameForm.composed(name).unicodeScalars {
            scalars.append(isRefused(scalar) ? "_" : scalar)
        }
        if let last = scalars.last, last == " " || last == "." {
            scalars.removeLast()
            scalars.append("_")
        }
        let base = scalars.prefix { $0 != "." }
        if isDevice(String(base)) { scalars.insert("_", at: base.endIndex) }
        return String(scalars)
    }

    /// Whether ``of(_:)`` changes more than the form of `name`: the two read differently.
    static func changesText(of name: String) -> Bool {
        // `String ==` is canonical equivalence — the composed and decomposed forms are the same text to it.
        of(name) != name
    }

    /// Whether Windows takes `base` — a name up to its first full stop — for a device, in any case and whatever spaces
    /// come after it: the console, a printer, a serial port.
    private static func isDevice(_ base: String) -> Bool {
        let name = String(base.reversed().drop { $0 == " " }.reversed()).lowercased()
        if ["con", "prn", "aux", "nul", "conin$", "conout$"].contains(name) { return true }
        guard name.hasPrefix("com") || name.hasPrefix("lpt") else { return false }
        let port = name.dropFirst(3)
        return port.count == 1 && "123456789¹²³".contains(port)
    }

    private static func isRefused(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "\\", "/", ":", "*", "?", "\"", "<", ">", "|": true
        default: scalar.value < 0x20
        }
    }
}
