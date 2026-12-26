#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#elseif canImport(CRT)
import CRT
#endif
import RayoCompiler

/// Reads and writes binary files on the host, including paths that require UTF-16 on Windows.
struct LocalFileSystem: FileSystem, ~Copyable {
    func read(_ path: borrowing String) -> [UInt8]? {
        // Binary mode preserves byte offsets used in diagnostics.
        guard let handle = openFile(path, mode: "rb") else {
            return nil
        }
        defer { fclose(handle) }

        // Read in chunks so the file size need not be known in advance.
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = fread(&buffer, 1, buffer.count, handle)
            bytes.append(contentsOf: buffer[0..<count])
            if count < buffer.count { break }
        }

        // A short read can mean either end of file or an I/O error.
        return ferror(handle) != 0 ? nil : bytes
    }

    func write(_ bytes: borrowing [UInt8], to path: borrowing String) -> Bool {
        // Replace the destination with the exact bytes produced by the emitter.
        guard let handle = openFile(path, mode: "wb") else {
            return false
        }
        let written = bytes.withUnsafeBytes { fwrite($0.baseAddress, 1, $0.count, handle) }

        // Closing the file can reveal a buffered write failure.
        return fclose(handle) == 0 && written == bytes.count
    }

    func isSameFile(_ path: borrowing String, as other: borrowing String) -> Bool {
        guard let identity = FileIdentity(ofFileAt: path),
              let otherIdentity = FileIdentity(ofFileAt: other)
        else {
            return false
        }
        return identity == otherIdentity
    }

    /// Opens the file at `path` as `fopen` does with `mode`, or returns nil where it can't.
    private func openFile(_ path: borrowing String, mode: borrowing String) -> UnsafeMutablePointer<FILE>? {
        #if os(Windows)
        // `fopen` reads a path in the system's code page, which can't hold every name; `_wfsopen` reads UTF-16. It
        // shares the file as `fopen` does, where `_wfopen_s` would keep every other process from opening it meanwhile.
        path.withCString(encodedAs: UTF16.self) { path in
            mode.withCString(encodedAs: UTF16.self) { mode in _wfsopen(path, mode, _SH_DENYNO) }
        }
        #else
        fopen(path, mode)
        #endif
    }
}
