#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#elseif canImport(WinSDK)
import WinSDK
#endif

/// What tells one file on the host from every other: the volume it lies on, and its number there. All paths and links
/// that lead to a file give the same identity.
struct FileIdentity: Equatable, ~Copyable {
    #if os(Windows)
    private let volume: UInt64
    private let file: UInt128
    #else
    private let volume: dev_t
    private let file: ino_t
    #endif

    /// Finds the file that `path` leads to, following links, without reading it. Returns nil where there is none, or
    /// the host can't tell which it is.
    init?(ofFileAt path: borrowing String) {
        #if os(Windows)
        // Ask for no access to the contents, and share the file, so that a process that has it open doesn't stop this.
        let sharing = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        let opened = path.withCString(encodedAs: UTF16.self) { path in
            CreateFileW(path, 0, sharing, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle = opened, handle != INVALID_HANDLE_VALUE else {
            return nil
        }
        defer { CloseHandle(handle) }

        // Take the 128-bit number, since ReFS doesn't keep the 64-bit one unique.
        var identity = FILE_ID_INFO()
        if GetFileInformationByHandleEx(handle, FileIdInfo, &identity, DWORD(MemoryLayout<FILE_ID_INFO>.size)) {
            volume = identity.VolumeSerialNumber
            file = withUnsafeBytes(of: identity.FileId) { $0.loadUnaligned(as: UInt128.self) }
            return
        }

        // File systems without 128-bit numbers, such as FAT, have only the 64-bit one.
        var information = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &information) else {
            return nil
        }
        volume = UInt64(information.dwVolumeSerialNumber)
        file = UInt128(information.nFileIndexHigh) << 32 | UInt128(information.nFileIndexLow)
        #else
        // Ask about the file that a link leads to, not the link.
        var status = stat()
        guard stat(path, &status) == 0 else {
            return nil
        }
        volume = status.st_dev
        file = status.st_ino
        #endif
    }
}
