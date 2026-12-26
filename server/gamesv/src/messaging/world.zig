pub fn enterWorldMap(txn: Transaction(.CSProtoEnterWorldMap)) !void {
    const log = std.log.scoped(.CSProtoEnterWorldMap);
    log.debug("{any}", .{txn.request});

    const player_store = txn.any.player_store;
    const services = txn.any.services;
    if (comptime proto.is_jp) {
        const campaign = @import("../logic/jp_campaign.zig");
        const tasks = @import("../logic/jp_task_encounters.zig");
        const map_id = txn.request.map_id orelse 0;
        const point_id = txn.request.point_id orelse 0;
        if (services.jp_campaign.run) |*run| {
            const creator = txn.request.creator_id orelse 0;
            if (map_id != run.entry.map_id or (point_id != 0 and point_id != run.entry.entry_point_id) or
                (creator != 0 and creator != player_store.id.toInt()))
                return txn.respondError(.EnterInstanceSceneFail);
            if (run.entered) return txn.respond(.{});
            const task_id = run.entry.task_id orelse return txn.respondError(.DungeonNotIn);
            const config = txn.any.assets.world_maps.map.getPtr(run.entry.map_id) orelse return txn.respondError(.DungeonHasNotScene);
            const task = tasks.find(run.entry.dungeon_id, run.entry.map_id, task_id) orelse return txn.respondError(.DungeonHasNotScene);
            const active_task = try tasks.activeSync(txn.any.arena, task);
            try resetWorldBattle(txn.any, config, run.entry.map_id, run.entry.dungeon_id);
            run.entered = true;
            try txn.respond(.{});
            try syncWorldEntry(txn.any, txn.request.client_trans_data);
            try txn.any.send(.CSProtoTaskSync, active_task);
            return;
        }
        if (campaign.isCampaignMap(map_id)) return txn.respondError(.DungeonNotIn);
        if (services.jp_dorm.room) |room| {
            if (map_id == 0 or map_id == room.map.id) {
                const config = txn.any.assets.world_maps.map.getPtr(room.map.id) orelse return txn.respondError(.ReqParamsError);
                try resetWorldBattle(txn.any, config, room.map.id, null);
                try txn.respond(.{});
                try syncWorldEntry(txn.any, txn.request.client_trans_data);
                return;
            }
        }
        if (logic.Services.Dorm.isRoom(map_id)) return txn.respondError(.EnterInstanceSceneFail);
        if (services.jp_campaign.returning) {
            const map = services.effectiveMap(player_store);
            if (map_id != 0 and map_id != map.id) return txn.respondError(.EnterInstanceSceneFail);
            const config = txn.any.assets.world_maps.map.getPtr(map.id) orelse return txn.respondError(.ReqParamsError);
            try resetWorldBattle(txn.any, config, map.id, null);
            services.jp_campaign.returning = false;
            try txn.respond(.{});
            try syncWorldEntry(txn.any, txn.request.client_trans_data);
            return;
        }
    }

    const destination: ?PlayerStore.World.Map = if ((txn.request.map_id orelse 0) != 0 and (txn.request.point_id orelse 0) != 0) block: {
        const map_id = txn.request.map_id.?;

        const borth_pos = lookup: for (tables.world_borthpos.list) |world_borthpos| {
            if (world_borthpos.city_id == map_id and world_borthpos.id == txn.request.point_id.?)
                break :lookup world_borthpos;
        } else {
            log.warn("invalid point requested: map_id={d}, point_id={d}", .{ map_id, txn.request.point_id.? });
            return txn.respondError(.ReqParamsError);
        };

        break :block .initByBorthPos(&borth_pos);
    } else null;
    const world_map = destination orelse player_store.world.maps.get(player_store.world.attrs.active_kind).?;
    const map_config = txn.any.assets.world_maps.map.getPtr(world_map.id) orelse {
        log.warn("world map with id {d} is unavailable", .{world_map.id});
        return txn.respondError(.ReqParamsError);
    };

    if (destination != null) saveWorldDestination(txn.any, world_map) catch return txn.respondError(.DB);
    if (comptime proto.is_jp) services.jp_dorm.room = null;
    try resetWorldBattle(txn.any, map_config, world_map.id, null);

    try txn.respond(.{});
    try syncWorldEntry(txn.any, txn.request.client_trans_data);
}

