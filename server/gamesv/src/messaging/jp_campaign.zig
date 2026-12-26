const std = @import("std");
const proto = @import("proto");
const tables = @import("../tables.zig");
const messaging = @import("../messaging.zig");
const campaign = @import("../logic/jp_campaign.zig");
const tasks = @import("../logic/jp_task_encounters.zig");
const Transaction = messaging.Transaction;
const pb = proto.pb;

pub fn create(txn: Transaction(.CSProtoCampaignCreate)) !void {
    const services = txn.any.services;
    const session = &services.jp_campaign;
    if (!campaign.canStart(services, txn.any.player_store)) return txn.respondError(.CannotEnterBattle);

    const entry = campaign.find(txn.request.group_id orelse 0, txn.request.difficulty orelse 0) orelse
        return txn.respondError(.DungeonConfNotExist);
    const task = tasks.find(entry.dungeon_id, entry.map_id, entry.task_id.?) orelse return txn.respondError(.DungeonHasNotScene);
    if (!tasks.ownsPoint(task, entry.boss_point_id, entry.boss_group_id)) return txn.respondError(.DungeonHasNotScene);
    const position = tables.world_borthpos.getById(entry.entry_point_id) orelse return txn.respondError(.DungeonHasNotScene);
    if (position.city_id != entry.map_id) return txn.respondError(.DungeonHasNotScene);
    const config = txn.any.assets.world_maps.map.getPtr(entry.map_id) orelse return txn.respondError(.DungeonHasNotScene);
    if (!campaign.validEncounter(entry, config)) return txn.respondError(.DungeonHasNotScene);

    session.start(entry, .initByBorthPos(&position), @intCast(txn.any.time.toMilliseconds()));
    try txn.respond(.{});
    try sync(txn.any, &session.run.?, .CST_START);
}

pub fn enterScene(txn: Transaction(.CSProtoEnterDungeonScene)) !void {
    const run = txn.any.services.jp_campaign.run orelse return txn.respondError(.DungeonNotIn);
    if (run.entry.mode != .standalone) return txn.respondError(.DungeonNotIn);
    const owner = txn.request.creator_id orelse 0;
    const point = txn.request.point_id orelse 0;
    if (run.outcome != null or txn.request.scene_id != run.entry.scene_id or
        (owner != 0 and owner != txn.any.player_store.id.toInt()) or
        (point != 0 and point != run.entry.entry_point_id))
        return txn.respondError(.EnterInstanceSceneFail);
    try txn.respond(.{});
}

pub fn clientReady(txn: Transaction(.CSProtoStartDungeonClientOk)) !void {
    const run = txn.any.services.jp_campaign.run orelse return txn.respondError(.DungeonNotIn);
    const in_endgame = @import("../logic/jp_endgame.zig").isEndgame(run.entry);
    if (run.entry.mode != .standalone and !in_endgame) return txn.respondError(.DungeonNotIn);
    if (!run.entered or run.outcome != null) return txn.respondError(.DungeonNotIn);
    const first_ready = in_endgame and txn.any.services.jp_campaign.run.?.markReady();
    if (in_endgame) std.log.scoped(.jp_endgame).info("client ready in the stage, first {}", .{first_ready});
    try txn.respond(.{});
    if (first_ready) {
        var objects: [1]pb.WorldObj = undefined;
        try txn.any.send(.CSProtoWorldMapSync, @import("../logic/jp_endgame.zig").lightState(
            txn.any.player_store.id.toInt(),
            run.entry,
            false,
            &objects,
        ));
    }
    if (in_endgame) try @import("jp_endgame_stage.zig").syncClock(txn.any);
}

pub fn acceptTask(txn: Transaction(.CSProtoTaskAccept)) !void {
    const run = txn.any.services.jp_campaign.run orelse return txn.respondError(.DungeonNotIn);
    const task_id = run.entry.task_id orelse return txn.respondError(.DungeonNotIn);
    if (run.outcome != null or txn.request.u32 != task_id) return txn.respondError(.ReqParamsError);
    const task = tasks.find(run.entry.dungeon_id, run.entry.map_id, task_id) orelse
        return txn.respondError(.DungeonHasNotScene);
    try txn.respond(.{});
    if (run.entered) try txn.any.send(.CSProtoTaskSync, try tasks.activeSync(txn.any.arena, task));
}

pub fn finish(txn: Transaction(.CSProtoEndDungeonScene)) !void {
    if (@import("jp_endgame_flow.zig").isActive(txn.any)) {
        try @import("jp_endgame_flow.zig").observeOutcome(txn.any);
        return txn.respond(.{});
    }
    const services = txn.any.services;
    const run = if (services.jp_campaign.run) |*state| state else return txn.respondError(.DungeonNotIn);
    const task_id = run.entry.task_id orelse return txn.respondError(.DungeonNotIn);
    if (!run.entered or txn.request.result != @intFromEnum(pb.CampaignStatusType.CST_WIN)) return txn.respondError(.ReqParamsError);
    if (run.outcome != null) return txn.respond(.{});
    run.observeBossDefeat(&services.battle);
    if (!run.boss_defeated) return txn.respondError(.CannotEnterBattle);

    const task = tasks.find(run.entry.dungeon_id, run.entry.map_id, task_id) orelse
        return txn.respondError(.DungeonHasNotScene);
    const completed_task = try tasks.finishedSync(txn.any.arena, task);
    run.outcome = .victory;
    try txn.any.send(.CSProtoTaskSync, completed_task);
    try sync(txn.any, run, .CST_WIN);
    try txn.respond(.{});
}

pub fn quit(txn: Transaction(.CSProtoCampaignQuit)) !void {
    const services = txn.any.services;
    const session = &services.jp_campaign;
    const run = session.run orelse return txn.respondError(.DungeonNotIn);
    const task_id = run.entry.task_id orelse return txn.respondError(.DungeonNotIn);
    if (run.entered and run.outcome == null) {
        const task = tasks.find(run.entry.dungeon_id, run.entry.map_id, task_id) orelse
            return txn.respondError(.DungeonHasNotScene);
        try txn.any.send(.CSProtoTaskSync, try tasks.removedSync(txn.any.arena, task));
    }
    session.run = null;
    session.returning = run.entered;
    if (run.entered) {
        services.battle.map_config = null;
        services.world_objects.clearRetainingCapacity();
        services.clearCombatTransients();
        try services.battle.reset(txn.any.gpa, txn.any.player_store);
    }
    try txn.respond(.{});
    try sync(txn.any, &run, .CST_QUIT);
}

fn sync(txn: *messaging.AnyTransaction, run: *const campaign.Session.Run, status: pb.CampaignStatusType) !void {
    var buf: [1]pb.CampaignSceneData = undefined;
    var scenes: std.ArrayList(pb.CampaignSceneData) = .initBuffer(&buf);
    scenes.appendAssumeCapacity(.{
        .scene_id = run.entry.scene_id,
        .scene_status = if (run.outcome != null) .CSST_FINISH else .CSST_NORMAL,
    });
    try txn.send(.CSProtoCampaignInfoSync, .{
        .start_time = run.startsAtSeconds(),
        .real_start_time = run.startsAtSeconds(),
        .status = status,
        .cur_scene_id = run.entry.scene_id,
        .dungeon_id = run.entry.dungeon_id,
        .dungeon_instance_id = run.instance_id,
        .scene_datas = scenes,
    });
}
