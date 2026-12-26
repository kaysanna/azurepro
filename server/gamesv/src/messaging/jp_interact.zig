const std = @import("std");
const messaging = @import("../messaging.zig");
const Transaction = messaging.Transaction;
const pb = @import("proto").pb;
const Progress = @import("../logic/PlayerStore/WorldProgress.zig");
const tables = @import("../tables.zig");
const store = @import("../store.zig");
const encoding = @import("../encoding.zig");
const endgame_log = std.log.scoped(.jp_endgame);

pub fn handle(txn: Transaction(.CSProtoWorldObjInteract)) !void {
    const player = txn.any.player_store;
    const map = txn.any.services.effectiveMap(player);
    const config = txn.any.services.battle.map_config orelse return txn.respondError(.ReqParamsError);
    if (txn.request.objs.items.len > 32) return txn.respondError(.ReqParamsError);
    for (txn.request.objs.items) |item| {
        const obj = item.obj orelse return txn.respondError(.ReqParamsError);
        _ = config.getPoint(obj.obj_id orelse return txn.respondError(.ReqParamsError)) orelse return txn.respondError(.ReqParamsError);
    }
    var candidate = try player.world_progress.clone(txn.any.gpa);
    defer candidate.deinit(txn.any.gpa);
    const in_endgame = if (txn.any.services.jp_campaign.run) |run|
        @import("../logic/jp_endgame.zig").isEndgame(run.entry)
    else
        false;
    var changed = false;
    var awarded = false;
    var replies: std.ArrayList(pb.SCWorldMapObjInteract_WorldMapObjInteract) = .empty;
    for (txn.request.objs.items) |item| {
        var obj = item.obj.?;
        const point = config.getPoint(obj.obj_id.?).?;
        const previous = candidate.object(map.id, point.config.id);
        var next = previous;
        if (obj.state_data) |state| next.step = @max(previous.step, state.step orelse previous.step);
        if (obj.complete orelse false) next.complete = 1;
        var rewards: std.ArrayList(pb.CommonItem) = .empty;
        var grant: [1]Progress.Reward = undefined;
        var grants: []const Progress.Reward = &.{};
        const reward_for_point = if (point.config.permitsSimpleCollectible())
            tables.world_loot.resolveSimple(point.config.spawner_id)
        else
            null;
        const supported = reward_for_point != null;
        if (previous.complete == 0 and next.complete != 0) {
            if (reward_for_point) |reward| {
                const loot = tables.world_loot.getBySpawner(point.config.spawner_id).?;
                if (item.interact_id) |id| {
                    if (id != 0 and std.mem.findScalar(u32, loot.interact_ids, id) == null)
                        return txn.respondError(.ReqParamsError);
                }
                grant[0] = reward;
                grants = &grant;
                next.count = previous.count + 1;
                try rewards.append(txn.any.arena, .{
                    .itemtype = reward.item_type,
                    .itemid = reward.item_id,
                    .itemnum = reward.count,
                    .first_get = candidate.itemCount(reward.item_type, reward.item_id) == 0,
                });
                awarded = true;
            }
        }
        if (supported and previous.complete == 0 and !std.meta.eql(next, previous)) {
            candidate.apply(txn.any.gpa, map.id, point.config.id, next, grants) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return txn.respondError(.ReqParamsError),
            };
            changed = true;
        }
        if (supported) {
            const committed = candidate.object(map.id, point.config.id);
            if (committed.complete != 0) obj.complete = true;
            if (obj.state_data) |*state| state.step = committed.step;
        }
        if (in_endgame and obj.obj_id == @import("../logic/jp_endgame.zig").lightPoint(txn.any.services.jp_campaign.run.?.entry)) {
            endgame_log.info("interact obj {?d} type {?d} interact {?d} complete {?}", .{
                obj.obj_id, item.interact_type, item.interact_id, obj.complete,
            });
            const run = &txn.any.services.jp_campaign.run.?;
            obj.complete = run.light_complete or run.acceptsStart();
            obj.active = !obj.complete.?;
            if (obj.state_data) |*state| state.complete = obj.complete;
            if (!run.scene_ready) endgame_log.info("ignored light interaction before new scene readiness", .{});
        }
        try replies.append(txn.any.arena, .{
            .obj = obj,
            .pos = item.pos,
            .rewards = .{ .rewards = rewards },
            .interact_type = item.interact_type,
            .tool_type = item.tool_type,
        });
    }
    if (changed) {
        store.player.saveWorldProgressValue(txn.any.io, player.id, &candidate) catch |err| {
            std.log.scoped(.world_interact).err("cannot persist interaction: {t}", .{err});
            return txn.respondError(.ReqParamsError);
        };
        std.mem.swap(Progress, &player.world_progress, &candidate);
    }
    if (awarded) try txn.any.send(.CSProtoSyncPlayerData, .{ .sbag_infos = try encoding.packInventory(txn.any.arena, player) });
    try txn.respond(.{ .objs = replies });
    if (in_endgame) {
        const abyss = @import("../logic/jp_endgame.zig");
        const entry = txn.any.services.jp_campaign.run.?.entry;
        const light_point = abyss.lightPoint(entry);
        for (replies.items) |reply| {
            const obj = reply.obj.?;
            if (obj.obj_id != light_point or obj.complete != true) continue;
            const run = &txn.any.services.jp_campaign.run.?;
            if (!run.completeLight()) break;
            @import("jp_endgame_stage.zig").startBattle(txn.any);
            var objects: [1]pb.WorldObj = undefined;
            const update = abyss.lightState(player.id.toInt(), entry, true, &objects);
            try txn.any.send(.CSProtoWorldMapSync, update);
            endgame_log.info("synced start light {d} complete via WMCT_INTERACT", .{light_point});
            try @import("jp_endgame_flow.zig").publishWave(txn.any);
            break;
        }
    }
}
