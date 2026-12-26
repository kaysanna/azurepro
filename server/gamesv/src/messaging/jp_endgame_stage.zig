const std = @import("std");
const proto = @import("proto");
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const campaign = @import("../logic/jp_campaign.zig");
const endgame = @import("../logic/jp_endgame.zig");
const loadout = @import("../logic/jp_endgame_loadout.zig");
const client_loadout = @import("jp_endgame_loadout.zig");
const scene = @import("world_sync.zig");
const messaging = @import("../messaging.zig");
const AnyTransaction = messaging.AnyTransaction;
const Transaction = messaging.Transaction;
const PlayerStore = logic.PlayerStore;
const big_world = logic.big_world;
const pb = proto.pb;
const log = std.log.scoped(.jp_endgame);

pub fn start(txn: *AnyTransaction, entry: *const campaign.Entry, is_retry: bool, party: PlayerStore.Lineup.Formation.Heros, control: ?u64, pets: loadout.PetGuids) !void {
    const services = txn.services;
    const config = txn.assets.world_maps.map.getPtr(entry.map_id).?;
    const position = tables.world_borthpos.getById(entry.entry_point_id).?;

    var effective = try loadout.snapshot(txn.arena, txn.player_store, party, control, pets);
    const effective_world = effective.lineup.group_map.getPtr(.world).?;
    services.battle.map_config = config;
    services.world_objects.clearRetainingCapacity();
    services.clearCombatTransients();
    try services.battle.resetForMap(txn.gpa, &effective, entry.map_id, entry.dungeon_id);
    services.jp_campaign.start(entry, .initByBorthPos(&position), @intCast(txn.time.toMilliseconds()));
    const run = &services.jp_campaign.run.?;
    run.entered = true;
    run.endgame_party = party;
    run.endgame_pets = pets;
    run.endgame_time_limit_seconds = 600 -| services.jp_endgame.elapsed_seconds;
    run.endgame_control = logic.Uuid.hero(txn.player_store.id, effective_world.formation_controls[effective_world.cur_formation].toHeroId().?).toInt();
    for (party) |pos| if (pos.toHeroId()) |id| {
        const hp: big_world.Hp = @enumFromInt(big_world.getHeroMaxHp(&effective, id));
        services.battle.prepareEndgameHero(.hero(txn.player_store.id, id), hp);
    };
    services.battle.prepareEndgamePets();
    var view_txn = txn.*;
    view_txn.player_store = &effective;
    try client_loadout.syncBindings(txn, txn.player_store, &effective);
    try sendParty(txn);
    try syncClock(txn);
    try scene.syncWorldEntry(&view_txn, null);
    try @import("jp_endgame_flow.zig").sendStage(txn, is_retry);
}

pub fn leave(txn: *AnyTransaction) !void {
    const services = txn.services;
    const run = services.jp_campaign.run orelse return;
    if (!endgame.isEndgame(run.entry)) return;
    const effective = try client_loadout.activeSnapshot(txn);
    const world = txn.player_store.world.maps.getPtr(txn.player_store.world.attrs.active_kind).?;
    const config = txn.assets.world_maps.map.getPtr(world.id) orelse return;
    try scene.resetWorldBattle(txn, config, world.id, null);
    services.jp_campaign.run = null;
    if (effective) |*view| try client_loadout.syncBindings(txn, view, txn.player_store);
    try @import("group_sync.zig").send(txn);
    try scene.syncWorldEntry(txn, null);
}

pub fn leaveForTransition(txn: *AnyTransaction) !void {
    const effective = try client_loadout.activeSnapshot(txn);
    txn.services.jp_campaign.run = null;
    if (effective) |*view| try client_loadout.syncBindings(txn, view, txn.player_store);
}

pub fn battleTime(txn: *AnyTransaction) u64 {
    const receipt: u64 = @intCast(@max(0, std.Io.Timestamp.now(txn.io, .awake).toMilliseconds()));
    return txn.services.jp_time.campaign.now(receipt);
}

