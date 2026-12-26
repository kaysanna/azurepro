const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Assets = @import("Assets.zig");
const PlayerSessions = @import("PlayerSessions.zig");
const log = std.log.scoped(.ctl_live);

const ready_name = "ready.json";
const request_suffix = ".request.json";
const response_suffix = ".response.json";
const id_len = 32;
const max_request_bytes = 16 * 1024;
const max_args = 24;
const max_arg_bytes = 1024;

const Request = struct {
    instance: []const u8,
    args: []const [:0]const u8,
};

const Response = struct {
    ok: bool,
    output: []const u8,
    @"error": ?[]const u8,
};

const SessionHandler = struct {
    gpa: Allocator,
    io: Io,
    assets: *Assets,
    sessions: *PlayerSessions,

    fn execute(self: SessionHandler, args: []const [:0]const u8, output: *Io.Writer) !void {
        try self.sessions.executeCtl(self.gpa, self.io, self.assets, args, output);
    }
};

pub fn run(
    gpa: Allocator,
    io: Io,
    assets: *Assets,
    sessions: *PlayerSessions,
    configured_save_path: ?[]const u8,
) Io.Cancelable!void {
    const handler: SessionHandler = .{ .gpa = gpa, .io = io, .assets = assets, .sessions = sessions };
    serve(gpa, io, configured_save_path orelse "save.bin", handler) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => log.err("unable to run live CTL: {t}", .{err}),
    };
}

fn serve(gpa: Allocator, io: Io, save_path: []const u8, handler: anytype) !void {
    const path = try std.fmt.allocPrint(gpa, "{s}.ctl", .{save_path});
    defer gpa.free(path);
    const permissions: Io.Dir.Permissions = if (builtin.os.tag == .windows) .default_dir else .fromMode(0o700);
    Io.Dir.cwd().createDir(io, path, permissions) catch |err| switch (err) {
        error.PathAlreadyExists => {},
        else => return err,
    };
    const initial = try Io.Dir.cwd().statFile(io, path, .{ .follow_symlinks = false });
    if (initial.kind != .directory) return error.UnsafeCtlDirectory;
    const dir = try Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer dir.close(io);
    if ((try dir.stat(io)).inode != initial.inode) return error.UnsafeCtlDirectory;

    var random: [id_len / 2]u8 = undefined;
    io.random(&random);
    const instance = std.fmt.bytesToHex(random, .lower);
    try writeJson(gpa, io, dir, ready_name, true, .{ .protocol = 1, .pid = processId(), .instance = instance[0..] });
    defer {
        const old_protection = io.swapCancelProtection(.blocked);
        defer _ = io.swapCancelProtection(old_protection);
        dir.deleteFile(io, ready_name) catch {};
    }

    while (true) {
        try poll(gpa, io, dir, &instance, handler);
        try io.sleep(.fromMilliseconds(100), .awake);
    }
}

fn processId() u32 {
    return switch (builtin.os.tag) {
        .windows => std.os.windows.GetCurrentProcessId(),
        .linux => @intCast(std.os.linux.getpid()),
        else => 0,
    };
}

fn requestId(name: []const u8) ?[]const u8 {
    if (name.len != id_len + request_suffix.len or !std.mem.endsWith(u8, name, request_suffix)) return null;
    const id = name[0..id_len];
    for (id) |c| if (!std.ascii.isDigit(c) and (c < 'a' or c > 'f')) return null;
    return id;
}

fn poll(gpa: Allocator, io: Io, dir: Io.Dir, instance: []const u8, handler: anytype) !void {
    var entries = dir.iterate();
    while (try entries.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const id = requestId(entry.name) orelse continue;
        handle(gpa, io, dir, instance, entry.name, id, handler) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => log.warn("unable to process live CTL request {s}: {t}", .{ id, err }),
        };
    }
}

fn readRequest(gpa: Allocator, io: Io, dir: Io.Dir, name: []const u8) ![]u8 {
    const initial = try dir.statFile(io, name, .{ .follow_symlinks = false });
    if (initial.kind != .file) return error.InvalidCtlRequest;
    const file = try dir.openFile(io, name, .{ .allow_directory = false });
    defer file.close(io);
    const stat = try file.stat(io);
    if (stat.kind != .file or stat.inode != initial.inode) return error.InvalidCtlRequest;
    if (stat.size > max_request_bytes) return error.CtlRequestTooLarge;
    const bytes = try gpa.alloc(u8, @intCast(stat.size));
    errdefer gpa.free(bytes);
    if (try file.readPositionalAll(io, bytes, 0) != bytes.len or try file.length(io) != bytes.len)
        return error.InvalidCtlRequest;
    return bytes;
}

fn handle(
    gpa: Allocator,
    io: Io,
    dir: Io.Dir,
    instance: []const u8,
    name: []const u8,
    id: []const u8,
    handler: anytype,
) !void {
    const input = readRequest(gpa, io, dir, name);
    defer if (input) |bytes| gpa.free(bytes) else |_| {};
    if (input == error.Canceled) return error.Canceled;
    dir.deleteFile(io, name) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    var name_buffer: [id_len + response_suffix.len]u8 = undefined;
    const response_name = try std.fmt.bufPrint(&name_buffer, "{s}" ++ response_suffix, .{id});
    if (dir.statFile(io, response_name, .{ .follow_symlinks = false })) |_| {
        return;
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    }

    var output = Io.Writer.Allocating.init(gpa);
    defer output.deinit();
    const failure: ?[]const u8 = result: {
        const bytes = input catch |err| break :result @errorName(err);
        const parsed = std.json.parseFromSlice(Request, gpa, bytes, .{}) catch break :result "InvalidCtlRequest";
        defer parsed.deinit();
        const request = parsed.value;
        if (!std.mem.eql(u8, request.instance, instance)) break :result "StaleCtlInstance";
        if (request.args.len == 0 or request.args.len > max_args) break :result "InvalidCtlArguments";
        for (request.args) |arg| {
            if (arg.len > max_arg_bytes or std.mem.indexOfScalar(u8, arg, 0) != null)
                break :result "InvalidCtlArguments";
        }
        handler.execute(request.args, &output.writer) catch |err| break :result @errorName(err);
        break :result null;
    };
    const response: Response = .{ .ok = failure == null, .output = output.written(), .@"error" = failure };
    const old_protection = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(old_protection);
    try writeJson(gpa, io, dir, response_name, false, response);
}

fn writeJson(gpa: Allocator, io: Io, dir: Io.Dir, name: []const u8, replace: bool, value: anytype) !void {
    const bytes = try std.json.Stringify.valueAlloc(gpa, value, .{});
    defer gpa.free(bytes);
    var file = try dir.createFileAtomic(io, name, .{ .replace = replace });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, bytes);
    if (replace) try file.replace(io) else try file.link(io);
}
