#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#elseif canImport(WinSDK)
import WinSDK
#endif
import RayoSyntax

/// Runs the compiler with enough stack space for the deepest expressions the parser accepts.
enum StageThread {
    /// The bytes of stack the thread reserves. A release build's stages take up to about 40 KiB of it for a level of
    /// nested calls, and a debug build's about 16 KiB, and less for a block in either, so it reserves 64 KiB a level.
    static let stackSize = Parser.nestingLevelLimit * (64 << 10)

    /// Wait for the worker to finish and return its result, or nil if startup fails.
    static func run<Result>(_ body: () -> Result) -> Result? {
        var result: Result?
        let ran = withoutActuallyEscaping({ result = body() }) { work in runOnNewThread(work) }
        return ran ? result : nil
    }

    /// Keep the closure alive until the worker finishes using its address.
    private static func runOnNewThread(_ work: @escaping () -> Void) -> Bool {
        // Pass the closure to the platform's thread entry point.
        var work = work
        return withUnsafeMutablePointer(to: &work) { context in
            #if canImport(WinSDK)
            // Reserve the stack and let Windows commit pages as the compiler uses them.
            let flags = DWORD(STACK_SIZE_PARAM_IS_A_RESERVATION)
            let start: LPTHREAD_START_ROUTINE = { context in
                StageThread.runWork(at: context)
                return 0
            }
            guard let thread = CreateThread(nil, SIZE_T(stackSize), start, context, flags, nil) else {
                return false
            }

            // Wait for the worker before releasing its handle.
            WaitForSingleObject(thread, INFINITE)
            CloseHandle(thread)
            return true
            #else
            // Set the stack size before starting the POSIX worker.
            var attributes = pthread_attr_t()
            pthread_attr_init(&attributes)
            defer { pthread_attr_destroy(&attributes) }
            guard pthread_attr_setstacksize(&attributes, stackSize) == 0 else {
                return false
            }

            // Glibc uses a numeric thread ID. Darwin and Musl return a pointer.
            #if canImport(Glibc)
            var thread = pthread_t()
            let code = pthread_create(&thread, &attributes, { StageThread.runWork(at: $0); return nil }, context)
            guard code == 0 else {
                return false
            }
            #else
            var started: pthread_t?
            let code = pthread_create(&started, &attributes, { StageThread.runWork(at: $0); return nil }, context)
            guard code == 0, let thread = started else {
                return false
            }
            #endif

            // Wait for the worker before the closure leaves scope.
            pthread_join(thread, nil)
            return true
            #endif
        }
    }

    /// Invoke the closure passed through the platform's thread context.
    private static func runWork(at context: UnsafeMutableRawPointer?) {
        context?.assumingMemoryBound(to: (() -> Void).self).pointee()
    }
}
