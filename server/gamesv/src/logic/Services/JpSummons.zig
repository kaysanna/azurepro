entries: std.AutoHashMapUnmanaged(u64, Entry),
retired: std.ArrayList(u64) = .empty,
next_retired: usize = 0,
next_server_id: u24,

pub const init: JpSummons = .{
    .entries = .empty,
    .next_server_id = first_server_id,
};

const first_server_id: u24 = 0x800000;
const retired_limit = 4096;
const summon_type: logic.Uuid.ObjectType = .fromFightObjType(if (proto.is_jp)
    .FightObjType_FOSummoner
else
    .FO_Summoner);

const Entry = struct {
    guid: u64,
    source: u64,
    config_id: u32,
    kind: pb.SummonType,
    monster: ?Monster,
};

const Monster = struct {
    hp: logic.big_world.Hp,
    maximum: u32,
    hits: @import("JpEnemyPhases.zig").DamageHistory = .{},
    send_death: bool = false,
};

pub fn deinit(summons: *JpSummons, gpa: std.mem.Allocator) void {
    summons.entries.deinit(gpa);
    summons.retired.deinit(gpa);
}

pub fn clear(summons: *JpSummons) void {
    summons.entries.clearRetainingCapacity();
    summons.retired.clearRetainingCapacity();
    summons.next_retired = 0;
}

pub fn contains(summons: *const JpSummons, guid: u64) bool {
    return summons.findIndex(guid) != null;
}

pub fn isActive(summons: *const JpSummons, guid: u64) bool {
    const index = summons.findIndex(guid) orelse return false;
    const entry = summons.entries.get(index).?;
    return if (entry.monster) |monster| monster.hp != .dead else true;
}

pub fn remove(summons: *JpSummons, guid: u64) bool {
    const index = summons.findIndex(guid) orelse return false;
    if (summons.retired.items.len < retired_limit) {
        summons.retired.appendAssumeCapacity(index);
    } else {
        summons.retired.items[summons.next_retired] = index;
        summons.next_retired = (summons.next_retired + 1) % retired_limit;
    }
    return summons.entries.remove(index);
}

fn findIndex(summons: *const JpSummons, guid: u64) ?u64 {
    var it = summons.entries.iterator();
    while (it.next()) |entry| {
        if (entry.value_ptr.guid == guid) return entry.key_ptr.*;
    }
    return null;
}

pub fn register(
    summons: *JpSummons,
    gpa: std.mem.Allocator,
    player_id: u32,
    battle_index: u64,
    source: u64,
    info: *const pb.SummonInfo,
    monster_hp: ?u32,
) std.mem.Allocator.Error!?u64 {
    const kind = info.summon_type orelse return null;
    const config_id = info.config_id orelse return null;
    const requested_guid = info.unit_id orelse 0;
    if (kind == .independent) {
        const uuid = logic.Uuid.fromInt(requested_guid);
        if (uuid.player_id != player_id or uuid.object_type != summon_type or
            uuid.config_id == 0 or uuid.config_id >= 0x7fffff) return null;
    } else if (requested_guid != 0) return null;

    if (summons.entries.get(battle_index)) |current| {
        return if (current.source == source and current.kind == kind and current.config_id == config_id and
            (kind != .independent or current.guid == requested_guid)) current.guid else null;
    }
    if (std.mem.indexOfScalar(u64, summons.retired.items, battle_index) != null) return null;

    const guid = if (kind == .independent) predicted: {
        if (summons.contains(requested_guid)) return null;
        break :predicted requested_guid;
    } else summons.allocateGuid(player_id) orelse return null;
    try summons.retired.ensureTotalCapacityPrecise(gpa, retired_limit);
    try summons.entries.put(gpa, battle_index, .{
        .guid = guid,
        .source = source,
        .kind = kind,
        .config_id = config_id,
        .monster = if (kind == .monster) if (monster_hp) |hp| .{ .hp = @enumFromInt(hp), .maximum = hp } else null else null,
    });
    return guid;
}

pub const MonsterSource = struct { unit: u32, maximum: u32 };

