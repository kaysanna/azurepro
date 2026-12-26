const std = @import("std");
pub var mutex: std.Io.Mutex = .init;
pub var sink: ?*std.Io.Writer = null;
pub var failed: bool = false;
pub fn print(comptime fmt: []const u8, args: anytype) void {
    if (sink) |writer| writer.print(fmt, args) catch {
        failed = true;
    } else std.debug.print(fmt, args);
}
