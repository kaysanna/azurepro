const messaging = @import("../messaging.zig");
const store = @import("../store.zig");
const sync = @import("group_sync.zig");
pub fn change(txn: messaging.Transaction(.CSProtoKiboDuelGroupChange)) !void {
    const player = txn.any.player_store;
    const previous = player.kibo_arena.data;
    player.kibo_arena.change(player, txn.request.*) catch |err| {
        @import("std").log.warn("Arena formation rejected: {t}", .{err});
        return txn.respondError(.ReqParamsError);
    };
    store.player.saveParts(txn.any.io, player, &.{.kibo_arena}) catch {
        player.kibo_arena.data = previous;
        return txn.respondError(.ReqParamsError);
    };
    try sync.send(txn.any);
    try txn.respond(.{});
}
pub fn select(txn: messaging.Transaction(.CSProtoSetKiboDuelCurGroup)) !void {
    const player = txn.any.player_store;
    const previous = player.kibo_arena.data;
    player.kibo_arena.select(txn.request.*) catch return txn.respondError(.ReqParamsError);
    store.player.saveParts(txn.any.io, player, &.{.kibo_arena}) catch {
        player.kibo_arena.data = previous;
        return txn.respondError(.ReqParamsError);
    };
    try sync.send(txn.any);
    try txn.respond(.{});
}