pub fn startBattle(txn: *AnyTransaction) void {
    const run = &txn.services.jp_campaign.run.?;
    if (!run.acceptsStart()) return;
    if (run.battle_started_ms == null) run.battle_started_ms = battleTime(txn);
}

pub fn sendParty(txn: *AnyTransaction) !void {
    const player = txn.player_store;
    const world = player.lineup.group_map.getPtr(.world).?;
    const index = world.cur_formation;
    var heroes: std.ArrayList(pb.GroupHeroPos) = .empty;
    const run = &txn.services.jp_campaign.run.?;
    const party = run.endgame_party orelse world.formation_heros[index];
    for (party) |pos| {
        try heroes.append(txn.arena, .{ .hero_id = if (pos.toHeroId()) |id| logic.Uuid.hero(player.id, id).toInt() else null });
    }
    var groups: std.ArrayList(pb.Group) = .empty;
    try groups.append(txn.arena, .{
        .id = index + 1,
        .control = run.endgame_control,
        .group_name = world.formation_names[index].view(),
        .heros = heroes,
    });
    var managers: std.ArrayList(pb.GroupManager) = .empty;
    try managers.append(txn.arena, .{
        .type = 7,
        .cur_group = index + 1,
        .last_group = index + 1,
        .src = .GMS_DEAULFT,
        .groups = groups,
    });
    try txn.send(.CSProtoSyncPlayerData, .{ .group_mgrs = managers });
    log.info("synced party, formation {d}", .{index + 1});
}

pub fn syncClock(txn: *AnyTransaction) !void {
    const run = txn.services.jp_campaign.run orelse return;
    if (!@import("../logic/jp_endgame.zig").isEndgame(run.entry)) return;
    const clock = &txn.services.jp_time.campaign;
    const receipt_ms: u64 = @intCast(@max(0, std.Io.Timestamp.now(txn.io, .awake).toMilliseconds()));
    const paused_ms = clock.totalPaused(receipt_ms);
    try txn.send(.SCProtoPausableClockSync, @import("../logic/jp_endgame.zig").campaignClock(
        @intCast(txn.time.toMilliseconds()),
        paused_ms,
        clock.pause_started_ms != null,
    ));
    log.info("synced campaign clock, paused {}, total paused {d}ms", .{ clock.pause_started_ms != null, paused_ms });
}

pub fn abyssChallenge(txn: Transaction(.CSProtoAbyssChallenge)) !void {
    return @import("jp_endgame_flow.zig").challenge(txn);
}

pub fn abyssChallengeRealStart(txn: Transaction(.CSProtoAbyssChallengeRealStart)) !void {
    if (scene.inEndgame(txn.any)) return @import("jp_endgame_flow.zig").realStart(txn);
    try txn.respond(.{});
}

pub fn abyssBossIntroDone(txn: Transaction(.CSProtoAbyssBossIntroDone)) !void {
    try txn.respond(.{});
}

pub fn abyssChallengeQuit(txn: Transaction(.CSProtoAbyssChallengeQuit)) !void {
    try txn.respond(.{});
    try leave(txn.any);
}

pub fn abyssChallengeReset(txn: Transaction(.CSProtoAbyssChallengeReset)) !void {
    if (scene.inEndgame(txn.any)) return @import("jp_endgame_flow.zig").reset(txn);
    return txn.respondError(.ReqParamsError);
}

pub fn abyssChallengeRetry(txn: Transaction(.CSProtoAbyssChallengeRetry)) !void {
    if (scene.inEndgame(txn.any)) return @import("jp_endgame_flow.zig").retry(txn);
    try txn.respond(.{});
}

pub fn abyssChallengeNext(txn: Transaction(.CSProtoAbyssChallengeNext)) !void {
    if (scene.inEndgame(txn.any)) return @import("jp_endgame_flow.zig").next(txn);
    try txn.respond(.{});
}
