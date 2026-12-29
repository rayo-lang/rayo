@testable import RayoCompiler
import RayoDiagnostics
import RayoSema

/// A target of each platform `rayoc` builds for.
let targets = [
    Target(platform: .macOS, architecture: .arm64), Target(platform: .linux, architecture: .x86_64),
    Target(platform: .windows, architecture: .x86_64),
]

/// The errors the compiler's front end reports for `source` where it compiles for `target`, in source order. The
/// program sees std's prelude, whose own `static if` takes each target's branch too.
func errors(_ source: String, for target: Target) -> [ErrorCode] {
    let compiled = Compiler.parse([Array(source.utf8)])
        .validate(for: target)
    return compiled.diagnostics.inSourceOrder.map(\.code)
}
