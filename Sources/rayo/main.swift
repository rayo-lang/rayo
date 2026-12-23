import Foundation
import RayoDriver

// A standard stream that `rayo` started without becomes the null device before any file takes its place.
Driver.openMissingStandardStreams()

// The requests to stop are taken over before anything starts a thread, through which a signal would end `rayo` at once.
let stopRequests = StopRequests()

// The `rayo` that runs is the file the system started, not a link to it, so `rayoc`, clang and LLD are found beside
// that file.
let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
let environment = ProcessInfo.processInfo.environment
let result = await Driver.run(
    Array(CommandLine.arguments.dropFirst()),
    compiler: Driver.compiler(in: environment, beside: executable),
    processOutput: .inherited,
    environment: environment,
    linkTools: Driver.linkTools(beside: executable),
    stopRequests: stopRequests,
)

// What can't be written has nowhere else to go, so a failed write leaves only the exit code.
try? FileHandle.standardOutput.write(contentsOf: Data(result.output.utf8))
try? FileHandle.standardError.write(contentsOf: Data(result.errors.utf8))
exit(result.exitCode)