pub fn createSoloMaterial(txn: Transaction(.CSProtoMultiCampaignCreate)) !void {
    const campaign = @import("../logic/jp_campaign.zig");
    const material = @import("jp_solo_material.zig");
    const any = txn.any;
    const services = any.services;
    const reject = pb.SCMultiCampaignStartFailed{ .req = txn.request.* };
    if (!campaign.canStart(services, any.player_store) or
        (txn.request.dungeon_site orelse 0) != 0 or (txn.request.stage_id orelse 0) != 0)
        return any.send(.SCProtoMultiCampaignStartFailed, reject);
    const entry = campaign.findSoloMaterial(txn.request.dungeon_id orelse 0, txn.request.scene_type orelse 0) orelse
        return any.send(.SCProtoMultiCampaignStartFailed, reject);
    const config = any.assets.world_maps.map.getPtr(entry.map_id) orelse
        return any.send(.SCProtoMultiCampaignStartFailed, reject);
    const position = tables.world_borthpos.getById(entry.entry_point_id) orelse
        return any.send(.SCProtoMultiCampaignStartFailed, reject);
    if (position.city_id != entry.map_id or !campaign.validEncounter(entry, config))
        return any.send(.SCProtoMultiCampaignStartFailed, reject);

    try resetWorldBattle(any, config, entry.map_id, entry.dungeon_id);
    services.jp_campaign.start(entry, .initByBorthPos(&position), @intCast(any.time.toMilliseconds()));
    const run = &services.jp_campaign.run.?;
    run.entered = true;
    try material.sync(any, run, .MCST_READY);
    try material.roster(any, run);
    try syncWorldEntry(any, null);
    try material.sync(any, run, .MCST_START);
}

pub fn quitSoloMaterial(txn: Transaction(.CSProtoMultiCampaignQuit)) !void {
    const any = txn.any;
    const services = any.services;
    const run = services.jp_campaign.run orelse return txn.respondError(.NotInMultiCampaign);
    if (run.entry.mode != .solo_material) return txn.respondError(.NotInMultiCampaign);
    const world = any.player_store.world.maps.getPtr(any.player_store.world.attrs.active_kind).?;
    const config = any.assets.world_maps.map.getPtr(world.id) orelse return txn.respondError(.EnterInstanceSceneFail);
    try resetWorldBattle(any, config, world.id, null);
    services.jp_campaign.run = null;
    try txn.respond(.{});
    try @import("jp_solo_material.zig").sync(any, &run, if (run.outcome != null) .MCST_FINISH_QUIT else .MCST_QUIT);
    try syncWorldEntry(any, null);
}

pub fn soloMaterialStatus(txn: Transaction(.SCProtoMultiCampaignStatusInfo)) !void {
    const material = @import("jp_solo_material.zig");
    try material.observeOutcome(txn.any);
    if (txn.any.services.jp_campaign.run) |run| {
        if (run.entry.mode == .solo_material) return txn.respond(.{
            .status = material.status(&run),
            .start_time = run.startsAtSeconds(),
        });
    }
    try txn.respond(.{ .status = .MCST_NONE });
}

pub fn soloMaterialFinish(txn: Transaction(.SCProtoMultiCampaignFinishInfoSync)) !void {
    try txn.respond(.{ .reward_claimed_num = 0 });
}

pub const resetWorldBattle = scene.resetWorldBattle;
pub const syncWorldEntry = scene.syncWorldEntry;

const world_entry = struct {
    pub const reset = resetWorldBattle;
    pub const sync = syncWorldEntry;
};

pub fn homeDormEnter(txn: Transaction(.CSProtoHomeDormEnter)) !void {
    return @import("jp_dorm.zig").enter(txn, world_entry);
}

pub fn homeDormQuit(txn: Transaction(.CSProtoHomeDormQuit)) !void {
    return @import("jp_dorm.zig").quit(txn, world_entry);
}

