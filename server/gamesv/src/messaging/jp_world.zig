const std = @import("std");
const messaging = @import("../messaging.zig");
const Transaction = messaging.Transaction;
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const encoding = @import("../encoding.zig");
const store = @import("../store.zig");
const pb = @import("proto").pb;
const Point = @import("../Assets.zig").WorldMaps.Entry.Point;

const AreaBuffPoint = struct {
    map_id: u32,
    point_id: u32,
    spawner_id: u32,
    buff_id: u32,
};

const area_buff_points: []const AreaBuffPoint = @import("tables/world_area_buffs");

pub fn gamePause(txn: Transaction(.CSProtoGamePause)) !void {
    const event = txn.request.game_time orelse return;
    const pause = txn.request.operate orelse return;
    const time = &txn.any.services.jp_time;
    const receipt: u64 = @intCast(@max(0, std.Io.Timestamp.now(txn.any.io, .awake).toMilliseconds()));
    _ = time.campaign.setPaused(event, pause, receipt);
    if (time.legacy_weakness.setPaused(event, pause, receipt) and time.local.epoch == 0)
        try @import("jp_weakness.zig").sync(txn.any, null);
    try @import("jp_endgame_stage.zig").syncClock(txn.any);
}

pub fn privateCombatClock(txn: Transaction(.CSProtoPrivateCombatClock)) !void {
    const receipt: u64 = @intCast(@max(0, std.Io.Timestamp.now(txn.any.io, .awake).toMilliseconds()));
    if (!txn.any.services.jp_time.reportLocal(txn.request.u64s.items, receipt)) return;
    try @import("jp_weakness.zig").sync(txn.any, null);
}

pub fn checkAreaBuff(txn: Transaction(.CSProtoWorldCheckAreaBuff)) !void {
    const point_id = txn.request.obj_id orelse return txn.respondError(.ReqParamsError);
    if (txn.request.bIn == null) return txn.respondError(.ReqParamsError);
    const services = txn.any.services;
    const config = services.battle.map_config orelse return txn.respondError(.ReqParamsError);
    const point = (config.getPoint(point_id) orelse return txn.respondError(.ReqParamsError)).config;
    const map_id = services.effectiveMap(txn.any.player_store).id;
    if (point.city_id != map_id or !point.isAreaTrigger()) return txn.respondError(.ReqParamsError);
    for (area_buff_points) |entry| {
        if (entry.map_id != map_id or entry.point_id != point_id or
            entry.spawner_id != point.spawner_id or entry.buff_id != point.expand_id) continue;
        return txn.respond(.{});
    }
    return txn.respondError(.ReqParamsError);
}

pub fn activeBehavior(txn: Transaction(.CSProtoWorldMapActiveBehavior)) !void {
    const behavior = std.enums.fromInt(pb.PlayerActiveBehavior, txn.request.type orelse 0) orelse
        return txn.respondError(.ReqParamsError);
    switch (behavior) {
        .PAB_FALL => {},
        .PAB_REVIVE_LAST_POINT => return txn.respondError(.ReqParamsError),
        .PAB_NEAR_TRANS_POINT => {
            if (@import("jp_endgame_loadout.zig").isActive(txn.any.services)) return txn.respondError(.ReqParamsError);
            const player = txn.any.player_store;
            const battle = &txn.any.services.battle;
            const restored = battle.recoverParty(player);
            const previous_heroes = player.hero.item_map;
            if (battle.syncHeroes(player)) {
                store.player.saveHeroTable(txn.any.io, player) catch |err| {
                    player.hero.item_map = previous_heroes;
                    std.log.scoped(.combat).err("failed to save waypoint recovery: {t}", .{err});
                    return txn.respondError(.DB);
                };
            }
            if (battle.modified_count != 0) {
                const sync = try encoding.packObjBattleInfoSync(txn.any.arena, battle, 0);
                for (sync.infos.items) |*info| {
                    const uuid = logic.Uuid.fromInt(info.uuid.?);
                    if (uuid.object_type.toFightObjType() != .FO_Hero or uuid.player_id != player.id.toInt())
                        continue;
                    const id = std.enums.fromInt(tables.hero.Id, uuid.config_id) orelse continue;
                    if (restored.contains(id)) {
                        info.reason = @intFromEnum(pb.HeroBattleInfoSyncReason.HBISR_TRANS_POINT);
                    }
                }
                try txn.any.send(.CSProtoObjBattleInfoSync, sync);
            }
        },
    }
    try txn.respond(.{});
}

