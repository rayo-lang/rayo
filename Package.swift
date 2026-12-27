// swift-tools-version: 6.4
import CompilerPluginSupport
import Foundation
import PackageDescription

/// The major release of LLVM whose C API `rayoc` compiles programs with.
let llvmMajorVersion = 23

// The manifest runs from top to bottom, so these lists come before `llvmPrefix` and `lldDirectory`, which read them
// as they are made.
#if os(Windows)
/// The places a package manager installs LLVM `llvmMajorVersion`, and LLD with it, with its headers: none, on Windows.
let packageManagerLLVMPrefixes: [String] = []
let packageManagerLLDPrefixes: [String] = []
#else
/// The places a package manager installs LLVM `llvmMajorVersion` with its headers.
let packageManagerLLVMPrefixes = [
    "/usr/lib/llvm-\(llvmMajorVersion)",
    "/opt/homebrew/opt/llvm@\(llvmMajorVersion)",
    "/opt/homebrew/opt/llvm",
    "/usr/local/opt/llvm@\(llvmMajorVersion)",
    "/usr/local/opt/llvm",
]

/// The places a package manager installs LLD `llvmMajorVersion`, some of them apart from LLVM.
let packageManagerLLDPrefixes = [
    "/usr/lib/llvm-\(llvmMajorVersion)",
    "/opt/homebrew/opt/lld@\(llvmMajorVersion)",
    "/opt/homebrew/opt/lld",
    "/usr/local/opt/lld@\(llvmMajorVersion)",
    "/usr/local/opt/lld",
]
#endif

/// The directory LLVM `llvmMajorVersion` is installed under: `LLVM_PREFIX` when it's set, and otherwise the first
/// of the places a package manager installs it that holds that release.
let llvmPrefix: String = {
    // Read the release installed under each candidate.
    let candidates = Context.environment["LLVM_PREFIX"].map { [manifestPath($0)] } ?? packageManagerLLVMPrefixes
    let installs = candidates.compactMap { candidate in llvmMajorVersion(at: candidate).map { (candidate, $0) } }

    // The first install of the release is the one to build against.
    if let match = installs.first(where: { $0.1 == llvmMajorVersion }) { return match.0 }

    // Without one, the build stops, and says what it found instead.
    let others = installs.map { "LLVM \($0.1) in \($0.0)" }
    fatalError("""
        rayoc builds against LLVM \(llvmMajorVersion), and found it in none of \(candidates)\
        \(others.isEmpty ? "" : ", only \(others.joined(separator: " and "))"): install it as TOOLCHAIN.md says, \
        or set LLVM_PREFIX to the directory it's installed under, then run 'swift package purge-cache'
        """)
}()

/// The directory that holds LLD `llvmMajorVersion`: `LLD_PREFIX`'s `bin` when it's set, and otherwise that of the
/// first of LLVM's prefix and the places a package manager installs LLD that holds that release. Where none does,
/// it is LLVM's own `bin`, so that `rayo` reports LLD missing from there.
let lldDirectory: String = {
    // `LLD_PREFIX` names the install to use.
    if let prefix = Context.environment["LLD_PREFIX"] { return manifestPath(prefix) + "/bin" }

    // Otherwise the first prefix that holds the release is the one, and LLVM's is where none does.
    let candidates = [llvmPrefix] + packageManagerLLDPrefixes
    let prefix = candidates.first { lldMajorVersion(at: $0) == llvmMajorVersion } ?? llvmPrefix
    return prefix + "/bin"
}()

/// `path`, from the environment, as the manifest writes paths: on Windows with each backslash a forward slash,
/// which Windows takes alike and a C string literal holds as it is.
func manifestPath(_ path: String) -> String {
    #if os(Windows)
    path.replacingOccurrences(of: "\\", with: "/")
    #else
    path
    #endif
}

