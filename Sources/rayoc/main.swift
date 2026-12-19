#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#elseif canImport(CRT)
import CRT
#endif
import ArgumentParser
import RayoCLI
import RayoCompiler
#if RAYO_BENCHMARK
import RayoBenchmark
#endif

/// The C library's descriptors for standard output and standard error.
#if os(Windows)
// The Windows C runtime numbers its standard descriptors as POSIX does.
let standardOutput: Int32 = 1
let standardError: Int32 = 2
#else
let standardOutput = STDOUT_FILENO
let standardError = STDERR_FILENO
#endif

/// Writes all of `text` to `descriptor`, retrying after a partial or interrupted write.
func writeAll(_ text: String, to descriptor: Int32) {
    var bytes = Array(text.utf8)[...]
    while !bytes.isEmpty {
        // Retry interrupted writes without losing any bytes.
        let written = bytes.withUnsafeBytes { writeSome(to: descriptor, $0) }
        if written < 0 && errno == EINTR { continue }

        // After a partial write, send only the remaining bytes.
        if written <= 0 { return }
        bytes = bytes.dropFirst(written)
    }
}

/// Writes what it can of `bytes` to `descriptor`, and returns how many it wrote, or -1 when the write fails.
func writeSome(to descriptor: Int32, _ bytes: UnsafeRawBufferPointer) -> Int {
    #if os(Windows)
    // The Windows C runtime's `_write` takes the count as an `unsigned int`, and returns an `int`.
    Int(_write(descriptor, bytes.baseAddress, UInt32(bytes.count)))
    #else
    write(descriptor, bytes.baseAddress, bytes.count)
    #endif
}

#if os(Windows)
// The Windows C runtime writes a newline to a descriptor in text mode as "\r\n"; binary mode writes it as itself.
_ = _setmode(standardOutput, _O_BINARY)
_ = _setmode(standardError, _O_BINARY)
#endif

do {
    // Resolve the requested operation before opening any files.
    let arguments = Array(CommandLine.arguments.dropFirst())
    try CommandOptions.validate(arguments)
    let options = try Rayoc.parse(arguments)
    let invocation = CompilerInvocation(
        path: options.file,
        additionalFiles: options.additionalFiles,
        moduleName: .init(options.moduleName),
        product: options.library ? .library : nil,
        output: try options.output(),
    )

    // Compile against the host file system.
    var files = LocalFileSystem()
    #if RAYO_BENCHMARK
    let measurement = pipeline_begin()
    #endif
    let result = Compiler.run(invocation, files: &files)
    #if RAYO_BENCHMARK
    pipeline_end(measurement)
    #endif

    // Keep program dumps separate from diagnostics.
    writeAll(result.standardOutput, to: standardOutput)
    writeAll(result.errors, to: standardError)
    exit(result.exitCode)
} catch {
    // A request for help exits successfully without compiling.
    let message = Rayoc.fullMessage(for: error)
    if Rayoc.exitCode(for: error) == .success {
        writeAll(message, to: standardOutput)
        exit(0)
    }

    // Invalid arguments have a distinct exit code from compilation errors.
    writeAll(message + "\n", to: standardError)
    exit(2)
}