pub fn hatredReset(txn: Transaction(.CSProtoHatredResetSync)) !void {
    const id = txn.request.obj_id orelse return txn.respondError(.ParamError);
    const is_player = txn.request.is_player orelse false;
    const battle = &txn.any.services.battle;

    if (is_player) {
        if (id != txn.any.player_store.id.toInt()) return txn.respondError(.ParamError);
        battle.resetHatred();
        txn.any.services.jp_shields.clearMonsterGroup(null);
        txn.any.services.jp_weakness.clear();
        txn.any.services.jp_joint_strike = null;
    } else {
        const group = if (std.math.cast(u32, id)) |point|
            logic.Uuid.monster(point, 0)
        else
            logic.Uuid.fromInt(id);
        if (!group.isWorldEnemy()) return txn.respondError(.ParamError);
        const can_reset = if (txn.any.services.jp_campaign.run) |*run| run.canResetGroup(group) else true;
        if (can_reset) {
            battle.resetEnemyGroup(group);
            txn.any.services.jp_weakness.clearGroup(group);
            if (txn.any.services.jp_joint_strike) |strike| {
                if (logic.Uuid.fromInt(strike.target).sameEnemyGroup(group)) txn.any.services.jp_joint_strike = null;
            }
        }
        txn.any.services.jp_shields.clearMonsterGroup(group);
    }

    try txn.respond(.{ .is_player = is_player, .obj_id = id, .reason = 1 });
    if (battle.hatred.acknowledge() == .reset or is_player)
        try txn.any.send(.SCProtoWorldHatredSync, .{});
}

pub fn appearance(txn: *messaging.AnyTransaction, guid: u64, origin: logic.Services.WorldObject) !?pb.SCObjAppear {
    const uuid = logic.Uuid.fromInt(guid);
    const kind = uuid.object_type.toFightObjType() orelse return null;
    if (kind == .FightObjType_FOPuzzleObj and origin.play_id != 0)
        return try objectAppearance(txn, guid, kind, .{ .unit_id = guid }, origin);
    const battle = &txn.services.battle;
    const config = battle.map_config orelse return null;
    const point = config.getPoint(uuid.player_id) orelse return null;
    var fight_data: ?pb.FightObjBaseData = null;
    var monster_data: ?pb.MonsterBaseData = null;
    switch (kind) {
        .FightObjType_FOMonster, .FightObjType_FOTaskMonster => {
            if (!point.config.isMonsterSpawner()) return null;
            const resources = battle.enemyResources(uuid) orelse return null;
            fight_data = .{ .hp = resources.hp.toInt(), .sp = resources.sp.toInt() };
            const phase = resources.phaseSnapshot(uuid);
            const break_info = if (resources.hp.aliveState() == .alive)
                @import("jp_weakness.zig").monsterAppearance(txn, uuid)
            else
                null;
            if (phase != null or break_info != null) monster_data = .{ .info = phase, .break_info = break_info };
        },
        .FightObjType_FOPuzzleObj => {
            if (uuid.config_id != 0) return null;
        },
        else => return null,
    }
    var info = try objectAppearance(txn, guid, kind, .{
        .unit_id = guid,
        .fobj_base_data = fight_data,
        .mon_base_data = monster_data,
    }, origin);
    if (point.config.isAnnounced() or Point.playableObject(uuid.player_id) != null) info.lv = battle.enemyLevel(uuid);
    return info;
}

fn objectAppearance(
    txn: *messaging.AnyTransaction,
    guid: u64,
    kind: pb.FightObjType,
    battle_data: pb.BattleEntitySyncInfo,
    origin: logic.Services.WorldObject,
) !pb.SCObjAppear {
    const uuid = logic.Uuid.fromInt(guid);
    const slot: u32 = if (kind == .FightObjType_FOPuzzleObj) 0 else uuid.config_id;
    var indexes: std.ArrayList(pb.ObjAppearIndexData) = .empty;
    try indexes.append(txn.arena, .{ .obj_index = slot, .cli_battle_data = battle_data });
    return .{
        .agent_uid = guid,
        .agent_type = if (kind == .FightObjType_FOPuzzleObj) 8 else 4,
        .obj = .{
            .obj_id = if (kind == .FightObjType_FOPuzzleObj) uuid.player_id else Point.playableObject(uuid.player_id) orelse uuid.player_id,
            .obj_type = kind,
            .obj_data = indexes,
            .obj_index = slot,
            .cli_battle_data = battle_data,
            .task_id = if (origin.task_id != 0) origin.task_id else null,
            .play_id = if (origin.play_id != 0) origin.play_id else null,
        },
        .is_client_create = true,
    };
}

pub fn tryCreate(txn: Transaction(.CSProtoTryCreateWorldObj)) !void {
    var replies: std.ArrayList(pb.TryCreateWorldObjRsp) = .empty;
    if (txn.request.objs.items.len > 256) return txn.respondError(.WorldObjExist);
    var appearances: std.ArrayList(pb.SCObjAppear) = .empty;
    for (txn.request.objs.items) |guid| {
        const info = try appearance(txn.any, guid, .{}) orelse return txn.respondError(.WorldObjExist);
        try appearances.append(txn.any.arena, info);
    }
    try txn.any.services.world_objects.ensureUnusedCapacity(txn.any.gpa, @intCast(appearances.items.len));
    for (appearances.items) |info| {
        const guid = info.agent_uid.?;
        const entry = txn.any.services.world_objects.getOrPutAssumeCapacity(guid);
        entry.value_ptr.* = .{};
        try replies.append(txn.any.arena, .{ .guid = guid, .agent_uid = guid, .is_new = !entry.found_existing });
        try txn.any.send(.SCProtoObjAppearNtf, info);
    }
    try txn.respond(.{ .objs = replies });
}

