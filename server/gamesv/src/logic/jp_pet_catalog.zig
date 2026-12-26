const std = @import("std");
const data = @import("jp_pet_catalog_data.zig");
const PlayerStore = @import("PlayerStore.zig");
const tables = @import("../tables.zig");
const big_world = @import("big_world.zig");

pub const rows = data.catalogs;
pub const max_level: u8 = 10;
pub const task_group_count = 3;

pub const Owned = struct {
    count: u32 = 0,
    level: u8 = 0,
    all_potential: u8 = 0,
    bond: u8 = 0,
};

pub const Task = struct { id: u16, count: u8, complete: bool };
pub const Progress = struct {
    level: u8,
    exp: u16,
    tasks: [task_group_count]Task,
};

pub fn indexOf(config_id: u32) ?usize {
    var low: usize = 0;
    var high = rows.len;
    while (low < high) {
        const index = low + (high - low) / 2;
        const value = rows[index].pet_id;
        if (value == config_id) return index;
        if (value < config_id) low = index + 1 else high = index;
    }
    return null;
}

pub fn owned(player: *const PlayerStore) [rows.len]Owned {
    var result: [rows.len]Owned = @splat(.{});
    for (player.pet.item_map.keys(), player.pet.item_map.values()) |id, pet| {
        const index = indexOf(id.config_id) orelse continue;
        const stats = &result[index];
        const guid: u64 = @bitCast(id);
        stats.count += 1;
        stats.level = @max(stats.level, @as(u8, @intFromEnum(pet.lv)));
        stats.all_potential = @max(stats.all_potential, player.world_progress.minimumPetPotential(guid));
        stats.bond = @max(stats.bond, player.world_progress.petFavor(guid).level);
    }
    return result;
}

pub fn progress(entry: data.Catalog, measures: Owned) Progress {
    var attained: Progress = .{ .level = 1, .exp = 0, .tasks = undefined };
    for (entry.groups, &attained.tasks) |group, *task| {
        const value = switch (group.condition) {
            13051 => measures.level,
            13052 => measures.all_potential,
            13127 => measures.bond,
            else => 0,
        };
        for (group.steps) |step| {
            const task_id, const required, const awarded = step;
            task.* = .{ .id = task_id, .count = @min(required, value), .complete = value >= required };
            if (!task.complete) break;
            attained.exp += awarded;
        }
    }
    for (entry.levels[0 .. max_level - 1]) |level| {
        if (attained.exp < level.exp) return attained;
        attained.exp -= level.exp;
        attained.level += 1;
    }
    attained.exp = 0;
    return attained;
}

pub fn appendCombatAttributes(player: *const PlayerStore, config_id: u32, out: *big_world.Attributes) void {
    const pet = tables.pet.getById(config_id) orelse return;
    const element = if (pet.element.len > 0) pet.element[0] else 0;
    for (rows, owned(player)) |entry, measures| {
        if (measures.count == 0 or (entry.pet_id != config_id and entry.element != element)) continue;
        const attained = progress(entry, measures);
        for (entry.levels[0..attained.level]) |level| {
            if (entry.pet_id == config_id) addEffects(out, level.buffs[0]);
            if (entry.element == element) addEffects(out, level.buffs[1]);
        }
    }
}

fn addEffects(out: *big_world.Attributes, effects: []const data.Effect) void {
    for (effects) |effect| {
        const attr_id, const value = effect;
        const key = std.enums.fromInt(big_world.EBattlePropertyType, attr_id) orelse continue;
        out.put(key, (out.get(key) orelse 0) + value);
    }
}
