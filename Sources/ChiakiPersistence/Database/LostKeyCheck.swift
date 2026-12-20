/// What opening the database found when it checked whether the key that sealed its secrets is gone.
public enum LostKeyCheck: Hashable, Sendable {
    /// The key is there, so nothing was removed.
    case keyPresent

    /// No key exists and nothing is sealed, as on a first launch.
    case nothingSealed

    /// No key exists, so the secrets it had sealed were removed.
    case secretsForgotten

    /// The key could not be read, so the check was skipped and nothing was removed.
    case keyUnreadable(PersistenceError)

    /// The database may be sealed by another build's key, so the check was skipped.
    case notOwned
}
