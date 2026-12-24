import RayoDiagnostics
import RayoSource

/// Why code may not change a place, and where the source names what refuses the change.
struct ChangeRefusal: ~Copyable {
    var error: ErrorCode
    var range: SourceLocation
}
