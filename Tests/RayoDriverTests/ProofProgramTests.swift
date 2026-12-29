import Foundation
import Testing

/// The repository's `examples` directory, found from this file's place in `Tests/RayoDriverTests/`.
private let examples = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("examples")

/// Each version's proof program: every `.rayo` file in a directory of `examples` named for a version, as `v0.1` is.
private func proofPrograms() throws -> [URL] {
    let directories = try FileManager.default.contentsOfDirectory(at: examples, includingPropertiesForKeys: nil)
    let versions = directories.filter { $0.lastPathComponent.wholeMatch(of: /v[0-9]+(\.[0-9]+)+/) != nil }
    return try versions.flatMap { version in
        try FileManager.default.contentsOfDirectory(at: version, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "rayo" }
    }
}

struct ProofProgramTests {
    @Test func `the proof programs are found, so the test that runs them has cases to run`() throws {
        #expect(try !proofPrograms().isEmpty)
    }

    @Test(arguments: try proofPrograms(), [["--debug"], ["--release"]])
    func `a version's proof program prints the output beside it, in debug and in release`(
        program: URL, mode: [String],
    ) throws {
        let expected = program.deletingPathExtension().appendingPathExtension("out")
        let output = try String(contentsOf: expected, encoding: .utf8)
        // `rayo(_:in:)` leaves the files that hold the output streams where it runs, so it runs apart from `examples`.
        let result = try withTemporaryDirectory { rayo(["run"] + mode + [program.path], in: $0) }
        #expect(result == CommandResult(exitCode: 0, output: output, errors: ""))
    }

    @Test(arguments: try proofPrograms())
    func `a struct's header that lacks its '(' is one error in a version's proof program`(program: URL) throws {
        let source = try String(contentsOf: program, encoding: .utf8)
        for header in source.matches(of: /(?m)^struct \w+(\()/) {
            // Leave a space for the `(`, so the struct keeps its name.
            let broken = source.replacingCharacters(in: header.1.startIndex..<header.1.endIndex, with: " ")
            let result = try withTemporaryDirectory { directory in
                rayo(["check", try save(broken, as: "broken.rayo", in: directory)], in: directory)
            }

            // Every use of the struct reports nothing more.
            #expect(result.errors.matches(of: /error\[/).count == 1, "\(header.0): \(result.errors)")
            #expect(result.errors.contains("error[E0105]"))
        }
    }
}