pub fn changeHeroBackGround(txn: Transaction(.CSProtoChangeHeroBackGround)) !void {
    return @import("jp_dorm.zig").changeStyle(txn, world_entry);
}

pub fn worldMapPlayerRevive(txn: Transaction(.CSProtoWorldMapPlayerRevive)) !void {
    if (@import("jp_endgame_flow.zig").isActive(txn.any)) return txn.respondError(.CannotEnterBattle);
    const battle = &txn.any.services.battle;
    const restored = battle.reviveParty(txn.any.player_store);
    persistCombatResources(txn.any);
    if (battle.modified_count != 0) {
        const sync = try encoding.packObjBattleInfoSync(txn.any.arena, battle, 0);
        if (comptime proto.is_jp) {
            for (sync.infos.items) |*info| {
                const uuid: logic.Uuid = @bitCast(info.uuid.?);
                if (uuid.object_type.toFightObjType() != .FO_Hero or
                    uuid.player_id != txn.any.player_store.id.toInt()) continue;
                const hero_id = std.enums.fromInt(tables.hero.Id, uuid.config_id) orelse continue;
                if (restored.contains(hero_id)) {
                    info.reason = @intFromEnum(pb.HeroBattleInfoSyncReason.HBISR_ACED);
                }
            }
        }
        try txn.any.send(.CSProtoObjBattleInfoSync, sync);
    }
    try txn.respond(.{});
}

pub fn dayWeatherSync(txn: Transaction(.CSProtoDayWeatherSync)) !void {
    try txn.respond(.{ .weather = txn.request.weather });
}

pub fn worldDifficultySwitch(txn: Transaction(.CSProtoWorldDifficultySwitch)) !void {
    if (txn.any.services.jp_campaign.run != null or txn.any.services.jp_campaign.returning or
        txn.any.services.jp_dorm.room != null)
        return txn.respondError(.ReqParamsError);
    const map_id = txn.request.map_id orelse return txn.respondError(.ReqParamsError);
    const tier = txn.request.difficulty orelse return txn.respondError(.ReqParamsError);
    if (!logic.world_difficulty.supports(map_id, tier)) return txn.respondError(.ReqParamsError);
    const battle = &txn.any.services.battle;
    const hatred = @intFromEnum(battle.hatred);
    if (hatred != 0 and hatred != std.math.maxInt(u32)) return txn.respondError(.ReqParamsError);
    const player = txn.any.player_store;
    if (player.world.difficultyForMap(map_id) == tier) return txn.respond(.{});
    var candidate = try player.world.difficulties.clone(txn.any.gpa);
    defer candidate.deinit(txn.any.gpa);
    try candidate.put(txn.any.gpa, map_id, .{ .tier = tier });
    store.player.saveWorldDifficultyValue(txn.any.io, player.id, &candidate) catch |err| {
        std.log.scoped(.world_difficulty).err("cannot save selected tier: {t}", .{err});
        return txn.respondError(.ReqParamsError);
    };
    std.mem.swap(PlayerStore.World.Difficulties, &player.world.difficulties, &candidate);
    try txn.respond(.{});
    try logic.world_difficulty.sync(txn.any);
    const map = player.world.maps.get(player.world.attrs.active_kind).?;
    if (map.id == map_id) {
        txn.any.services.world_objects.clearRetainingCapacity();
        txn.any.services.clearCombatTransients();
        try battle.reset(txn.any.gpa, player);
        try sendWorldMapSync(txn.any, null);
        try sendHeroAttrInfoSync(txn.any);
        try txn.any.send(.CSProtoObjBattleInfoSync, try encoding.packObjBattleInfoSync(txn.any.arena, battle, 1));
    }
}

pub fn worldDifficultyRedPointSet(txn: Transaction(.CSProtoWorldDifficultyRedPointSet)) !void {
    const log = std.log.scoped(.CSProtoWorldDifficultyRedPointSet);
    log.debug("{any}", .{txn.request});

    try txn.respond(.{});
}

