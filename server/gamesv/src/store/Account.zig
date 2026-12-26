pub const OpenID = common.mem.LimitedString(127);

player_id: u32,

pub const FetchError = error{ NotFound, Corrupted, InvalidOpenID } || Io.Cancelable || std.mem.Allocator.Error;

pub fn fetch(io: Io, open_id: *const OpenID) FetchError!Account {
    if (!Snapshot.validAccount(open_id.view())) return error.InvalidOpenID;
    var buffer: [160]u8 = undefined;
    const path = aliasPath(&buffer, open_id);
    const gpa = std.heap.smp_allocator;
    const bytes = try backend.read(io, gpa, path);
    defer gpa.free(bytes);
    return .{ .player_id = Snapshot.accountPlayerId(bytes) catch return error.Corrupted };
}

pub const CreateError = error{ InputOutput, InvalidOpenID, SaveChangedExternally } || Io.Cancelable || std.mem.Allocator.Error;

pub fn create(io: Io, open_id: *const OpenID) CreateError!Account {
    if (!Snapshot.validAccount(open_id.view())) return error.InvalidOpenID;
    const player_id = backend.nextPlayerId(io) catch |err| return switch (err) {
        error.Canceled => error.Canceled,
        else => error.InputOutput,
    };
    const next = std.math.add(u32, player_id, 1) catch return error.InputOutput;
    var alias_buffer: [160]u8 = undefined;
    var values_buffer: [32]u8 = undefined;
    var counter_buffer: [16]u8 = undefined;
    const alias = std.fmt.bufPrint(&values_buffer, "player_id = {d}\n", .{player_id}) catch unreachable;
    const counter = std.fmt.bufPrint(&counter_buffer, "{d}", .{next}) catch unreachable;

    var batch: backend.Batch = .init();
    defer batch.deinit();
    batch.first_alias = open_id.view();
    batch.put(aliasPath(&alias_buffer, open_id), alias) catch |err| return writeError(err);
    batch.put("account/counter", counter) catch |err| return writeError(err);
    batch.commit(io) catch |err| return writeError(err);
    return .{ .player_id = player_id };
}

fn aliasPath(buffer: []u8, open_id: *const OpenID) []const u8 {
    return std.fmt.bufPrint(buffer, "account/by-open-id/{s}", .{open_id.view()}) catch unreachable;
}

fn writeError(err: anyerror) CreateError {
    return switch (err) {
        error.Canceled => error.Canceled,
        error.OutOfMemory => error.OutOfMemory,
        error.SaveChangedExternally => error.SaveChangedExternally,
        else => error.InputOutput,
    };
}

const Io = std.Io;
const backend = @import("backend.zig");
const Snapshot = @import("Container.zig");
const common = @import("common");
const std = @import("std");
const Account = @This();
