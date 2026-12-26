const std = @import("std");
const Io = std.Io;
const Dir = Io.Dir;
const Allocator = std.mem.Allocator;
const Snapshot = @import("Container.zig");
const store_lock = @import("../store_lock.zig");

const State = struct {
    gpa: Allocator,
    dir: Dir,
    name: []u8,
    lock: Io.File,
    snapshot: Snapshot,
    digest: ?[32]u8 = null,
    mutex: Io.Mutex = .init,
};

var active: ?State = null;

pub fn open(gpa: Allocator, io: Io, configured: ?[]const u8, requested_account: ?[]const u8) !void {
    const path = configured orelse "save.bin";
    if ((configured != null and !std.fs.path.isAbsolute(path)) or path.len == 0 or
        !std.ascii.endsWithIgnoreCase(path, ".bin")) return error.InvalidSavePath;
    const dir_path = std.fs.path.dirname(path) orelse ".";
    try Dir.cwd().createDirPath(io, dir_path);
    const dir = try Dir.cwd().openDir(io, dir_path, .{});
    errdefer dir.close(io);
    const name = try gpa.dupe(u8, std.fs.path.basename(path));
    errdefer gpa.free(name);
    const lock = try store_lock.acquire(gpa, io, dir, name);
    errdefer lock.close(io);

    var state: State = .{ .gpa = gpa, .dir = dir, .name = name, .lock = lock, .snapshot = .init(gpa) };
    errdefer state.snapshot.deinit();
    if (try diskBytes(&state, io)) |bytes| {
        defer gpa.free(bytes);
        state.snapshot = try Snapshot.decode(gpa, bytes);
        state.digest = bytes[32..64].*;
    } else {
        const account = requested_account orelse "azure";
        if (!Snapshot.validAccount(account)) return error.InvalidAccountRecord;
        const old = try legacyDir(io);
        if (old) |legacy| {
            defer legacy.close(io);
            const legacy_lock = try store_lock.acquireLegacy(io);
            defer legacy_lock.close(io);
            try migrate(&state.snapshot, gpa, io, legacy);
            try state.snapshot.choosePreferred(account);
            try persist(&state, io, &state.snapshot);
        } else try state.snapshot.choosePreferred(account);
    }
    active = state;
}

pub fn close(io: Io) void {
    const state = getState();
    state.snapshot.deinit();
    state.lock.close(io);
    state.dir.close(io);
    state.gpa.free(state.name);
    active = null;
}

fn migrate(snapshot: *Snapshot, gpa: Allocator, io: Io, legacy: Dir) !void {
    var walk = try legacy.walk(gpa);
    defer walk.deinit();
    var size: usize = 0;
    while (try walk.next(io)) |entry| switch (entry.kind) {
        .directory => {},
        .file => {
            var path_buffer: [Snapshot.max_path]u8 = undefined;
            if (entry.path.len > path_buffer.len) return error.InvalidRecordPath;
            @memcpy(path_buffer[0..entry.path.len], entry.path);
            const path = path_buffer[0..entry.path.len];
            if (@import("builtin").os.tag == .windows) std.mem.replaceScalar(u8, path, '\\', '/');
            if (!Snapshot.validPath(path) or snapshot.records.contains(path)) return error.InvalidRecordPath;
            const record_overhead = 10 + path.len;
            if (record_overhead > Snapshot.max_payload - size) return error.SaveTooLarge;
            const bytes = try readRegular(entry.dir, io, entry.basename, gpa, Snapshot.max_payload - size - record_overhead);
            defer gpa.free(bytes);
            try snapshot.put(path, bytes);
            size += record_overhead + bytes.len;
        },
        else => return error.UnsafeLegacyEntry,
    };
}

fn legacyDir(io: Io) !?Dir {
    const initial = Dir.cwd().statFile(io, "store", .{ .follow_symlinks = false }) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    if (initial.kind != .directory) return error.UnsafeLegacyEntry;
    const dir = try Dir.cwd().openDir(io, "store", .{ .iterate = true });
    errdefer dir.close(io);
    const opened = try dir.stat(io);
    if (opened.inode != initial.inode) return error.UnsafeLegacyEntry;
    return dir;
}

fn readRegular(dir: Dir, io: Io, path: []const u8, gpa: Allocator, limit: usize) ![]u8 {
    const initial = try dir.statFile(io, path, .{ .follow_symlinks = false });
    if (initial.kind != .file) return error.InvalidSave;
    const file = dir.openFile(io, path, .{ .allow_directory = false }) catch |err| switch (err) {
        error.FileNotFound => return error.SaveChangedExternally,
        else => return err,
    };
    defer file.close(io);
    const stat = try file.stat(io);
    if (stat.kind != .file or stat.inode != initial.inode) return error.SaveChangedExternally;
    if (stat.size > limit) return error.SaveTooLarge;
    const bytes = try gpa.alloc(u8, @intCast(stat.size));
    errdefer gpa.free(bytes);
    if (try file.readPositionalAll(io, bytes, 0) != bytes.len or try file.length(io) != bytes.len)
        return error.SaveChangedExternally;
    return bytes;
}

