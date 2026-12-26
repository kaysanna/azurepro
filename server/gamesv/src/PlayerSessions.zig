const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const ID = @import("logic/PlayerStore.zig").ID;
const PlayerSessions = @This();

mutex: Io.Mutex = .init,
active: std.AutoHashMapUnmanaged(ID, void) = .empty,
account_ready: Io.Condition = .init,
account_lookup_active: bool = false,

operation_mutex: Io.Mutex = .init,
live: std.AutoHashMapUnmanaged(ID, Live) = .empty,

pub const Live = struct {
    player: *@import("logic.zig").PlayerStore,
    services: *@import("logic.zig").Services,
    sink: *Io.Writer,
};

pub fn unregister(self: *PlayerSessions, io: Io, player: *@import("logic.zig").PlayerStore) void {
    self.operation_mutex.lockUncancelable(io);
    defer self.operation_mutex.unlock(io);
    if (self.live.get(player.id)) |entry| if (entry.player == player) {
        _ = self.live.remove(player.id);
    };
}

pub fn executeCtl(self: *PlayerSessions, gpa: Allocator, io: Io, assets: *@import("Assets.zig"), args: []const [:0]const u8, output: *Io.Writer) !void {
    if (args.len < 3) return error.InvalidArguments;
    const id: ID = @enumFromInt(try std.fmt.parseInt(u32, args[0], 10));
    if (id == .none) return error.InvalidPlayer;
    try self.operation_mutex.lock(io);
    defer self.operation_mutex.unlock(io);
    const capture = @import("ctl_output.zig");
    try capture.mutex.lock(io);
    defer capture.mutex.unlock(io);
    capture.sink = output;
    capture.failed = false;
    defer capture.sink = null;
    const ctl = @import("ctl.zig");
    if (self.live.get(id)) |entry| {
        if (!ctl.isReadOnly(args) and std.mem.eql(u8, args[1], "world")) {
            const hatred = @intFromEnum(entry.services.battle.hatred);
            if (entry.services.jp_campaign.run != null or entry.services.jp_campaign.returning or
                (hatred != 0 and hatred != std.math.maxInt(u32))) return error.WorldChangeDuringCombat;
        }
        if (!@import("messaging/jp_endgame_loadout.zig").isActive(entry.services))
            _ = entry.services.battle.syncHeroes(entry.player);
        _ = try ctl.execute(gpa, io, args, entry.player);
        if (!ctl.isReadOnly(args)) {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            var txn: @import("messaging.zig").AnyTransaction = .{
                .io = io,
                .gpa = gpa,
                .arena = arena.allocator(),
                .time = Io.Timestamp.now(io, .real),
                .sink = entry.sink,
                .seq_no = 0,
                .push_seq = 0,
                .assets = assets,
                .player_store = entry.player,
                .services = entry.services,
            };
            @import("ctl_sync.zig").send(&txn, args[1..]) catch |err| {
                capture.print("Saved, but client refresh failed: {t}. Reconnect to refresh the display.\n", .{err});
            };
        }
    } else {
        const store = @import("store.zig");
        if (!try store.player.isInitialized(io, id)) return error.PlayerNotFound;
        var player: @import("logic.zig").PlayerStore = .init;
        player.id = id;
        defer player.deinit(gpa);
        try store.player.loadAll(gpa, io, &player);
        _ = try ctl.execute(gpa, io, args, &player);
    }
    if (capture.failed) return error.OutputWriteFailed;
}

pub fn deinit(self: *PlayerSessions, gpa: Allocator) void {
    std.debug.assert(self.active.count() == 0);
    self.active.deinit(gpa);
    std.debug.assert(self.live.count() == 0);
    self.live.deinit(gpa);
}

pub fn beginAccountLookup(self: *PlayerSessions, io: Io) Io.Cancelable!void {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);
    while (self.account_lookup_active) try self.account_ready.wait(io, &self.mutex);
    self.account_lookup_active = true;
}

pub fn endAccountLookup(self: *PlayerSessions, io: Io) void {
    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);
    self.account_lookup_active = false;
    self.account_ready.signal(io);
}

pub const Claim = struct {
    registry: *PlayerSessions,
    player_id: ID = .none,

    pub fn acquire(self: *Claim, gpa: Allocator, io: Io, id: ID) (Io.Cancelable || Allocator.Error)!bool {
        if (self.player_id != .none or id == .none) return false;

        const registry = self.registry;
        try registry.mutex.lock(io);
        defer registry.mutex.unlock(io);

        const entry = try registry.active.getOrPut(gpa, id);
        if (entry.found_existing) return false;
        self.player_id = id;
        return true;
    }

    pub fn release(self: *Claim, io: Io) void {
        if (self.player_id == .none) return;

        const registry = self.registry;
        registry.mutex.lockUncancelable(io);
        defer registry.mutex.unlock(io);

        const removed = registry.active.remove(self.player_id);
        std.debug.assert(removed);
        self.player_id = .none;
    }
};
