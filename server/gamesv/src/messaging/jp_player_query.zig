pub fn playerInfo(txn: Transaction(.CSProtoPlayerInfo)) !void {
    const player = txn.any.player_store;
    const own_id = player.id.toInt();

    var infos: std.ArrayList(pb.PlayerBasicInfo) = .empty;
    for (txn.request.player_ids.items) |id| {
        if (id != own_id) {
            log.debug("no player {d} to describe", .{id});
            continue;
        }
        try infos.append(
            txn.any.arena,
            try encoding.packBasicInfo(txn.any.arena, player, txn.any.services.account.view()),
        );
    }
    try txn.respond(.{ .player_infos = infos });
}

const Transaction = messaging.Transaction;
const messaging = @import("../messaging.zig");
const encoding = @import("../encoding.zig");
const proto = @import("proto");
const pb = proto.pb;
const std = @import("std");
const log = std.log.scoped(.player_query);