pub fn redPointSet(txn: Transaction(.CSProtoRedPointSet)) !void {
    const log = std.log.scoped(.CSProtoRedPointSet);
    log.debug("{any}", .{txn.request});

    try txn.respond(.{});
}

pub fn worldObjInteract(txn: Transaction(.CSProtoWorldObjInteract)) !void {
    if (comptime proto.is_jp) return @import("jp_interact.zig").handle(txn);
    const log = std.log.scoped(.CSProtoWorldObjInteract);

    var objs: std.ArrayList(if (proto.is_jp) pb.SCWorldMapObjInteract_WorldMapObjInteract else pb.SCWorldMapObjInteract.WorldMapObjInteract) = try .initCapacity(
        txn.any.arena,
        txn.request.objs.items.len,
    );

    for (txn.request.objs.items) |obj| {
        log.debug("{any}", .{obj});

        objs.appendAssumeCapacity(.{
            .obj = obj.obj,
            .pos = obj.pos,
            .rewards = .{},
            .drop_ids = .empty,
            .interact_type = obj.interact_type,
            .tool_type = null,
        });
    }

    try txn.respond(.{ .objs = objs });
}

pub fn gmMapTeleport(txn: Transaction(.CSProtoGMCommand)) !void {
    const command = txn.request.command orelse "";
    if (txn.request.args.items.len != 3) return txn.respondError(.ReqParamsError);
    const services = txn.any.services;
    const player = txn.any.player_store;
    if (services.jp_campaign.run != null or services.jp_campaign.returning or services.jp_dorm.room != null)
        return txn.respondError(.EnterInstanceSceneFail);
    const map = player.world.maps.getPtr(player.world.attrs.active_kind) orelse
        return txn.respondError(.ReqParamsError);
    if (map.id != 100 and map.id != 101 and map.id != 200) return txn.respondError(.ReqParamsError);
    const destination: u32 = if (std.mem.eql(u8, command, "SameMapTeleport")) map.id else if (std.mem.eql(u8, command, "MapTeleport:100")) 100 else if (std.mem.eql(u8, command, "MapTeleport:101")) 101 else if (std.mem.eql(u8, command, "MapTeleport:200")) 200 else return txn.respondError(.ReqParamsError);
    const config = txn.any.assets.world_maps.map.getPtr(destination) orelse return txn.respondError(.ReqParamsError);
    var position: [3]i32 = undefined;
    for (txn.request.args.items, 0..) |arg, i| {
        const value = std.fmt.parseFloat(f64, arg) catch return txn.respondError(.ReqParamsError);
        if (!std.math.isFinite(value) or @abs(value) > 100_000_000)
            return txn.respondError(.ReqParamsError);
        position[i] = @intFromFloat(@round(value));
    }
    const area = tables.world_area.calculateBelongArea(destination, .{
        @as(f32, @floatFromInt(position[0])) / 100,
        @as(f32, @floatFromInt(position[1])) / 100,
        @as(f32, @floatFromInt(position[2])) / 100,
    }, false);
    if (area == 0) return txn.respondError(.ReqParamsError);
    const previous = map.*;
    map.id = destination;
    map.position_x = position[0];
    map.position_y = position[1];
    map.position_z = position[2];
    map.area_id = area;
    store.player.saveWorldMapTable(txn.any.io, player) catch {
        map.* = previous;
        return txn.respondError(.ReqParamsError);
    };
    persistCombatResources(txn.any);
    services.world_objects.clearRetainingCapacity();
    services.clearCombatTransients();
    services.battle.map_config = config;
    try services.battle.reset(txn.any.gpa, player);
    try txn.respond(.{});
    try syncWorldEntry(txn.any, null);
}

