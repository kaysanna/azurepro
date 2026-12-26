const std = @import("std");
const proto = @import("proto");
const pb = proto.pb;
const logic = @import("logic.zig");
const tables = @import("tables.zig");
const encoding = @import("encoding.zig");
const AnyTransaction = @import("messaging.zig").AnyTransaction;
const PlayerStore = logic.PlayerStore;
const big_world = logic.big_world;

pub fn send(txn: *AnyTransaction, command: []const [:0]const u8) !void {
    if (command.len == 0) return;
    const player = txn.player_store;
    std.debug.assert(player.id != .none and txn.services.session.player_id == player.id);
    const world_edit = eq(command[0], "world");
    if (world_edit) {
        try logic.world_difficulty.sync(txn);
        const map_id = if (command.len > 3) std.fmt.parseInt(u32, command[3], 10) catch 0 else 0;
        if (map_id != 0 and txn.services.effectiveMap(player).id == map_id) {
            txn.services.world_objects.clearRetainingCapacity();
            txn.services.clearCombatTransients();
            try txn.services.battle.reset(txn.gpa, player);
            try sendWorldReload(txn);
        }
    }
    var active = try @import("messaging/jp_endgame_loadout.zig").activeSnapshot(txn);
    const displayed = if (active) |*view| view else player;
    try sendOwnedState(txn, displayed);
    const removed = removedGear(command);
    var removed_buffer = [_]u32{removed orelse 0};
    try txn.send(.CSProtoUpdateOrnament, .{
        .ornaments = try encoding.packGearBag(txn.arena, player),
        .guid = if (removed != null) .fromOwnedSlice(&removed_buffer) else .empty,
        .smelt_num = 0,
    });
    const pets = try encoding.packOwnedPets(txn.arena, displayed);
    const removed_pet = removedPet(command);
    var removed_pet_buffer = [_]u64{removed_pet orelse 0};
    try txn.send(.CSProtoPetInfoSync, .{ .pet_infos = .{
        .pets = pets,
        .guid = if (removed_pet != null) .fromOwnedSlice(&removed_pet_buffer) else .empty,
    } });
    if (removed_pet != null) {
        if (player.world.mount == 0) @import("messaging/jp_mount_actions.zig").mountChanged(txn);
        try txn.send(.CSProtoRideMountInfo, .{ .ride_id = player.world.mount, .last_ride_id = player.world.mount });
        try @import("messaging/world.zig").sendJpMountSync(txn);
    }
    try @import("messaging/jp_pet_catalog.zig").sync(txn);
    if (active != null) {
        try @import("messaging/jp_endgame_stage.zig").sendParty(txn);
    } else {
        try @import("messaging/group_sync.zig").send(txn);
    }
    try txn.send(.SCProtoHeroSkinMessageSync, try encoding.packOwnedHeroSkins(txn.arena, player));
    try txn.send(.CSProtoHeroAttrInfoSync, .{ .heros = try heroAttributes(txn.arena, displayed) });
    try syncCurrent(txn);
    try @import("messaging/group-jp.zig").sendMainHeroForms(txn, @import("logic/jp_main_hero.zig").active(player));
    if (active == null) {
        var heroes = player.hero.item_map.iterator();
        while (heroes.next()) |hero| txn.services.battle.setHeroResources(logic.Uuid.hero(player.id, hero.key), hero.value.hp, hero.value.sp);
    }
    try @import("messaging/jp_pet_stats.zig").sync(txn);
    if (active == null) for (player.pet.item_map.keys()) |id| try @import("messaging/jp_pet_stats.zig").syncOwnedMount(txn, id);
    try txn.send(.CSProtoObjBattleInfoSync, try encoding.packObjBattleInfoSync(txn.arena, &txn.services.battle, 0));
    try sendHeroes(txn, displayed);
    try txn.sink.flush();
}

