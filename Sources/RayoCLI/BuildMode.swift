import ArgumentParser

/// The build mode that `build` and `run` compile in, spelled as both `rayo` and `rayoc` take it.
package enum BuildMode: String, EnumerableFlag {
    case debug = "--debug"
    case release = "--release"

    package static func help(for value: Self) -> ArgumentHelp? {
        switch value {
        case .debug:
            "Disable optimisation and panic on integer overflow."
        case .release:
            "Optimise and wrap on integer overflow (default)."
        }
    }
}
