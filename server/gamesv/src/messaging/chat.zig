pub fn addChat(txn: Transaction(.CSProtoAddChat)) !void {
    try txn.respond(.{});
    const text = std.mem.trim(u8, txn.request.msg orelse "", " \t\r\n");
    if (text.len < 2 or text[0] != '/') return;
    var args = std.mem.tokenizeScalar(u8, text[1..], ' ');
    const command = args.next() orelse return;
    if (std.ascii.eqlIgnoreCase(command, "enterdorm")) {
        const result = try dorm.enterFromChat(txn.any, std.mem.trim(u8, args.rest(), " "), world_entry);
        return switch (result) {
            .entered => {},
            .unknown => chatReply(txn.any, txn.request.target, "usage: /enterdorm [character name or ID] [night], for example /enterdorm metsa. Some characters have no dorm.", .{}),
            .not_owned => chatReply(txn.any, txn.request.target, "you don't own that character", .{}),
            .busy => chatReply(txn.any, txn.request.target, "can't enter now: leave combat or the current dungeon first", .{}),
            .inside => chatReply(txn.any, txn.request.target, "you're already in a dorm: use /leave first", .{}),
            .unavailable => chatReply(txn.any, txn.request.target, "that dorm isn't loaded on this server", .{}),
        };
    }
    if (std.mem.eql(u8, command, "leave")) {
        if (try dorm.leaveFromChat(txn.any, world_entry)) return;
        if (!scene.inEndgame(txn.any)) return chatReply(txn.any, txn.request.target, "not in a dorm or an Endgame stage", .{});
        return @import("jp_endgame_stage.zig").leave(txn.any);
    }
    return chatReply(txn.any, txn.request.target, "commands: /enterdorm [character], /leave", .{});
}

fn chatReply(txn: *AnyTransaction, target: ?pb.ChatTarget, comptime fmt: []const u8, args: anytype) !void {
    try txn.send(.CSProtoChatInfoChange, .{
        .target = target,
        .chat = .{
            .msg = try std.fmt.allocPrint(txn.arena, fmt, args),
            .time = @intCast(txn.time.toSeconds()),
            .type = @intFromEnum(pb.ChatInfoType.CHAT_NORMAL),
            .player_id = txn.player_store.id.toInt(),
        },
    });
}

const std = @import("std");
const pb = @import("proto").pb;
const messaging = @import("../messaging.zig");
const AnyTransaction = messaging.AnyTransaction;
const Transaction = messaging.Transaction;
const dorm = @import("jp_dorm.zig");
const scene = @import("world_sync.zig");
const world_entry = struct {
    pub const reset = scene.resetWorldBattle;
    pub const sync = scene.syncWorldEntry;
};