/// The linker flags that have an executable's loader look for its shared libraries in each of `directories`, in
/// order.
func runtimeSearchPathFlags(_ directories: String...) -> [String] {
    directories.flatMap { ["-Xlinker", "-rpath", "-Xlinker", $0] }
}

/// The file name of the executable `name`: on Windows with `.exe`, and elsewhere `name` itself.
func executableName(_ name: String) -> String {
    #if os(Windows)
    name + ".exe"
    #else
    name
    #endif
}

/// The major release of the LLD installed under `prefix`, or nil when none is.
func lldMajorVersion(at prefix: String) -> Int? {
    // A prefix without the `lld` tool holds no LLD.
    guard FileManager.default.fileExists(atPath: prefix + "/bin/" + executableName("lld")) else { return nil }

    // LLD's version file says its release; without one, an LLVM installed with it under the same prefix does.
    let definition = "set(PACKAGE_VERSION \""
    let config = try? String(contentsOfFile: prefix + "/lib/cmake/lld/LLDConfigVersion.cmake", encoding: .utf8)
    // A file written on Windows may end its lines in "\r\n", which Swift reads as one newline character.
    let line = config?.split(whereSeparator: \.isNewline).first { $0.hasPrefix(definition) }
    let major = line.flatMap { Int($0.dropFirst(definition.count).prefix { $0.isNumber }) }
    return major ?? llvmMajorVersion(at: prefix)
}

/// `path`, which the manifest writes into C string literals, stopping the build when it holds a quote or a backslash.
func checkedForDefine(_ path: String) -> String {
    // A quote or a backslash would end or escape the literal early.
    if path.contains("\"") || path.contains("\\") {
        fatalError("rayoc can't be built against an LLVM whose path holds a quote or a backslash: \(path)")
    }
    return path
}

/// The major release of the LLVM installed under `prefix`, or nil when none is.
func llvmMajorVersion(at prefix: String) -> Int? {
    let definition = "#define LLVM_VERSION_MAJOR "
    let config = try? String(contentsOfFile: prefix + "/include/llvm/Config/llvm-config.h", encoding: .utf8)
    // A file written on Windows may end its lines in "\r\n", which Swift reads as one newline character.
    let line = config?.split(whereSeparator: \.isNewline).first { $0.hasPrefix(definition) }
    return line.flatMap { Int($0.dropFirst(definition.count)) }
}

