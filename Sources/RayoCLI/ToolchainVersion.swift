/// The version of the toolchain that `rayo` and `rayoc` are built as, which `VERSION` beside this file holds. The
/// install script names the toolchain's folder by the same file.
package enum ToolchainVersion {
    /// What `tool` prints for `--version`, such as `rayoc 0.8.0`.
    package static func description(of tool: String) -> String {
        // A checkout on Windows may end the file's line in "\r\n", which Swift reads as one newline character.
        let version = String(decoding: PackageResources.VERSION, as: UTF8.self).prefix { !$0.isNewline }
        return "\(tool) \(version)"
    }
}
