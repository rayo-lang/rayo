# A short function with three steps

```swift
func loadSettings(from path: String) throws -> Settings {
    // A missing settings file means the user has kept the defaults.
    guard let bytes = try readIfPresent(path) else {
        return .defaults
    }

    // Upgrade older files before checking the current settings.
    let stored = try decodeSettings(bytes)
    let settings = try migrate(stored)

    // Reject combinations that are valid individually but conflict when used together.
    try validateCombinations(settings)
    return settings
}
```

The comments explain the fallback, the order of migration and validation, and the kind of error the final check catches. Each section keeps its related statements together.
