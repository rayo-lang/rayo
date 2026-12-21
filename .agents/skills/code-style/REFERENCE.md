# Layout examples

## A short function with three steps

```swift
func loadSettings(from path: borrowing String) throws -> Settings {
    // Read the settings file, keeping the defaults if it is missing.
    guard let bytes = try readIfPresent(path) else {
        return .defaults
    }

    // Upgrade older files before checking the current settings.
    let stored = try decodeSettings(consume bytes)
    let settings = try migrate(consume stored)

    // Reject combinations that are valid individually but conflict when used together.
    try validateCombinations(settings)
    return consume settings
}
```

The comments explain the fallback, the order of migration and validation, and the kind of error the final check catches. Each section keeps its related statements together.

## Patterns that share a body

```swift
switch status {
case .waiting,
    .running:
    false
case .finished:
    true
}
```