pub fn initialMonsterHp(source: MonsterSource, info: *const pb.SummonInfo) ?u32 {
    if (comptime !proto.is_jp) return null;
    if (info.summon_type != .monster) return null;
    const skill = info.skill_id orelse return null;
    const config_id = info.config_id orelse return null;
    const level = @max(1, info.lv orelse 0);
    if (level >= 1000) return null;
    const entries = @import("JpMonsterSummonsData.zig").entries;
    for (entries) |entry| {
        if (entry.source_unit != source.unit or entry.skill != skill or entry.monster != config_id) continue;
        const enemy = tables.enemy.getById(config_id) orelse return null;
        const modifier = tables.unit_property.getById(enemy.property_id) orelse return null;
        const pack_template = if (tables.enemy_pack.getById(config_id)) |pack| pack.template_id else 0;
        const template = if (pack_template != 0) pack_template else enemy.enemy_type;
        const growth_id = (@as(u64, template) + 3000) * 1000 + level;
        if (growth_id > std.math.maxInt(u32) or tables.template_value.getById(@intCast(growth_id)) == null or
            tables.template_value.getById(modifier.base_attribute_id) == null) return null;

        const scale = 1 << 16;
        const ratio = (@as(u64, entry.hp_per_mille) * scale + 500) / 1000;
        const source_float: f32 = @floatFromInt(source.maximum);
        const source_fixed: u64 = @intFromFloat(source_float * scale);
        const inherited = (@as(u128, source_fixed) * ratio) >> 16;
        const hp = @as(f32, @floatFromInt(inherited)) / scale;
        if (!(hp >= 1 and hp < 0x1p31)) return null;
        return @intFromFloat(hp);
    }
    return null;
}

pub fn applyMonsterHit(summons: *JpSummons, guid: u64, hurt: pb.HurtInfo) ?pb.HurtInfo {
    if (hurt.hp_change == null and hurt.dmg_inc_id == null) return null;
    const index = summons.findIndex(guid) orelse return null;
    const entry = summons.entries.getPtr(index).?;
    if (entry.monster == null) return null;
    const monster = &entry.monster.?;
    var applied = hurt;
    if (monster.hp != .dead and monster.hits.accept(hurt.dmg_inc_id)) {
        if (hurt.hp_change) |delta| {
            const previous = monster.hp.toInt();
            monster.hp.change(delta);
            monster.hp = @enumFromInt(@min(monster.hp.toInt(), monster.maximum));
            applied.hp_change = @intCast(@as(i64, monster.hp.toInt()) - previous);
            if (monster.hp == .dead) monster.send_death = true;
        }
    } else {
        applied.hp_change = 0;
        applied.shield_chg = .empty;
    }
    applied.cur_hp = monster.hp.toInt();
    applied.from_hp = null;
    return applied;
}

pub fn takeMonsterDeaths(summons: *JpSummons, arena: std.mem.Allocator) std.mem.Allocator.Error!pb.SCObjBattleInfoSync {
    var infos: std.ArrayList(pb.ObjBattleInfo) = .empty;
    var it = summons.entries.valueIterator();
    while (it.next()) |entry| {
        if (entry.monster) |*monster| {
            if (!monster.send_death) continue;
            try infos.append(arena, .{
                .uuid = entry.guid,
                .hp = 0,
                .alive_state = logic.big_world.Hp.AliveState.dead.toAliveStateType(),
            });
        }
    }
    if (infos.items.len != 0) {
        it = summons.entries.valueIterator();
        while (it.next()) |entry| if (entry.monster) |*monster| {
            monster.send_death = false;
        };
    }
    return .{ .infos = infos };
}

fn allocateGuid(summons: *JpSummons, player_id: u32) ?u64 {
    const first = summons.next_server_id;
    while (true) {
        const index = summons.next_server_id;
        summons.next_server_id = if (index == std.math.maxInt(u24)) first_server_id else index + 1;
        const uuid: logic.Uuid = .{ .player_id = player_id, .object_type = summon_type, .config_id = index };
        if (summons.findIndex(uuid.toInt()) == null) return uuid.toInt();
        if (summons.next_server_id == first) return null;
    }
}

const JpSummons = @This();
const logic = @import("../../logic.zig");
const tables = @import("../../tables.zig");
const proto = @import("proto");
const pb = proto.pb;
const std = @import("std");