let package = Package(
    name: "Rayo",
    platforms: [.macOS(.v27)],
    products: [
        .executable(name: "rayo", targets: ["rayo"]),
        .executable(name: "rayoc", targets: ["rayoc"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2"),
        .package(url: "https://github.com/swiftlang/swift-syntax.git", from: "604.0.0"),
        // The driver runs processes on Windows through swift-subprocess, and needs none of the Foundation extras its
        // trait adds.
        .package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "1.0.2", traits: []),
    ],
    targets: [
        .macro(name: "RayoDiagnosticsMacros", dependencies: [
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
        ]),
        .target(name: "RayoSource"),
        .target(name: "RayoDiagnostics", dependencies: ["RayoDiagnosticsMacros", "RayoSource"]),
        .target(name: "RayoSyntax", dependencies: ["RayoDiagnostics", "RayoSource"]),
        .target(name: "RayoCheckedModule", dependencies: ["RayoDiagnostics", "RayoSource"]),
        .target(name: "RayoSema", dependencies: ["RayoCheckedModule", "RayoDiagnostics", "RayoSource", "RayoSyntax"]),
        .target(name: "RayoIR", dependencies: ["RayoCheckedModule", "RayoSource"]),
        .target(name: "RayoOwnership", dependencies: [
            "RayoCheckedModule", "RayoDiagnostics", "RayoIR", "RayoSource",
        ]),
        .systemLibrary(name: "CLLVM"),
        .target(name: "CLLVMInstall", cSettings: [
            .define("RAYO_LLVM_MAJOR_VERSION", to: "\(llvmMajorVersion)"),
            .define("RAYO_LLVM_TOOL_DIRECTORY", to: "\"\(checkedForDefine(llvmPrefix + "/bin"))\""),
            .define("RAYO_LLD_DIRECTORY", to: "\"\(checkedForDefine(lldDirectory))\""),
        ]),
        .target(name: "RayoLLVMInstall", dependencies: ["CLLVMInstall"]),
        .target(name: "RayoStd", resources: [.embedInCode("prelude.rayo")]),
        .target(name: "RayoRuntime", resources: [
            .embedInCode("entry.ll"),
            .embedInCode("panic.ll"),
            .embedInCode("host-posix.ll"),
            .embedInCode("host-windows.ll"),
        ]),
        .target(
            name: "LLVM",
            dependencies: ["CLLVM"],
            linkerSettings: [
                .unsafeFlags(["-L\(llvmPrefix)/lib"]),
                // LLVM's shared library is `libLLVM` in every install, whose other names differ from one to another.
                // MSVC can't build LLVM as one shared library, so Windows links the one that holds LLVM's C API.
                .linkedLibrary("LLVM", .when(platforms: [.macOS, .linux])),
                .linkedLibrary("LLVM-C", .when(platforms: [.windows])),
                // An executable looks for LLVM's library first in the lib beside its bin, so a toolchain's own copy
                // wins, and then in the install it was built against. Windows' loader looks beside the executable
                // first on its own.
                .unsafeFlags(
                    runtimeSearchPathFlags("$ORIGIN/../lib", "\(llvmPrefix)/lib"),
                    .when(platforms: [.linux]),
                ),
                .unsafeFlags(
                    runtimeSearchPathFlags("@loader_path/../lib", "\(llvmPrefix)/lib"),
                    .when(platforms: [.macOS]),
                ),
            ],
        ),
        .target(
            name: "RayoLLVM",
            dependencies: ["LLVM", "RayoCheckedModule", "RayoIR", "RayoOwnership", "RayoRuntime", "RayoSource"],
        ),
        .target(
            name: "RayoCLI",
            dependencies: [.product(name: "ArgumentParser", package: "swift-argument-parser")],
            resources: [.embedInCode("VERSION")],
        ),
        .target(name: "RayoCompiler", dependencies: [
            "RayoDiagnostics", "RayoSyntax", "RayoSema", "RayoCheckedModule", "RayoIR", "RayoOwnership", "RayoLLVM",
            "RayoSource", "RayoStd",
        ]),
        .executableTarget(
            name: "rayoc",
            dependencies: [
                "RayoCLI", "RayoCompiler", .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            // Static Windows builds must link Dispatch and its block support explicitly for Foundation.
            linkerSettings: [
                .linkedLibrary("dispatch", .when(platforms: [.windows])),
                .linkedLibrary("BlocksRuntime", .when(platforms: [.windows])),
            ],
        ),
        .target(name: "RayoDriver", dependencies: [
            "RayoCLI",
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
            "RayoLLVMInstall",
            .product(name: "Subprocess", package: "swift-subprocess", condition: .when(platforms: [.windows])),
        ]),
        .executableTarget(name: "rayo", dependencies: ["RayoDriver"]),
        .testTarget(name: "RayoSourceTests", dependencies: ["RayoSource"]),
        .testTarget(name: "RayoDiagnosticsTests", dependencies: ["RayoDiagnostics"]),
        .testTarget(name: "RayoDiagnosticsMacrosTests", dependencies: [
            "RayoDiagnosticsMacros",
            .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
        ]),
        .target(
            name: "RayoSyntaxTestSupport",
            dependencies: ["RayoDiagnostics", "RayoSource", "RayoSyntax"],
            path: "Tests/RayoSyntaxTestSupport",
        ),
        .testTarget(
            name: "RayoSyntaxTests",
            dependencies: ["RayoDiagnostics", "RayoSource", "RayoSyntax", "RayoSyntaxTestSupport"]
        ),
        .target(name: "SnapshotTesting", path: "Tests/SnapshotTesting"),
        .target(
            name: "RayoSemaTestSupport",
            dependencies: ["RayoSyntax", "RayoSyntaxTestSupport"],
            path: "Tests/RayoSemaTestSupport",
        ),
        .testTarget(
            name: "RayoSemaTests",
            dependencies: [
                "RayoCheckedModule", "RayoDiagnostics", "RayoSema", "RayoSemaTestSupport", "RayoSyntax",
                "RayoSyntaxTestSupport", "SnapshotTesting",
            ],
            exclude: ["Snapshots"],
        ),
        .testTarget(name: "RayoCompilerTests", dependencies: [
            "LLVM",
            "RayoCompiler", "RayoDiagnostics", "RayoLLVM", "RayoOwnership", "RayoSema", "RayoSource", "RayoSyntax",
        ]),
        .target(name: "ToolStandIn", path: "Tests/ToolStandIn"),
        .executableTarget(name: "tool-stand-in", dependencies: ["ToolStandIn"], path: "Tests/tool-stand-in"),
        // The driver's tests run the built `rayo`, `rayoc` and `tool-stand-in`, so they depend on all three.
        .testTarget(name: "RayoDriverTests", dependencies: [
            "rayo", "rayoc", "tool-stand-in", "RayoDriver", "RayoLLVMInstall", "RayoRuntime", "ToolStandIn",
        ]),
        .target(
            name: "RayoLoweringTestSupport",
            dependencies: [
                "RayoDiagnostics", "RayoIR", "RayoSema", "RayoSemaTestSupport", "RayoSource", "RayoSyntax",
                "RayoSyntaxTestSupport",
            ],
            path: "Tests/RayoLoweringTestSupport",
        ),
        .testTarget(name: "RayoIRTests", dependencies: [
            "RayoCheckedModule", "RayoIR", "RayoLoweringTestSupport", "RayoSemaTestSupport", "RayoSource",
            "RayoSyntax", "SnapshotTesting",
        ], exclude: ["Snapshots"]),
        .testTarget(name: "RayoOwnershipTests", dependencies: [
            "RayoCheckedModule", "RayoDiagnostics", "RayoIR", "RayoLoweringTestSupport", "RayoOwnership",
        ]),
        .testTarget(name: "LLVMTests", dependencies: ["LLVM"]),
        .target(name: "RayoLLVMTestSupport", path: "Tests/RayoLLVMTestSupport"),
        .testTarget(name: "RayoLLVMTests", dependencies: [
            "LLVM", "RayoCheckedModule", "RayoIR", "RayoLLVM", "RayoLLVMInstall", "RayoLLVMTestSupport",
            "RayoLoweringTestSupport", "RayoOwnership", "RayoRuntime", "RayoSource",
        ]),
    ],
)

// A target that imports the binding, however indirectly, loads CLLVM too, and so reads LLVM's headers.
for target in package.targets where readsLLVMHeaders(target, among: package.targets) {
    target.swiftSettings = (target.swiftSettings ?? []) + [.unsafeFlags(["-Xcc", "-I\(llvmPrefix)/include"])]
}

/// Whether `target` reads LLVM's headers, directly or through others of `targets`.
func readsLLVMHeaders(_ target: Target, among targets: [Target]) -> Bool {
    target.dependencies.contains { dependency in
        switch dependency {
        // A dependency reaches LLVM's headers when it is CLLVM, or one of `targets` that depends on it and whose
        // module a dependent imports. Nothing imports an executable's module: the driver's tests depend on `rayoc`
        // only to run it.
        case .targetItem(let name, _), .byNameItem(let name, _):
            return name == "CLLVM" || targets.contains { candidate in
                candidate.name == name && candidate.type != .executable && readsLLVMHeaders(candidate, among: targets)
            }

        // A product of another package never reaches them.
        default:
            return false
        }
    }
}