pub fn tryDelete(txn: Transaction(.CSProtoTryDeleteWorldObj)) !void {
    if (txn.request.u64s.items.len > 256) return txn.respondError(.WorldObjExist);
    try removeObjects(txn.any, txn.request.u64s.items);
    try txn.respond(.{});
}

fn removeObjects(txn: *messaging.AnyTransaction, guids: []const u64) !void {
    for (guids) |guid| {
        if (!txn.services.world_objects.remove(guid)) continue;
        if (txn.services.jp_joint_strike) |strike| {
            if (strike.target == guid) txn.services.jp_joint_strike = null;
        }
        try txn.send(.SCProtoObjDisappearNtf, .{ .agent_uid = guid, .is_client_create = true });
    }
}

pub fn clientCreateMonster(txn: Transaction(.CSProtoClientCreateMonster)) !void {
    const request = txn.request;
    const point_id = request.obj_id orelse 0;
    const origin: logic.Services.WorldObject = .{ .task_id = request.task_id orelse 0, .play_id = request.play_id orelse 0 };
    var uids: std.ArrayList(u64) = .empty;
    var appearances: std.ArrayList(pb.SCObjAppear) = .empty;
    const spawn_id: ?u32 = if (origin.play_id == 0) point_id else Point.playableId(origin.play_id, point_id);
    if (spawn_id) |id| {
        var slot: u24 = 0;
        while (slot < 256) : (slot += 1) {
            var uuid: logic.Uuid = .monster(id, slot);
            if (origin.task_id != 0) uuid.object_type = .fromFightObjType(.FightObjType_FOTaskMonster);
            const info = try appearance(txn.any, uuid.toInt(), origin) orelse break;
            try uids.append(txn.any.arena, uuid.toInt());
            try appearances.append(txn.any.arena, info);
        }
    }
    if (uids.items.len == 0) {
        std.log.scoped(.jp_world).warn("no enemy group for point {d}, task {d}, playable {d} (object {d})", .{
            point_id, origin.task_id, origin.play_id, request.play_obj_id orelse 0,
        });
        return txn.respondError(.WorldObjExist);
    }
    try txn.any.services.world_objects.ensureUnusedCapacity(txn.any.gpa, @intCast(uids.items.len));
    for (uids.items) |guid| txn.any.services.world_objects.putAssumeCapacity(guid, origin);
    try txn.respond(.{ .cli_seq = request.cli_seq, .uid = uids });
    for (appearances.items) |info| try txn.any.send(.SCProtoObjAppearNtf, info);
}

pub fn clientCreateWorldItem(txn: Transaction(.CSProtoClientCreateWorldItem)) !void {
    const request = txn.request;
    const object_id = request.obj_id orelse 0;
    const origin: logic.Services.WorldObject = .{ .task_id = request.task_id orelse 0, .play_id = request.play_id orelse 0 };
    const play_id = std.math.cast(u24, origin.play_id) orelse return txn.respondError(.WorldObjExist);
    const guid = (logic.Uuid{
        .player_id = object_id,
        .config_id = play_id,
        .object_type = .fromFightObjType(.FightObjType_FOPuzzleObj),
    }).toInt();
    const info = try appearance(txn.any, guid, origin) orelse {
        std.log.scoped(.jp_world).warn("no map point {d} for a world item", .{object_id});
        return txn.respondError(.WorldObjExist);
    };
    try txn.any.services.world_objects.put(txn.any.gpa, guid, origin);
    try txn.respond(.{ .cli_seq = request.cli_seq, .uid = guid });
    try txn.any.send(.SCProtoObjAppearNtf, info);
}

pub fn clientDeleteAgent(txn: Transaction(.CSProtoClientDeleteAgent)) !void {
    try removeObjects(txn.any, txn.request.uids.items);
    try txn.respond(.{});
}

pub fn appearRequest(txn: Transaction(.CSProtoObjAppearReq)) !void {
    var result: std.ArrayList(pb.SCObjAppear) = .empty;
    if (txn.request.agent_uids.items.len > 256) return txn.respondError(.WorldObjExist);
    for (txn.request.agent_uids.items) |guid| {
        const origin = txn.any.services.world_objects.get(guid) orelse continue;
        if (try appearance(txn.any, guid, origin)) |info| try result.append(txn.any.arena, info);
    }
    try txn.respond(.{ .obj = result });
}
