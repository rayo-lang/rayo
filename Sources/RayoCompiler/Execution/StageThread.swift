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

/// A worker with enough stack space for the deepest expressions the parser accepts.
struct StageThread: ~Copyable {
    // A nested call can use about 40 KiB per level. Reserve 64 KiB to leave room for other frames.
    private static let stackSize = Parser.nestingLevelLimit * (64 << 10)

    #if canImport(WinSDK)
    private let handle: HANDLE
    #else
    private let handle: pthread_t
    #endif

    /// Return the result after the worker exits, or nil if it could not start.
    static func run<Result>(_ body: () -> Result) -> Result? {
        // Let the worker store its result in the caller's scope.
        var result: Result?
        withoutActuallyEscaping({ result = body() }) { work in
            // Keep the closure at a stable address until the worker has exited.
            var work = work
            withUnsafeMutablePointer(to: &work) { context in
                guard let worker = StageThread(context: context) else {
                    return
                }
                worker.join()
            }
        }

        // Return the worker's result after the join.
        return result
    }
}

private extension StageThread {
    /// Invoke the closure passed through the platform's thread context.
    static func runWork(at context: UnsafeMutableRawPointer?) {
        context?.assumingMemoryBound(to: (() -> Void).self).pointee()
    }

    #if canImport(WinSDK)
    init?(context: UnsafeMutableRawPointer) {
        // Let Windows commit stack pages as the compiler uses them.
        let flags = DWORD(STACK_SIZE_PARAM_IS_A_RESERVATION)
        let start: LPTHREAD_START_ROUTINE = { context in
            StageThread.runWork(at: context)
            return 0
        }

        // Keep the handle for the wait on the calling thread.
        guard let thread = CreateThread(nil, SIZE_T(Self.stackSize), start, context, flags, nil) else {
            return nil
        }
        handle = thread
    }
    #else
    init?(context: UnsafeMutableRawPointer) {
        // Configure the stack before starting the POSIX worker.
        var attributes = pthread_attr_t()
        guard pthread_attr_init(&attributes) == 0 else {
            return nil
        }
        defer { pthread_attr_destroy(&attributes) }
        guard pthread_attr_setstacksize(&attributes, Self.stackSize) == 0 else {
            return nil
        }

        // Glibc uses a numeric thread ID. Darwin and Musl return a pointer.
        #if canImport(Glibc)
        var thread = pthread_t()
        #else
        var thread: pthread_t?
        #endif
        let status = pthread_create(
            &thread,
            &attributes,
            { context in
                StageThread.runWork(at: context)
                return nil
            },
            context,
        )
        guard status == 0 else {
            return nil
        }

        // Keep the joinable thread ID for the calling thread.
        #if !canImport(Glibc)
        guard let thread else {
            preconditionFailure("pthread_create succeeded without returning a thread ID")
        }
        #endif
        handle = thread
    }
    #endif

    /// Wait for thread termination before the caller releases the borrowed closure.
    consuming func join() {
        // Wait for the operating system to confirm that the worker has exited.
        #if canImport(WinSDK)
        defer { CloseHandle(handle) }
        let joined = WaitForSingleObject(handle, INFINITE) == DWORD(WAIT_OBJECT_0)
        #else
        let joined = pthread_join(handle, nil) == 0
        #endif

        // Returning while the worker may still be running would invalidate its closure.
        guard joined else {
            fatalError("Cannot release the compiler's borrowed state before its worker exits")
        }
    }
}
