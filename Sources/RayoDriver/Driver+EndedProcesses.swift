#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

extension Driver {
    /// Has the system keep how each process that `rayo` runs ended, for `rayo` to read. Call it before `rayo` runs any.
    public static func keepEndedProcesses() {
        #if !os(Windows)
        // Linux forgets a process as it ends where its parent ignores SIGCHLD, as `rayo` may have been started to do.
        signal(SIGCHLD, SIG_DFL)
        #endif
    }
}
