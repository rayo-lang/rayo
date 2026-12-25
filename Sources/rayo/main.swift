import Foundation
import RayoDriver

// A standard stream that `rayo` started without becomes the null device before any file takes its place.
Driver.openMissingStandardStreams()

// How each process that `rayo` runs ended is kept for `rayo` to read.
Driver.keepEndedProcesses()

// A request to stop, such as a signal, ends the command and removes its temporary files before it ends `rayo`.
let stopRequests = StopRequests()

// The `rayo` that runs is the file the system started, not a link to it, so `rayoc`, clang and LLD are found beside
// that file.
let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
let environment = ProcessInfo.processInfo.environment
let exitCode = await Driver.run(
    Array(CommandLine.arguments.dropFirst()),
    compiler: Driver.compiler(in: environment, beside: executable),
    streams: StandardStreams(),
    environment: environment,
    linkTools: Driver.linkTools(beside: executable),
    stopRequests: stopRequests,
)
exit(exitCode)