pub fn worldPoint(txn: Transaction(.CSProtoWorldPoint)) !void {
    const log = std.log.scoped(.CSProtoWorldPoint);
    if (txn.any.services.jp_campaign.run != null or txn.any.services.jp_campaign.returning)
        return txn.respondError(.EnterInstanceSceneFail);
    log.debug("{any}", .{txn.request});

    const point_id = txn.request.point_id orelse {
        log.warn("point_id is null", .{});
        return txn.respondError(.ReqParamsError);
    };

    const pos = tables.world_borthpos.getById(point_id) orelse {
        log.warn("invalid point_id: {d}", .{point_id});
        return txn.respondError(.ReqParamsError);
    };
    if (@import("../logic/jp_campaign.zig").isCampaignMap(pos.city_id)) return txn.respondError(.DungeonNotIn);
    if (logic.Services.Dorm.isRoom(pos.city_id)) return txn.respondError(.EnterInstanceSceneFail);

    const map_config = txn.any.assets.world_maps.map.getPtr(pos.city_id) orelse return txn.respondError(.ReqParamsError);

    saveWorldDestination(txn.any, .initByBorthPos(&pos)) catch return txn.respondError(.DB);
    txn.any.services.jp_dorm.room = null;
    try resetWorldBattle(txn.any, map_config, pos.city_id, null);

    try txn.respond(.{});
    try syncWorldEntry(txn.any, txn.request.client_trans_data);
}

fn saveWorldDestination(txn: *AnyTransaction, destination: PlayerStore.World.Map) store.player.SaveError!void {
    const world = &txn.player_store.world;
    const previous_maps = world.maps;
    const previous_attrs = world.attrs;
    const kind: PlayerStore.World.Map.Kind = .byMapId(destination.id);
    world.maps.put(kind, destination);
    world.attrs.active_kind = kind;
    errdefer {
        world.maps = previous_maps;
        world.attrs = previous_attrs;
    }
    store.player.saveParts(txn.io, txn.player_store, &.{ .world_map, .world_attrs }) catch |err| {
        std.log.scoped(.world_location).err("failed to save world location: {t}", .{err});
        return err;
    };
}

pub const addChat = @import("chat.zig").addChat;
pub const abyssChallengeRealStart = endgame_stage.abyssChallengeRealStart;
pub const abyssBossIntroDone = endgame_stage.abyssBossIntroDone;
pub const abyssChallengeQuit = endgame_stage.abyssChallengeQuit;
pub const abyssChallengeReset = endgame_stage.abyssChallengeReset;
pub const abyssChallenge = endgame_stage.abyssChallenge;
pub const abyssChallengeRetry = endgame_stage.abyssChallengeRetry;
pub const abyssChallengeNext = endgame_stage.abyssChallengeNext;

pub fn objHatredIncSync(txn: Transaction(.CSProtoObjHatredIncSync)) !void {
    const log = std.log.scoped(.CSProtoObjHatredIncSync);

    if (txn.request.info) |info| if (info.id) |hatred_id| {
        const uuid: logic.Uuid = @bitCast(hatred_id);
        const object_type = uuid.object_type.toFightObjType() orelse return;

        if (!uuid.isWorldEnemy()) {
            log.warn("unimplemented object type: {t}", .{object_type});
            return;
        }

        const services = txn.any.services;
        if (txn.request.inc orelse false) {
            if (uuid.isTaskMonster() and !services.hasPublishedEnemyGroup(uuid))
                return txn.respondError(.ParamError);
            try services.battle.instantiateEnemyGroup(txn.any.gpa, uuid);
        }
    };

    try txn.respond(.{
        .inc = txn.request.inc,
        .info = txn.request.info,
    });
    try sendHatredReset(txn.any);
}

pub fn hatredResetToHomeSync(txn: Transaction(.CSProtoHatredResetToHomeSync)) !void {
    if (txn.request.obj_id) |id| {
        const uuid: logic.Uuid = @bitCast(id);
        if (!uuid.isWorldEnemy()) return;
        const services = txn.any.services;
        if (services.jp_campaign.run) |*run| {
            run.observeBossDefeat(&services.battle);
            if (!run.canResetGroup(uuid)) {
                return txn.respond(.{ .obj_id = txn.request.obj_id });
            }
        }
        services.battle.resetEnemyGroup(uuid);
        services.jp_shields.clearMonsterGroup(uuid);
        services.jp_weakness.clearGroup(uuid);
        if (services.jp_joint_strike) |strike| {
            if (logic.Uuid.fromInt(strike.target).sameEnemyGroup(uuid)) services.jp_joint_strike = null;
        }
    }

    try txn.respond(.{
        .obj_id = txn.request.obj_id,
    });
    try sendHatredReset(txn.any);
}

