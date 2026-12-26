const Battle = @import("Battle.zig");
const EnemyResources = Battle.EnemyResources;
const EnemyPhases = @import("JpEnemyPhases.zig");
const Assets = @import("../../Assets.zig");
const tables = @import("../../tables.zig");
const logic = @import("../../logic.zig");
const Uuid = logic.Uuid;
const big_world = logic.big_world;
const proto = @import("proto");
const std = @import("std");
const log = std.log.scoped(.@"gamesv::logic::Services::Battle");

const EnemyContext = struct {
    config: *const Assets.WorldMaps.Entry,
    point: Assets.WorldMaps.Entry.Point.View,
    pack: tables.enemy_pack.Entry,
    enemy: tables.enemy.Entry,
};

fn resolveEnemy(battle: *const Battle, uuid: Uuid) ?EnemyContext {
    if (!uuid.isWorldEnemy()) return null;
    const config = battle.map_config orelse return null;
    const point = config.getPoint(uuid.player_id) orelse return null;
    const group = tables.world_enemy_group.getById(point.config.expand_id) orelse return null;
    if (uuid.config_id >= group.enemy_list.len) return null;
    const pack = tables.enemy_pack.getById(group.enemy_list[uuid.config_id]) orelse return null;
    const enemy = tables.enemy.getById(pack.enemy_id) orelse return null;
    return .{ .config = config, .point = point, .pack = pack, .enemy = enemy };
}

pub fn enemyResources(battle: *const Battle, uuid: Uuid) ?EnemyResources {
    const context = resolveEnemy(battle, uuid) orelse return null;
    const point = context.point;
    const pack = context.pack;
    const enemy = context.enemy;

    const slice = battle.objects.slice();
    if (std.mem.findScalar(Uuid, slice.items(.uuid), uuid)) |index| {
        return .{ .hp = slice.items(.hp)[index], .sp = slice.items(.sp)[index], .phases = slice.items(.phases)[index] };
    }
    return initialEnemyResources(battle, context.config, &point, &pack, &enemy);
}

pub fn enemyLevel(battle: *const Battle, uuid: Uuid) ?u32 {
    const context = resolveEnemy(battle, uuid) orelse return null;
    const areas = context.point.worldAreaIds();
    return getEnemyLevelForContext(&context.pack, battle.world_map_id, if (areas.len == 0) 0 else areas[0], battle.world_difficulty orelse 1, battle.dungeon_id);
}

pub fn worldEnemySummonSource(battle: *const Battle, uuid: Uuid) ?@import("JpSummons.zig").MonsterSource {
    const context = resolveEnemy(battle, uuid) orelse return null;
    const point = context.point;
    const pack = context.pack;
    const enemy = context.enemy;
    const slice = battle.objects.slice();
    const index = std.mem.findScalar(Uuid, slice.items(.uuid), uuid) orelse return null;
    const maximum = if (slice.items(.phases)[index]) |phases|
        phases.maximum()
    else
        initialEnemyResources(battle, context.config, &point, &pack, &enemy).hp.toInt();
    return .{ .unit = enemy.unit_id, .maximum = maximum };
}

