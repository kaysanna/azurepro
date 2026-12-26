pub fn resetWorldBattle(txn: *AnyTransaction, map_config: *const Assets.WorldMaps.Entry, map_id: u32, dungeon_id: ?u32) !void {
    const services = txn.services;
    services.battle.map_config = map_config;
    services.world_objects.clearRetainingCapacity();
    services.clearCombatTransients();
    try services.battle.resetForMap(txn.gpa, txn.player_store, map_id, dungeon_id);
}

pub fn syncWorldEntry(txn: *AnyTransaction, client_trans_data: ?u32) !void {
    try sendWorldMapSync(txn, client_trans_data);
    try sendHeroAttrInfoSync(txn);
    try txn.send(.CSProtoObjBattleInfoSync, try encoding.packObjBattleInfoSync(txn.arena, &txn.services.battle, 1));
}

pub fn inEndgame(txn: *AnyTransaction) bool {
    const run = txn.services.jp_campaign.run orelse return false;
    return @import("../logic/jp_endgame.zig").isEndgame(run.entry);
}

pub fn sendWorldMapSync(txn: *AnyTransaction, ctd: ?u32) !void {
    const player_store = txn.player_store;
    var map_points: std.ArrayList(u32) = .empty;

    const world_map = txn.services.effectiveMap(player_store);

    for (tables.world_borthpos.list) |world_borthpos| {
        if (proto.is_jp or world_borthpos.city_id == world_map.id) {
            try map_points.append(txn.arena, world_borthpos.id);
        }
    }

    var players_buf: [1]pb.WorldMapPlayer = undefined;

    var world_map_pb: pb.WorldMap = .{
        .creator_id = player_store.id.toInt(),
        .map_id = world_map.id,
        .players = .initBuffer(&players_buf),
    };

    const endgame = @import("../logic/jp_endgame.zig");
    var hero_buffs: [2]u32 = undefined;
    const Removed = @typeInfo(@TypeOf(endgame.otherHeroEffects)).@"fn".params[1].type.?;
    var removed_buffs: @typeInfo(Removed).pointer.child = undefined;
    if (@import("jp_endgame_flow.zig").isActive(txn)) {
        const state = &txn.services.jp_endgame;
        const set = endgame.buffs(state.level.?);
        hero_buffs = .{ set.heroes, set.heroBuff(state.teams[state.team_index].buff_id).? };
        world_map_pb.map_ele = .{ .hero_ele = .{
            .all = .fromOwnedSlice(&hero_buffs),
            .del = .fromOwnedSlice(endgame.otherHeroEffects(&hero_buffs, &removed_buffs)),
        } };
    } else {
        world_map_pb.map_ele = .{ .hero_ele = .{ .del = .fromOwnedSlice(endgame.otherHeroEffects(&.{}, &removed_buffs)) } };
    }

    if (inEndgame(txn)) {
        const run = txn.services.jp_campaign.run.?;
        try world_map_pb.objs.append(txn.arena, .{
            .obj_id = @import("../logic/jp_endgame.zig").lightPoint(run.entry),
            .active = !run.light_complete,
            .complete = run.light_complete,
        });
    }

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

    if (txn.assets.world_maps.map.getPtr(world_map.id)) |config| for (config.points) |*point| {
        if (!point.isAnnounced()) continue;
        try world_map_pb.objs.append(txn.arena, try announcedObject(txn.arena, point));
    };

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

    const endgame_run = if (inEndgame(txn)) txn.services.jp_campaign.run else null;
    if (endgame_run) |run| group.control = run.endgame_control;
    const entry_party = if (endgame_run) |run| run.endgame_party.? else world_group.formation_heros[formation_index];
    for (entry_party) |hero_pos| {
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
        .status = if (player_store.world.mount != 0 and txn.services.jp_campaign.run == null and txn.services.jp_dorm.room == null)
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
        .client_trans_data = ctd,
        .chats = .empty,
        .map_info = world_map_pb,
    });
}