fn syncCurrent(txn: *AnyTransaction) !void {
    var received = txn.services.jp_hero_elements.iterator();
    while (received.next()) |entry| {
        const snapshot = entry.value.* orelse continue;
        const hero = txn.player_store.hero.item_map.get(entry.key) orelse continue;
        if (snapshot.grade == hero.grade) continue;
        const guid = logic.Uuid.hero(txn.player_store.id, entry.key).toInt();
        if (try @import("logic/jp_hero_elements.zig").elementSync(txn.arena, guid, entry.key, snapshot.grade, hero.grade, false)) |sync|
            try txn.send(.CSProtoElementSync, sync);
        entry.value.* = .{ .request_sequence = snapshot.request_sequence, .grade = hero.grade };
    }
}

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn removedGear(command: []const [:0]const u8) ?u32 {
    if (command.len != 3 or !eq(command[0], "gear") or !eq(command[1], "remove")) return null;
    const id = std.fmt.parseInt(u32, command[2], 10) catch return null;
    return if (id != 0) id else null;
}
fn removedPet(command: []const [:0]const u8) ?u64 {
    if ((command.len != 3 and command.len != 4) or !eq(command[0], "pet") or !eq(command[1], "remove")) return null;
    const id = std.fmt.parseInt(u64, command[2], 10) catch return null;
    return if (id != 0) id else null;
}
fn alternateAvatar(player: *const PlayerStore) u32 {
    return switch (player.basic_info.sex) {
        .female => tables.game.avatar_hero_id_male,
        .male => tables.game.avatar_hero_id_female,
    };
}
fn packHeroes(arena: std.mem.Allocator, player: *PlayerStore) !std.ArrayList(pb.HeroItemInfo) {
    var heroes: std.ArrayList(pb.HeroItemInfo) = try .initCapacity(arena, player.hero.item_map.count());
    var iterator = player.hero.item_map.iterator();
    while (iterator.next()) |entry| {
        if (@intFromEnum(entry.key) == alternateAvatar(player)) continue;
        heroes.appendAssumeCapacity(try encoding.packEquippedHeroItemInfo(arena, player, logic.Uuid.hero(player.id, entry.key), entry.value.*));
    }
    return heroes;
}
fn sendHeroes(txn: *AnyTransaction, player: *PlayerStore) !void {
    try txn.send(.CSProtoSyncPlayerData, .{ .heros_info = .{ .heros = try packHeroes(txn.arena, player) } });
}
fn sendOwnedState(txn: *AnyTransaction, player: *PlayerStore) !void {
    const souls = try encoding.packOwnedSoulEssences(txn.arena, player);
    try txn.send(.CSProtoSyncPlayerData, .{
        .basic_info = try encoding.packBasicInfo(txn.arena, player, txn.services.account.view()),
        .heros_info = .{ .heros = try packHeroes(txn.arena, player) },
        .soulessence_infos = .{ .soulessences = souls },
        .sbag_infos = try encoding.packInventory(txn.arena, player),
        .attr_infos = try encoding.packGoldInfo(txn.arena, player.world_progress.goldBalance(@intCast(player.basic_info.gold.toInt()))),
    });
}
fn subModule(arena: std.mem.Allocator, attributes: *big_world.Attributes, skills: std.ArrayList(pb.UnitSkillInfo)) !std.ArrayList(pb.HeroAttrSubModuleInfo) {
    var values: std.ArrayList(pb.FightAttrOne) = try .initCapacity(arena, attributes.count());
    encoding.packFightAttrs(attributes, &values);
    var parts: std.ArrayList(pb.HeroAttrSubModuleInfo) = try .initCapacity(arena, 1);
    parts.appendAssumeCapacity(.{ .sub_module_id = 0, .attrs = .{ .attrs = values }, .skills = .{ .skills = skills } });
    return parts;
}
pub fn heroAttributes(arena: std.mem.Allocator, player: *PlayerStore) !std.ArrayList(pb.HeroAttrInfo) {
    var result: std.ArrayList(pb.HeroAttrInfo) = try .initCapacity(arena, player.hero.item_map.count());
    var iterator = player.hero.item_map.iterator();
    while (iterator.next()) |entry| {
        if (@intFromEnum(entry.key) == alternateAvatar(player)) continue;
        const config = tables.hero.getById(@intFromEnum(entry.key)).?;
        const hero = entry.value;
        var modules: std.ArrayList(pb.HeroAttrModuleInfo) = try .initCapacity(arena, 4);
        var basic: big_world.Attributes = .init(.{});
        big_world.getHeroCombatBaseAttributes(player, entry.key, &basic);
        modules.appendAssumeCapacity(.{
            .module_type = @intFromEnum(pb.HeroAttrModuleType.HAMT_HERO_BASIC),
            .sub_modules = try subModule(arena, &basic, try @import("logic/hero_skills.zig").packForClothing(arena, hero, &config, player.hero.skinOf(entry.key))),
        });
        var anima: big_world.Attributes = .init(.{});
        var anima_skills: std.ArrayList(pb.UnitSkillInfo) = .empty;
        if (player.soul_essence.item_map.get(hero.soul_essence_id)) |soul| {
            const definition = tables.soulessence.getById(tables.soulessence.configId(hero.soul_essence_id)).?;
            big_world.getSoulEssenceAttributes(definition.id, soul.lv, @intFromEnum(soul.rank), &anima);
            try anima_skills.append(arena, .{ .skill_id = definition.reishi_skill, .skill_lv = @intFromEnum(soul.stars), .skill_slot = 0, .type = 0 });
        }
        modules.appendAssumeCapacity(.{ .module_type = @intFromEnum(pb.HeroAttrModuleType.HAMT_SOULESSENCE), .sub_modules = try subModule(arena, &anima, anima_skills) });
        const uuid = logic.Uuid.hero(player.id, entry.key);
        modules.appendAssumeCapacity(try encoding.packGearAttrModule(arena, player, uuid.toInt()));
        modules.appendAssumeCapacity(try encoding.packHeroGradeAttrModule(arena, entry.key, hero.grade));
        result.appendAssumeCapacity(.{ .hero_guid = uuid.toInt(), .hero_conf_id = config.id, .type = @intFromEnum(pb.FightObjType.FO_Hero), .modules = modules });
    }
    return result;
}

