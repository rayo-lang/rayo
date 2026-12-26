import RayoCompiler

/// Files for one test, with a record of which paths the compiler read and what it wrote.
struct InMemoryFileSystem: FileSystem, ~Copyable {
    private let sources: [String: [UInt8]]
    private let writable: Bool
    private(set) var readPaths: [String] = []
    private(set) var written: [String: [UInt8]] = [:]

    init(_ sources: consuming [String: [UInt8]] = [:], writable: consuming Bool = true) {
        self.sources = consume sources
        self.writable = consume writable
    }

    mutating func read(_ path: borrowing String) -> [UInt8]? {
        readPaths.append(copy path)
        return written[copy path] ?? sources[copy path]
    }

    mutating func write(_ bytes: borrowing [UInt8], to path: borrowing String) -> Bool {
        guard writable else {
            return false
        }
        written[copy path] = copy bytes
        return true
    }

    /// Each path is a file of its own here, since nothing links one to another.
    func isSameFile(_ path: borrowing String, as other: borrowing String) -> Bool {
        copy path == copy other
    }
}
