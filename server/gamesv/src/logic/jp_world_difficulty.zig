const std = @import("std");
const proto = @import("proto");
const messaging = @import("../messaging.zig");
const tables = @import("../tables.zig");

pub const Entry = struct { id: u32, mapid: u32, difficult_lv: u32 };
pub const entries: []const Entry = if (proto.is_jp) @import("tables/world_difficulty_city") else &.{};

const AuthoredContexts = struct {
    const Task = struct { id: u32, level_group: u32 };
    const Dungeon = struct { id: u32, difficulty: i32 };
    const NestCoop = struct { id: u32, enemy_level: i32 };

    tasks: []const Task = &.{},
    dungeons: []const Dungeon = &.{},
    nest_coop: []const NestCoop = &.{},
};
const authored: AuthoredContexts = if (proto.is_jp) @import("tables/enemy_level_context") else .{};

pub const EnemyLevelContext = struct {
    pub const World = struct { map_id: u32, difficulty: u32, first_area_id: u32 = 0 };
    pub const Dungeon = union(enum) { instance_id: u32, nest_coop_id: u32, home_dorm };
    pub const Task = union(enum) { none, untracked, active_id: u32 };

    world: ?World = null,
    dungeon: ?Dungeon = null,
    task: Task = .untracked,
    scanned_level: u32 = 0,
    scanned_boss_level: u32 = 0,
};

pub const EnemyLevel = struct {
    level: u32,
    source: enum { fixed, world, task, dungeon, scan, boss_scan, authored_default },
};

pub const EnemyLevelError = error{
    MissingWorldContext,
    MissingTaskContext,
    MissingDungeonContext,
    UnknownDungeon,
    UnknownNestCoopLevel,
    DungeonHasNoLevel,
    UnsupportedLevelPolicy,
};

pub fn resolveEnemyLevel(pack: *const tables.enemy_pack.Entry, context: EnemyLevelContext) EnemyLevelError!EnemyLevel {
    switch (pack.level_policy) {
        1 => {
            var group = pack.level_parameter;
            if (context.world) |world| {
                if (world.first_area_id != 0) {
                    for (pack.level_area_parameter) |entry| {
                        if (entry.key != world.first_area_id) continue;
                        group = entry.value;
                        break;
                    }
                }
            }
            return resolveWorldGroup(group, context, false);
        },
        2 => return .{ .level = pack.level_parameter, .source = .fixed },
        3 => {
            const dungeon = context.dungeon orelse return error.MissingDungeonContext;
            const difficulty = try dungeonDifficulty(dungeon);
            if (tables.world_difficulty_obj_level.get(pack.level_parameter, difficulty, 0)) |row|
                return .{ .level = row.monster_level, .source = .dungeon };
            return defaultMonsterLevel();
        },
        4 => switch (context.task) {
            .untracked => return error.MissingTaskContext,
            .none => return resolveWorldGroup(pack.level_parameter, context, false),
            .active_id => |id| {
                for (authored.tasks) |task| {
                    if (task.id != id or task.level_group == 0) continue;
                    const resolved = try resolveWorldGroup(task.level_group, context, true);
                    if (resolved.level > 0) return resolved;
                    break;
                }
                return resolveWorldGroup(pack.level_parameter, context, false);
            },
        },
        else => return error.UnsupportedLevelPolicy,
    }
}

fn dungeonDifficulty(context: EnemyLevelContext.Dungeon) EnemyLevelError!u32 {
    const difficulty = switch (context) {
        .instance_id => |id| for (authored.dungeons) |row| {
            if (row.id == id) break row.difficulty;
        } else return error.UnknownDungeon,
        .nest_coop_id => |id| for (authored.nest_coop) |row| {
            if (row.id == id) break row.enemy_level;
        } else return error.UnknownNestCoopLevel,
        .home_dorm => return error.DungeonHasNoLevel,
    };
    return std.math.cast(u32, difficulty) orelse error.DungeonHasNoLevel;
}

fn resolveWorldGroup(group: u32, context: EnemyLevelContext, from_task: bool) EnemyLevelError!EnemyLevel {
    if (context.scanned_level != 0) return .{ .level = context.scanned_level, .source = .scan };
    if (context.scanned_boss_level != 0) return .{ .level = context.scanned_boss_level, .source = .boss_scan };
    const world = context.world orelse return error.MissingWorldContext;
    if (tables.world_difficulty_obj_level.get(group, world.difficulty, world.map_id)) |row|
        return .{ .level = row.monster_level, .source = if (from_task) .task else .world };
    return defaultMonsterLevel();
}

fn defaultMonsterLevel() EnemyLevel {
    return .{ .level = @intCast(tables.game.default_monster_level), .source = .authored_default };
}

pub fn defaultForMap(map_id: u32) u32 {
    var lowest: ?u32 = null;
    for (entries) |entry| {
        if (entry.mapid != map_id) continue;
        lowest = @min(lowest orelse entry.difficult_lv, entry.difficult_lv);
    }
    return lowest orelse 1;
}

pub fn supports(map_id: u32, tier: u32) bool {
    for (entries) |entry| if (entry.mapid == map_id and entry.difficult_lv == tier) return true;
    return false;
}

pub fn sync(txn: *messaging.AnyTransaction) !void {
    if (comptime proto.is_jp) {
        var infos: std.ArrayList(proto.pb.WorldDifficultyInfo) = try .initCapacity(txn.arena, entries.len);
        for (entries) |entry| {
            if (entry.difficult_lv != defaultForMap(entry.mapid)) continue;
            infos.appendAssumeCapacity(.{ .map_id = entry.mapid, .difficulty = txn.player_store.world.difficultyForMap(entry.mapid) });
        }
        try txn.send(.SCProtoWorldDifficultyInfo, .{ .infos = infos, .send_type = 0 });
    }
}