pub fn jpWeaknessProfile(battle: *const Battle, uuid: Uuid) ?@import("JpWeakness.zig").Profile {
    const context = resolveEnemy(battle, uuid) orelse return null;
    const point = context.point;
    const pack = context.pack;
    const enemy = context.enemy;
    const threshold = tables.enemy_weakness.jointStrikeThreshold(enemy.id) orelse return null;
    const areas = point.worldAreaIds();
    const map_id = battle.world_map_id;
    const level = getEnemyLevelForContext(&pack, map_id, if (areas.len == 0) 0 else areas[0], battle.world_difficulty orelse 1, battle.dungeon_id);
    const template_id = if (pack.template_id == 0) enemy.enemy_type else pack.template_id;
    const max_raw = big_world.getEnemyBaseAttrValue(.weakness_point_max, enemy.id, template_id, level);
    const scale = @import("../jp_campaign.zig").enemyWeaknessScale(battle.dungeon_id, map_id, point.config.id, pack.id);
    const maximum = @divFloor(max_raw * scale, 100_000_000);
    if (maximum <= 0 or maximum > std.math.maxInt(i32)) return null;
    const delay = big_world.getEnemyBaseAttrValue(.wp_recovery_delay, enemy.id, template_id, level);
    const rate = big_world.getEnemyBaseAttrValue(.wp_recovery_rate, enemy.id, template_id, level);
    const duration = big_world.getEnemyBaseAttrValue(.wp_break_time, enemy.id, template_id, level);
    const ending = big_world.getEnemyBaseAttrValue(.wp_break_end_time, enemy.id, template_id, level);
    return .{
        .maximum = @intCast(maximum),
        .joint_strike_threshold = threshold,
        .recovery_delay_ms = @intCast(@max(0, delay)),
        .recovery_rate = @as(f64, @floatFromInt(@max(0, rate))) / 10_000,
        .break_ms = @intCast(@max(0, duration)),
        .ending_ms = @intCast(@max(0, ending)),
    };
}

pub fn initialEnemyResources(
    battle: *const Battle,
    config: *const Assets.WorldMaps.Entry,
    point: *const Assets.WorldMaps.Entry.Point.View,
    pack: *const tables.enemy_pack.Entry,
    enemy: *const tables.enemy.Entry,
) EnemyResources {
    const areas = point.worldAreaIds();
    const area_id = if (areas.len == 0) 0 else areas[0];
    const map_id = if (comptime proto.is_jp) battle.world_map_id else config.points[0].city_id;
    const difficulty = if (comptime proto.is_jp) battle.world_difficulty orelse 1 else 1;
    const level = getEnemyLevelForContext(pack, map_id, area_id, difficulty, battle.dungeon_id);
    const template_id = if (pack.template_id == 0) enemy.enemy_type else pack.template_id;
    const hp = big_world.getEnemyBaseAttrValue(.maxhp, pack.enemy_id, template_id, level);
    if (comptime proto.is_jp) {
        const scale = @import("../jp_campaign.zig").enemyHpScale(battle.dungeon_id, map_id, point.config.id, pack.id);
        const full_hp = (@as(f32, @floatFromInt(hp)) / 10_000) * (@as(f32, @floatFromInt(scale)) / 10_000);
        if (EnemyPhases.init(tables.enemy_hp_phases.weights(pack.enemy_id), full_hp)) |phases|
            return .{ .hp = @enumFromInt(phases.maximum()), .phases = phases };
        return .{ .hp = @enumFromInt(@divFloor(hp * scale, 100_000_000)) };
    }
    return .{ .hp = @enumFromInt(@divFloor(hp, 10_000)) };
}

fn getEnemyLevelForContext(enemy_pack: *const tables.enemy_pack.Entry, map_id: ?u32, area_id: u32, difficulty: u32, dungeon_id: ?u32) u32 {
    if (comptime proto.is_jp) {
        const resolved = logic.world_difficulty.resolveEnemyLevel(enemy_pack, .{
            .world = if (map_id) |id| .{ .map_id = id, .difficulty = difficulty, .first_area_id = area_id } else null,
            .dungeon = if (dungeon_id) |id| .{ .instance_id = id } else null,
            .task = .none,
        }) catch |err| {
            log.warn("JP enemy pack {d} uses offline level fallback after context resolution failed: {t}", .{ enemy_pack.id, err });
            return @intCast(tables.game.default_monster_level);
        };
        return resolved.level;
    }
    const level_param = if (area_id == 0) enemy_pack.level_parameter else lookup: for (enemy_pack.level_area_parameter) |entry| {
        if (entry.key == area_id) break :lookup entry.value;
    } else break :lookup enemy_pack.level_parameter;

    if (enemy_pack.level_policy != 1) {
        log.warn("unimplemented level policy: {d}", .{enemy_pack.level_policy});
        return 1;
    } else return if (tables.world_difficulty_obj_level.get(level_param, difficulty, map_id.?)) |obj|
        obj.monster_level
    else
        1;
}