pub fn sendHeroAttrInfoSync(txn: *AnyTransaction) !void {
    const hero_count = PlayerStore.Hero.ItemMap.len - 1;
    const module_count = if (proto.is_jp) 4 else 3;
    const sub_module_count = 1;

    var heroes_buf: [hero_count]pb.HeroAttrInfo = undefined;
    var modules_buf: [hero_count * module_count]pb.HeroAttrModuleInfo = undefined;
    var sub_modules_buf: [hero_count * module_count * sub_module_count]pb.HeroAttrSubModuleInfo = undefined;
    var attrs_buf: [hero_count * module_count * sub_module_count * big_world.Attributes.len]pb.FightAttrOne = undefined;
    var se_skills_buf: [hero_count]pb.UnitSkillInfo = undefined;

    var heroes: std.ArrayList(pb.HeroAttrInfo) = .initBuffer(&heroes_buf);

    var it = txn.player_store.hero.item_map.iterator();
    var i: usize = 0;

    while (it.next()) |entry| {
        const hero_id = entry.key;
        const hero = entry.value;

        if (@intFromEnum(hero_id) == @as(u32, switch (txn.player_store.basic_info.sex) {
            .female => tables.game.avatar_hero_id_male,
            .male => tables.game.avatar_hero_id_female,
        })) continue;

        var hero_modules: std.ArrayList(pb.HeroAttrModuleInfo) = .initBuffer(modules_buf[i * module_count .. i * module_count + module_count]);

        const uuid: logic.Uuid = .hero(txn.player_store.id, hero_id);
        const conf = tables.hero.getById(@intFromEnum(hero_id)).?;

        var basic_mod_sub_mods: std.ArrayList(pb.HeroAttrSubModuleInfo) = .initBuffer(sub_modules_buf[(i * module_count) * sub_module_count .. (i * module_count + 1) * sub_module_count]);

        const hero_skills = try @import("../logic/hero_skills.zig").packForClothing(txn.arena, hero, &conf, txn.player_store.hero.skinOf(hero_id));

        var hero_attr_map: big_world.Attributes = .init(.{});
        big_world.getHeroCombatBaseAttributes(txn.player_store, hero_id, &hero_attr_map);

        var hero_attrs: std.ArrayList(pb.FightAttrOne) = .initBuffer(attrs_buf[(i * module_count) * big_world.Attributes.len .. (i * module_count) * big_world.Attributes.len + big_world.Attributes.len]);
        encoding.packFightAttrs(&hero_attr_map, &hero_attrs);

        basic_mod_sub_mods.appendAssumeCapacity(.{
            .sub_module_id = 0,
            .attrs = .{ .attrs = hero_attrs },
            .skills = if (proto.is_jp) .{ .skills = hero_skills } else hero_skills,
        });

        hero_modules.appendAssumeCapacity(.{
            .module_type = @intFromEnum(pb.HeroAttrModuleType.HAMT_HERO_BASIC),
            .sub_modules = basic_mod_sub_mods,
        });

        if (txn.player_store.soul_essence.item_map.get(hero.soul_essence_id)) |se| {
            const se_cfg = tables.soulessence.getById(tables.soulessence.configId(hero.soul_essence_id)).?;

            var se_mod_sub_mods: std.ArrayList(pb.HeroAttrSubModuleInfo) = .initBuffer(sub_modules_buf[(i * module_count + 1) * sub_module_count .. (i * module_count + 2) * sub_module_count]);

            var se_skills: std.ArrayList(pb.UnitSkillInfo) = .initBuffer(se_skills_buf[i .. i + 1]);
            se_skills.appendAssumeCapacity(.{
                .skill_id = se_cfg.reishi_skill,
                .skill_lv = @intFromEnum(se.stars),
                .skill_slot = 0,
                .type = 0,
            });

            var se_attr_map: big_world.Attributes = .init(.{});
            big_world.getSoulEssenceAttributes(
                se_cfg.id,
                se.lv,
                @intFromEnum(se.rank),
                &se_attr_map,
            );

            const se_attrs_slice = attrs_buf[(i * module_count + 1) * big_world.Attributes.len .. (i * module_count + 1) * big_world.Attributes.len + big_world.Attributes.len];
            var se_attrs_list: std.ArrayList(pb.FightAttrOne) = .initBuffer(se_attrs_slice);
            encoding.packFightAttrs(&se_attr_map, &se_attrs_list);

            se_mod_sub_mods.appendAssumeCapacity(.{
                .sub_module_id = 0,
                .attrs = .{ .attrs = se_attrs_list },
                .skills = if (proto.is_jp) .{ .skills = se_skills } else se_skills,
            });

            hero_modules.appendAssumeCapacity(.{
                .module_type = @intFromEnum(pb.HeroAttrModuleType.HAMT_SOULESSENCE),
                .sub_modules = se_mod_sub_mods,
            });
        }

        hero_modules.appendAssumeCapacity(try encoding.packGearAttrModule(txn.arena, txn.player_store, uuid.toInt()));
        if (comptime proto.is_jp)
            hero_modules.appendAssumeCapacity(try encoding.packHeroGradeAttrModule(txn.arena, hero_id, hero.grade));

        heroes.appendAssumeCapacity(.{
            .hero_guid = @truncate(uuid.toInt()),
            .hero_conf_id = conf.id,
            .type = @intFromEnum(pb.FightObjType.FO_Hero),
            .modules = hero_modules,
        });

        i += 1;
    }

    try txn.send(.CSProtoHeroAttrInfoSync, .{ .heros = heroes });
    if (comptime proto.is_jp) try @import("jp_pet_stats.zig").sync(txn);
}

const PlayerStore = logic.PlayerStore;
const big_world = logic.big_world;
const AnyTransaction = messaging.AnyTransaction;
const pb = proto.pb;
const messaging = @import("../messaging.zig");
const encoding = @import("../encoding.zig");
const Assets = @import("../Assets.zig");
const tables = @import("../tables.zig");
const logic = @import("../logic.zig");
const proto = @import("proto");
const std = @import("std");

const no_special_member = std.math.maxInt(u32);

fn announcedObject(arena: std.mem.Allocator, point: *const @import("../Assets.zig").WorldMaps.Entry.Point) !pb.WorldObj {
    const floatToInt = logic.math.floatToInt;
    var members: std.ArrayList(u32) = .empty;
    if (tables.world_enemy_group.getById(point.expand_id)) |group| {
        for (0..@min(group.display_count, group.enemy_list.len)) |index| try members.append(arena, @intCast(index));
    }
    return .{
        .obj_id = point.id,
        .active = true,
        .complete = false,
        .pos = .{ .x = floatToInt(point.position[0]), .y = floatToInt(point.position[1]), .z = floatToInt(point.position[2]) },
        .expand_data = .{
            .battle_group = .{ .world_indexes = members, .special_index = no_special_member },
            .dynamic_obj = .{
                .spawner_id = point.spawner_id,
                .expand_id = point.expand_id,
                .source_type = .DynamicObjSourceType_DostPlayerPlaced,
                .rotation = point.rotation[1],
            },
        },
    };
}