pub fn stateUpdate(txn: Transaction(.CSProtoStateUpdate)) !void {
    if (comptime proto.is_jp) try @import("jp_weakness.zig").sync(txn.any, null);
    const log = std.log.scoped(.CSProtoStateUpdate);
    const player_store = txn.any.player_store;

    const world_group = player_store.lineup.group_map.getPtr(.world).?;
    const active_uuid = logic.Uuid.hero(
        player_store.id,
        world_group.formation_controls[world_group.cur_formation].toHeroId().?,
    ).toInt();

    const services = txn.any.services;
    const map = services.effectiveMap(player_store);
    const in_campaign = if (services.jp_campaign.run) |run| run.entered else false;
    const transient = in_campaign or services.jp_dorm.room != null;
    if (services.jp_campaign.returning) return;

    if (txn.request.move_msg) |move_msg| for (move_msg.move.items) |move_item| {
        if (move_msg.map_id == tables.game.home_id) break;
        if (move_msg.map_id != map.id and (transient or move_msg.map_id != null)) break;

        if (active_uuid == move_item.uuid) {
            const move_info = move_item.info orelse continue;

            const pos = move_info.pos orelse continue;

            if (move_info.angle) |angle|
                map.angle = angle * 100;

            if (move_info.area_id) |area_id|
                map.area_id = area_id;

            map.position_x = pos.x orelse 0;
            map.position_y = pos.y orelse 0;
            map.position_z = pos.z orelse 0;

            if (!transient) {
                store.player.saveWorldMapTable(txn.any.io, player_store) catch |err| {
                    log.err("failed to save world map table: {t}", .{err});
                    return;
                };
            }

            break;
        }
    };
}

pub fn battleInfoReduce(txn: Transaction(.CSProtoBattleInfoReduce)) !void {
    const report = if (comptime proto.is_jp)
        try @import("jp_solo_material.zig").filterWaveHits(txn.any, txn.request)
    else
        txn.request.*;
    if (comptime proto.is_jp) {
        if (logic.Services.JpWeakness.isOnlyReport(&report)) {
            try @import("jp_weakness.zig").sync(txn.any, &report);
            return txn.respond(.{});
        }
    }
    const battle = &txn.any.services.battle;
    const visible = &txn.any.services.world_objects;
    var confirmed_hurts: std.ArrayList(pb.BattleInfoData) = .empty;
    if (comptime proto.is_jp) {
        confirmed_hurts = try .initCapacity(txn.any.arena, report.battle_info.items.len);
        try battle.trackVisibleHitTargets(txn.any.gpa, &report, visible);
    }
    battle.reduce(
        &report,
        if (proto.is_jp) &confirmed_hurts else null,
        if (proto.is_jp) visible else null,
        if (proto.is_jp) .{
            .player = txn.any.player_store.id,
            .sequence = txn.any.seq_no,
            .summons = &txn.any.services.jp_summons,
        } else null,
    );
    const phase_sync = if (proto.is_jp) try battle.advanceEnemyPhases(txn.any.arena) else undefined;
    if (txn.any.services.jp_campaign.run) |*run| run.observeBossDefeat(battle);
    persistCombatResources(txn.any);

    if (comptime proto.is_jp) {
        const reborn = try battle.takePetTransitions(txn.any.arena, .recovery);
        if (reborn.infos.items.len != 0) try txn.any.send(.CSProtoObjBattleInfoSync, reborn);
        for (confirmed_hurts.items) |*info| if (info.hurt_info) |*hurt| {
            hurt.from_sp = null;
            hurt.tar_sp = null;
            hurt.delta_sp = null;
            const target_index = hurt.tar_id orelse continue;
            if (target_index == 0 or target_index > txn.request.uint64_dic.items.len) continue;
            const target = txn.request.uint64_dic.items[@intCast(target_index - 1)];
            hurt.shield_cur = try txn.any.services.jp_shields.applyHit(txn.any.arena, target, hurt.shield_chg.items);
            if (hurt.cur_hp == 0) {
                for (phase_sync.infos.items) |phase| {
                    if (phase.uuid == target) break;
                } else txn.any.services.jp_shields.clearUnit(target);
            }
        };
        if (confirmed_hurts.items.len != 0) try txn.any.send(.SCProtoBattleInfoReduceNtf, .{
            .base_time = txn.request.base_time,
            .uint64_dic = txn.request.uint64_dic,
            .battle_info = confirmed_hurts,
        });
        const down = try battle.takePetTransitions(txn.any.arena, .knockdown);
        if (down.infos.items.len != 0) try txn.any.send(.CSProtoObjBattleInfoSync, down);
        const summon_deaths = try txn.any.services.jp_summons.takeMonsterDeaths(txn.any.arena);
        if (summon_deaths.infos.items.len != 0) try txn.any.send(.CSProtoObjBattleInfoSync, summon_deaths);
        if (phase_sync.infos.items.len != 0)
            try txn.any.send(.CSProtoObjBattlePhaseInfoSync, phase_sync);
    }
    const pet_energy = try battle.takePetEnergy(txn.any.arena);
    if (pet_energy.infos.items.len != 0) try txn.any.send(.CSProtoObjBattleInfoSync, pet_energy);
    if (battle.modified_count != 0) {
        const sync = try encoding.packCombatBattleInfoSync(txn.any.arena, battle);
        if (comptime proto.is_jp) if (confirmed_hurts.items.len == 0) {
            for (sync.infos.items) |*info| {
                info.hp = null;
                info.alive_state = null;
            }
        };
        try txn.any.send(.CSProtoObjBattleInfoSync, sync);
    }

    if (comptime proto.is_jp) try @import("jp_weakness.zig").sync(txn.any, &report);

    try sendHatredReset(txn.any);
    if (comptime proto.is_jp) {
        try @import("jp_solo_material.zig").observeOutcome(txn.any);
        try txn.respond(.{});
    }
}

