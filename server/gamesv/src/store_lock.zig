const std = @import("std");
pub fn acquire(gpa: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, name: []const u8) !std.Io.File {
    const path = try std.fmt.allocPrint(gpa, "{s}.lock", .{name});
    defer gpa.free(path);
    return acquireNamed(io, dir, path);
}

pub fn acquireLegacy(io: std.Io) !std.Io.File {
    return acquireNamed(io, .cwd(), ".azurepro-store.lock");
}

fn acquireNamed(io: std.Io, dir: std.Io.Dir, name: []const u8) !std.Io.File {
    const file = try dir.createFile(io, name, .{ .read = true, .truncate = false });
    errdefer file.close(io);
    if (!try file.tryLock(io, .exclusive)) return error.StoreInUse;
    return file;
}
