#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#elseif canImport(CRT)
import CRT
#endif

/// Runs each of `scripts`, SMT-LIB scripts, through the solver, giving it `secondsPerCheck` for each `check-sat`, or as
/// long as each needs where that's nil, and gives what it prints for each, or nil for one it can't run. The solver is
/// the one `RAYO_SOLVER` names, or else the first of Bitwuzla and z3 on the search path. As many scripts run at once as
/// the machine has processors, each through a file of its own, so that a solver reads all of its script while `rayoc`
/// waits for whichever ends first.
func solve(_ scripts: [String], secondsPerCheck: Int?) -> [String?] {
    #if os(Windows)
    return scripts.map { _ in nil }
    #else
    guard let solver = Solver.chosen() else { return scripts.map { _ in nil } }
    let directory = getenv("TMPDIR").map { String(cString: $0) } ?? "/tmp"
    let files = scripts.indices.map { "\(directory)/rayoc-\(getpid())-\($0)" }
    defer { files.forEach { unlink("\($0).smt2"); unlink("\($0).out") } }
    let processors = max(1, sysconf(Int32(_SC_NPROCESSORS_ONLN)))

    var printed: [String?] = scripts.map { _ in nil }
    var running: [pid_t: Int] = [:]
    var next = 0
    while next < scripts.count || !running.isEmpty {
        // Start scripts until each processor has one.
        while next < scripts.count, running.count < processors {
            let (script, output) = ("\(files[next]).smt2", "\(files[next]).out")
            if writeFile(script, Array(scripts[next].utf8)),
               let process = solver.start(on: script, printingTo: output, secondsPerCheck: secondsPerCheck)
            {
                running[process] = next
            }
            next += 1
        }
        if running.isEmpty { continue }

        // Take what the first script to end printed. A solver that ends with an error has printed it.
        var status: Int32 = 0
        let ended = waitpid(-1, &status, 0)
        if ended < 0 && errno == EINTR { continue }
        guard ended > 0 else { break }
        guard let index = running.removeValue(forKey: ended) else { continue }
        printed[index] = readFile("\(files[index]).out").map { String(decoding: $0, as: UTF8.self) }
    }
    return printed
    #endif
}

#if !os(Windows)
/// A solver `rayoc` knows how to run: the program, and the arguments that run a script with any time limit on each
/// `check-sat` in it, since each solver spells that limit its own way.
private struct Solver {
    var program: String
    var arguments: (_ script: String, _ milliseconds: Int?) -> [String]

    /// The solver `RAYO_SOLVER` names, or else the first of Bitwuzla and z3 on the search path, or nil where there's
    /// none of them, or where `RAYO_SOLVER` names one `rayoc` doesn't know how to run.
    static func chosen() -> Solver? {
        if let named = getenv("RAYO_SOLVER").map({ String(cString: $0) }) { return Solver(named) }
        guard let program = ["bitwuzla", "z3"].first(where: isOnSearchPath) else { return nil }
        return Solver(program)
    }

    /// The solver `program` runs, which it knows by the last part of its path, or nil where it's none `rayoc` knows.
    init?(_ program: String) {
        self.program = program
        switch program.split(separator: "/").last {
        case "bitwuzla": arguments = { script, limit in (limit.map { ["-T", "\($0)"] } ?? []) + [script] }
        case "z3": arguments = { script, limit in ["-smt2"] + (limit.map { ["-t:\($0)"] } ?? []) + [script] }
        default: return nil
        }
    }

    /// Whether a directory on the search path holds a program named `name` that this process may run.
    private static func isOnSearchPath(_ name: String) -> Bool {
        let path = getenv("PATH").map { String(cString: $0) } ?? ""
        return path.split(separator: ":").contains { access("\($0)/\(name)", X_OK) == 0 }
    }

    /// Starts the solver on the script at `script`, with its standard output going to the file at `output`, and gives
    /// its process, or nil where it can't start.
    func start(on script: String, printingTo output: String, secondsPerCheck: Int?) -> pid_t? {
        #if canImport(Darwin)
        var actions: posix_spawn_file_actions_t? = nil
        #else
        var actions = posix_spawn_file_actions_t()
        #endif
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 1, output, O_WRONLY | O_CREAT | O_TRUNC, 0o600)

        let all = [program] + arguments(script, secondsPerCheck.map { $0 * 1000 })
        var argv: [UnsafeMutablePointer<CChar>?] = all.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var process: pid_t = 0
        return posix_spawnp(&process, program, &actions, nil, &argv, environ) == 0 ? process : nil
    }
}
#endif