pub fn skillStop(_: Transaction(.CSProtoSkillStop)) !void {}

pub fn skillStart(txn: Transaction(.CSProtoSkillStart)) !void {
    const battle = &txn.any.services.battle;
    const guid = txn.request.unit_id orelse return;
    if (comptime proto.is_jp) if (battle.hasActivePet(guid)) {
        const pet_id: PlayerStore.Pet.ID = @bitCast(guid);
        const config = tables.pet.getById(pet_id.config_id) orelse return;
        const skill_id = if (txn.request.skill) |skill| skill.skill_id orelse return else return;
        for (config.signature_skill_list) |entry| {
            if (entry[1] != skill_id) continue;
            if (battle.spendPetUltimateEnergy(guid, .{ .player = txn.any.player_store.id, .sequence = txn.any.seq_no })) {
                const energy = try battle.takePetEnergy(txn.any.arena);
                if (energy.infos.items.len != 0) try txn.any.send(.CSProtoObjBattleInfoSync, energy);
            }
            break;
        }
        return;
    };
    const uuid: logic.Uuid = @bitCast(guid);
    if (uuid.object_type.toFightObjType() != .FO_Hero or
        uuid.player_id != txn.any.player_store.id.toInt()) return;

    const skill = txn.request.skill orelse return;
    const skill_id = skill.skill_id orelse return;
    const config = tables.hero.getById(uuid.config_id) orelse return;
    const hero_id = std.enums.fromInt(PlayerStore.Hero.ID, uuid.config_id) orelse return;
    const slot = std.enums.fromInt(
        big_world.ESkillSlotType,
        @import("../logic/hero_skills.zig").skillSlot(&config, txn.any.player_store.hero.skinOf(hero_id), skill_id) orelse return,
    ) orelse return;

    switch (slot) {
        .ultra_skill => if (comptime proto.is_jp) {
            if (!battle.spendUltimateEnergy(uuid, .{
                .player = txn.any.player_store.id,
                .sequence = txn.any.seq_no,
            })) return;
        } else battle.drainSp(uuid),
        else => {},
    }

    persistCombatResources(txn.any);

    if (battle.modified_count != 0) try txn.any.send(
        .CSProtoObjBattleInfoSync,
        try encoding.packObjBattleInfoSync(txn.any.arena, battle, 0),
    );
}