fn diskBytes(state: *const State, io: Io) !?[]u8 {
    return readRegular(state.dir, io, state.name, state.gpa, Snapshot.max_payload + Snapshot.header_len) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
}

fn checkUnchanged(state: *const State, io: Io) !void {
    if (try diskBytes(state, io)) |bytes| {
        defer state.gpa.free(bytes);
        const expected = state.digest orelse return error.SaveChangedExternally;
        const found = Snapshot.checksum(bytes) catch return error.SaveChangedExternally;
        if (!std.mem.eql(u8, &expected, &found)) return error.SaveChangedExternally;
    } else if (state.digest != null) return error.SaveChangedExternally;
}

fn persist(state: *State, io: Io, candidate: *const Snapshot) !void {
    const bytes = try candidate.encode(state.gpa);
    defer state.gpa.free(bytes);
    const old_cancel = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(old_cancel);
    const replace = state.digest != null;
    var pending = try state.dir.createFileAtomic(io, state.name, .{ .replace = replace });
    defer pending.deinit(io);
    try pending.file.writeStreamingAll(io, bytes);
    try pending.file.sync(io);
    try checkUnchanged(state, io);
    if (replace) try pending.replace(io) else try pending.link(io);
    state.digest = bytes[32..64].*;
}

pub fn read(io: Io, gpa: Allocator, path: []const u8) ![]u8 {
    const state = getState();
    try state.mutex.lock(io);
    defer state.mutex.unlock(io);
    return gpa.dupe(u8, state.snapshot.records.get(path) orelse return error.NotFound);
}

pub fn contains(io: Io, path: []const u8) Io.Cancelable!bool {
    const state = getState();
    try state.mutex.lock(io);
    defer state.mutex.unlock(io);
    return state.snapshot.records.contains(path);
}

pub fn nextPlayerId(io: Io) !u32 {
    const state = getState();
    try state.mutex.lock(io);
    defer state.mutex.unlock(io);
    return state.snapshot.nextPlayerId();
}

pub const Batch = struct {
    staged: Snapshot,
    first_alias: ?[]const u8 = null,

    pub fn init() Batch {
        return .{ .staged = .init(std.heap.smp_allocator) };
    }

    pub fn deinit(self: *Batch) void {
        self.staged.deinit();
    }

    pub fn put(self: *Batch, path: []const u8, bytes: []const u8) !void {
        try self.staged.put(path, bytes);
    }

    pub fn commit(self: *Batch, io: Io) !void {
        const state = getState();
        try state.mutex.lock(io);
        defer state.mutex.unlock(io);
        var writes = self.staged.records.iterator();
        while (writes.next()) |item| {
            const old = state.snapshot.records.get(item.key_ptr.*) orelse break;
            if (!std.mem.eql(u8, old, item.value_ptr.*)) break;
        } else {
            try checkUnchanged(state, io);
            return;
        }
        var candidate = try state.snapshot.clone(state.gpa);
        errdefer candidate.deinit();
        var items = self.staged.records.iterator();
        while (items.next()) |item| {
            if (state.snapshot.records.get(item.key_ptr.*)) |old| if (std.mem.eql(u8, old, item.value_ptr.*)) continue;
            try candidate.put(item.key_ptr.*, item.value_ptr.*);
        }
        if (self.first_alias) |alias| try candidate.choosePreferred(if (state.digest == null or !hasAliases(&state.snapshot)) alias else state.snapshot.preferred);
        try persist(state, io, &candidate);
        state.snapshot.deinit();
        state.snapshot = candidate;
    }
};

fn hasAliases(snapshot: *const Snapshot) bool {
    var keys = snapshot.records.keyIterator();
    while (keys.next()) |key| if (std.mem.startsWith(u8, key.*, "account/by-open-id/")) return true;
    return false;
}

pub fn backup(io: Io, stamp: i96) !void {
    const state = getState();
    try state.mutex.lock(io);
    defer state.mutex.unlock(io);
    const bytes = try diskBytes(state, io) orelse return;
    defer state.gpa.free(bytes);
    const expected = state.digest orelse return error.SaveChangedExternally;
    const found = Snapshot.checksum(bytes) catch return error.SaveChangedExternally;
    if (!std.mem.eql(u8, &expected, &found)) return error.SaveChangedExternally;
    const path = try std.fmt.allocPrint(state.gpa, "backups/{s}-ctl-{d}.bin", .{ state.name[0 .. state.name.len - 4], stamp });
    defer state.gpa.free(path);
    var backup_file = try state.dir.createFileAtomic(io, path, .{ .make_path = true });
    defer backup_file.deinit(io);
    try backup_file.file.writeStreamingAll(io, bytes);
    try backup_file.file.sync(io);
    try backup_file.link(io);
    std.debug.print("Backed up the active save as {s} under its parent directory.\n", .{path});
}

fn getState() *State {
    return if (active) |*state| state else unreachable;
}
