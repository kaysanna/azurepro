const std = @import("std");
const encoding = @import("../encoding.zig");
const messaging = @import("../messaging.zig");
const Player = @import("../logic.zig").PlayerStore;
const pb = @import("proto").pb;
pub fn send(txn: *messaging.AnyTransaction) !void {
    var managers: std.ArrayList(pb.GroupManager) = .empty;
    var manager_buf: [encoding.group_manager_capacity]pb.GroupManager = undefined;
    var group_buf: [manager_buf.len * Player.Lineup.Formation.count]pb.Group = undefined;
    var hero_buf: [group_buf.len * Player.Lineup.Formation.HeroPos.count]pb.GroupHeroPos = undefined;
    encoding.packGroupManagers(txn.player_store, &managers, &manager_buf, &group_buf, &hero_buf);
    try txn.send(.CSProtoSyncPlayerData, .{ .group_mgrs = managers });
}
