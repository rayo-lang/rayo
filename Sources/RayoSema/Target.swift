/// The machine a program is compiled for: its operating system and its processor, which together decide what C's
/// types are there.
public struct Target: Hashable, Sendable {
    /// An operating system `rayoc` compiles for, whose raw value is the name a `static if` gives it.
    public enum Platform: String, CaseIterable, Hashable, Sendable {
        case macOS
        case linux
        case windows
    }

    /// A processor `rayoc` compiles for.
    public enum Architecture: Hashable, Sendable {
        case x86_64
        case arm64
    }

    public let platform: Platform
    public let architecture: Architecture

    public init(platform: Platform, architecture: Architecture) {
        self.platform = platform
        self.architecture = architecture
    }

    /// The machine `rayoc` runs on, which it compiles for.
    public static var host: Target {
        #if os(macOS)
        let platform = Platform.macOS
        #elseif os(Linux)
        let platform = Platform.linux
        #elseif os(Windows)
        let platform = Platform.windows
        #else
        #error("rayoc runs on macOS, Linux and Windows")
        #endif

        #if arch(x86_64)
        let architecture = Architecture.x86_64
        #elseif arch(arm64)
        let architecture = Architecture.arm64
        #else
        #error("rayoc runs on x86-64 and ARM64 processors")
        #endif

        return Target(platform: platform, architecture: architecture)
    }

    /// Whether C's `long` is 32 bits wide, as Windows has it, where every other platform has 64.
    var hasNarrowLong: Bool { platform == .windows }

    /// Whether C's `char` is signed, as everywhere but Linux on ARM64 has it.
    var hasSignedChar: Bool { !(platform == .linux && architecture == .arm64) }
}
