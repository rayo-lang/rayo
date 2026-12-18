import RayoDiagnostics

/// Each command can stop at a different stage. Only accepted results reach the command line.
protocol CompilationResult: ~Copyable {
    associatedtype Value: CompilerOutput

    consuming func accepted(reporting errors: inout [Diagnostic]) throws(CompilationError) -> Value
}

extension Compilation: CompilationResult where Value: CompilerOutput {}
