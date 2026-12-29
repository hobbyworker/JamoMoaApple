/// Why something kept between launches couldn't be read — what a store throws instead of calling it "nothing kept".
/// Nothing kept is an empty value; a value that is there but can't be read is this failure, so a list that is saved
/// whole is never written over by one that was taken for empty.
public nonisolated enum StoreFailure: Error, Sendable, Equatable {
    /// Something is kept, in a form this build can't read — one another build wrote, or a damaged one.
    case unreadable
}