pub fn enterHome(txn: Transaction(.CSProtoEnterHome)) !void {
    if (txn.any.services.jp_campaign.run != null or txn.any.services.jp_campaign.returning)
        return txn.respondError(.EnterInstanceSceneFail);
    if (txn.request.creator_id == txn.any.player_store.id.toInt()) {
        const map_id = tables.game.home_id;
        const borth_pos = tables.world_borthpos.queryCityBirthPos(map_id) orelse
            return txn.respondError(.ReqParamsError);
        const config = txn.any.assets.world_maps.map.getPtr(map_id) orelse
            return txn.respondError(.ReqParamsError);
        saveWorldDestination(txn.any, .initByBorthPos(&borth_pos)) catch return txn.respondError(.DB);
        txn.any.services.jp_dorm.room = null;
        try resetWorldBattle(txn.any, config, map_id, null);
        try sendWorldMapSync(txn.any, null);
    }

    try txn.respond(.{});
}

pub fn worldQuitHome(txn: Transaction(.CSProtoWorldQuitHome)) !void {
    if (txn.any.services.jp_campaign.run != null or txn.any.services.jp_campaign.returning)
        return txn.respondError(.EnterInstanceSceneFail);
    const log = std.log.scoped(.CSProtoWorldQuitHome);
    const player = txn.any.player_store;
    const map = player.world.maps.get(.exploration) orelse return txn.respondError(.ReqParamsError);
    const map_config = txn.any.assets.world_maps.map.getPtr(map.id) orelse {
        log.warn("world map with id {d} is unavailable", .{map.id});
        return txn.respondError(.ReqParamsError);
    };

    const previous_attrs = player.world.attrs;
    player.world.attrs.active_kind = .exploration;
    store.player.saveWorldAttributes(txn.any.io, player) catch |err| {
        player.world.attrs = previous_attrs;
        log.err("failed to save world attributes: {t}", .{err});
        return txn.respondError(.DB);
    };

    txn.any.services.jp_dorm.room = null;
    try resetWorldBattle(txn.any, map_config, map.id, null);
    try sendWorldMapSync(txn.any, null);
    try txn.respond(.{});
}

pub const worldMapPlayerStatus = mount.worldMapPlayerStatus;
pub const worldMapPlayerMountStatus = mount.worldMapPlayerMountStatus;
pub const sendJpMountSync = mount.sendJpMountSync;
pub const worldMapPlayerPlayerAction = mount.worldMapPlayerPlayerAction;

fn sendHatredReset(txn: *AnyTransaction) !void {
    switch (txn.services.battle.hatred.acknowledge()) {
        .reset => try txn.send(.SCProtoWorldHatredSync, .{}),
        .nothing => {},
    }
}

fn persistCombatResources(txn: *AnyTransaction) void {
    if (@import("jp_endgame_loadout.zig").isActive(txn.services)) return;
    if (!txn.services.battle.syncHeroes(txn.player_store)) return;
    store.player.saveHeroTable(txn.io, txn.player_store) catch |err| {
        std.log.scoped(.combat).err("failed to save combat resources: {t}", .{err});
    };
}

const PlayerStore = logic.PlayerStore;
const big_world = logic.big_world;
const AnyTransaction = messaging.AnyTransaction;
const Transaction = messaging.Transaction;
const pb = proto.pb;
const messaging = @import("../messaging.zig");
const encoding = @import("../encoding.zig");
const tables = @import("../tables.zig");
const logic = @import("../logic.zig");
const store = @import("../store.zig");
const proto = @import("proto");
const std = @import("std");
const scene = @import("world_sync.zig");
const sendWorldMapSync = scene.sendWorldMapSync;
const sendHeroAttrInfoSync = scene.sendHeroAttrInfoSync;
const endgame_stage = @import("jp_endgame_stage.zig");
const mount = @import("world_mount.zig");