fn sendWorldReload(txn: *AnyTransaction) !void {
    const player_store = txn.player_store;
    var map_points: std.ArrayList(u32) = .empty;

    const world_map = txn.services.effectiveMap(player_store);

    for (tables.world_borthpos.list) |world_borthpos| {
        if (world_borthpos.city_id == world_map.id) {
            try map_points.append(txn.arena, world_borthpos.id);
        }
    }

    var players_buf: [1]pb.WorldMapPlayer = undefined;

    var world_map_pb: pb.WorldMap = .{
        .creator_id = player_store.id.toInt(),
        .map_id = world_map.id,
        .players = .initBuffer(&players_buf),
    };

    for (player_store.world_progress.entries.keys(), player_store.world_progress.entries.values()) |key, progress| {
        if (key >> 32 != world_map.id) continue;
        const point_id: u32 = @truncate(key);
        const config = txn.assets.world_maps.map.getPtr(world_map.id) orelse continue;
        const point = config.getPoint(point_id) orelse continue;
        if (!point.config.permitsSimpleCollectible()) continue;
        _ = tables.world_loot.resolveSimple(point.config.spawner_id) orelse continue;
        try world_map_pb.objs.append(txn.arena, .{
            .obj_id = point_id,
            .active = progress.complete == 0 or point.config.keep_on_complete != 0,
            .complete = progress.complete != 0,
            .state_data = .{ .step = progress.step, .complete = progress.complete != 0 },
        });
    }

    const move_info: pb.MoveInfo = .{
        .pos = .{
            .x = world_map.position_x,
            .y = world_map.position_y,
            .z = world_map.position_z,
        },
        .angle = world_map.angle,
        .area_id = world_map.area_id,
        .move_status = @intFromEnum(pb.MoveStatus.MS_TRANSFER),
        .timestamp = @intCast(txn.time.toSeconds()),
    };

    const world_group = player_store.lineup.group_map.getPtr(.world).?;
    const formation_index = world_group.cur_formation;

    var group_heros_buf: [PlayerStore.Lineup.Formation.HeroPos.count]u64 = undefined;
    var group_hero_mid_buf: [PlayerStore.Lineup.Formation.HeroPos.count]u64 = undefined;

    var group: pb.WorldMapGroup = .{
        .heros = .initBuffer(&group_heros_buf),
        .hero_mid = .initBuffer(&group_hero_mid_buf),
        .control = if (world_group.formation_controls[formation_index].toHeroId()) |hero_id|
            logic.Uuid.hero(player_store.id, hero_id).toInt()
        else
            null,
    };

    for (world_group.formation_heros[formation_index]) |hero_pos| {
        const hero_id = hero_pos.toHeroId() orelse continue;
        const uuid: logic.Uuid = .hero(player_store.id, hero_id);

        group.heros.appendAssumeCapacity(uuid.toInt());
        group.hero_mid.appendAssumeCapacity(uuid.toInt());
    }

    const basic_info = &txn.player_store.basic_info;

    var player_move_buf: [1]pb.MoveInfo = undefined;

    var player: pb.WorldMapPlayer = .{
        .player_id = player_store.id.toInt(),
        .move = .initBuffer(&player_move_buf),
        .status = if (player_store.world.mount != 0 and txn.services.jp_campaign.run == null)
            @intFromEnum(pb.WorldMapPlayerStatusType.WMPST_MOUNT)
        else
            @intFromEnum(pb.WorldMapPlayerStatusType.WMPST_NORMAL),
        .reason = 0,
        .host = true,
        .name = basic_info.name.view(),
        .face = .{
            .sex = basic_info.sex.toPlayerSexType(),
            .height = 90,
            .complexion = 0,
        },
        .group = group,
        .mount = player_store.world.mount,
        .mount_status = player_store.world.mount_status,
        .apparel_info = .{ .apparel_ids = .empty },
    };

    if (proto.is_jp) player.clothes_info = try encoding.packWornClothes(txn.arena, player_store);
    player.move.appendAssumeCapacity(move_info);

    world_map_pb.players.appendAssumeCapacity(player);

    try txn.send(.CSProtoWorldMapPointSync, .{ .u32s = map_points });

    try txn.send(.CSProtoWorldMapSync, .{
        .cmd = @intFromEnum(pb.WorldMapCmdType.WMCT_ENTER),
        .creator_id = player_store.id.toInt(),
        .map_id = world_map.id,
        .player_id = player_store.id.toInt(),
        .notify_id = player_store.id.toInt(),
        .zone_id = 0,
        .client_trans_data = null,
        .chats = .empty,
        .map_info = world_map_pb,
    });
}
