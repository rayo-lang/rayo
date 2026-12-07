; rayoc defines the exit code of a program that panics, which it also reports a panicking run with.
@rayo.panic_exit_code = external constant i32

declare i32 @fflush(ptr)
declare void @rayo.host.write_error(ptr, i64)
declare void @exit(i32) noreturn

; Reports a panic, given its message and the message's length, and exits with the panic exit code.
define void @rayo.panic(ptr %message, i64 %length) noreturn {
  ; A C function the program calls may have left output in the C library's buffers, which is written first, so
  ; the report comes last.
  call i32 @fflush(ptr null)
  call void @rayo.host.write_error(ptr %message, i64 %length)
  %exit_code = load i32, ptr @rayo.panic_exit_code
  call void @exit(i32 %exit_code)
  unreachable
}
