#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#elseif canImport(WinSDK)
import WinSDK
#endif

/// A native thread that joins before its caller resumes.
struct Thread: ~Copyable {
    #if canImport(WinSDK)
    private let handle: HANDLE
    #else
    private let handle: pthread_t
    #endif

    /// Run `body` with the requested stack size in bytes. Return nil if the thread cannot start.
    static func run<Result>(stackSize: Int, _ body: () -> Result) -> Result? {
        // Require a positive byte count on every platform.
        guard stackSize > 0 else {
            return nil
        }

        // Let the worker store its result in the caller's scope.
        var result: Result?
        withoutActuallyEscaping({ result = body() }) { work in
            // Keep the closure at a stable address until the worker has exited.
            var work = work
            withUnsafeMutablePointer(to: &work) { context in
                guard let worker = Thread(stackSize: stackSize, context: context) else {
                    return
                }
                worker.join()
            }
        }

        // Return the worker's result after the join.
        return result
    }
}

private extension Thread {
    /// Invoke the closure passed through the platform's thread context.
    static func runWork(at context: UnsafeMutableRawPointer?) {
        context?.assumingMemoryBound(to: (() -> Void).self).pointee()
    }

    #if canImport(WinSDK)
    init?(stackSize: Int, context: UnsafeMutableRawPointer) {
        // Let Windows commit stack pages as the worker uses them.
        let flags = DWORD(STACK_SIZE_PARAM_IS_A_RESERVATION)
        let start: LPTHREAD_START_ROUTINE = { context in
            Thread.runWork(at: context)
            return 0
        }

        // Keep the handle for the wait on the calling thread.
        guard let thread = CreateThread(nil, SIZE_T(stackSize), start, context, flags, nil) else {
            return nil
        }
        handle = thread
    }
    #else
    init?(stackSize: Int, context: UnsafeMutableRawPointer) {
        // Configure the stack before starting the POSIX worker.
        var attributes = pthread_attr_t()
        guard pthread_attr_init(&attributes) == 0 else {
            return nil
        }
        defer { pthread_attr_destroy(&attributes) }
        guard pthread_attr_setstacksize(&attributes, stackSize) == 0 else {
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
                Thread.runWork(at: context)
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
            fatalError("Cannot release borrowed state before the worker exits")
        }
    }
}
