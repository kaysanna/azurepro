const std = @import("std");
const data = @import("jp_hero_talent_data.zig");
const hero = @import("../tables/hero.zig");

pub const Row = data.Row;
pub const Attribute = data.Attribute;
pub const Rune = data.Rune;
pub const slot_count = 5;
pub const system_skill_count = 4;
pub const max_rank = 12;
pub const RuneMask = std.meta.Int(.unsigned, slot_count);
pub const all_runes: RuneMask = std.math.maxInt(RuneMask);

pub fn get(hero_id: u32, rank: u32) ?Row {
    if (rank == 0 or rank > max_rank) return null;
    if (std.enums.fromInt(hero.Id, hero_id) == null) return null;
    for (0..data.ranks.len / max_rank) |index| {
        const first = index * max_rank;
        if (data.ranks[first].hero_id == hero_id) return data.ranks[first + rank - 1];
    }
    return null;
}

pub fn max(hero_id: u32) ?Row {
    return get(hero_id, max_rank);
}

pub fn rune(id: u32) ?Rune {
    if (id == 0 or id > data.runes.len) return null;
    return data.runes[id - 1];
}

pub fn selectRunes(row: Row, mask: RuneMask, buffer: *[slot_count]u32) []const u32 {
    var result: std.ArrayList(u32) = .initBuffer(buffer);
    for (row.runes, 0..) |id, slot| {
        if ((mask & (@as(RuneMask, 1) << @intCast(slot))) != 0) result.appendAssumeCapacity(id);
    }
    return result.items;
}

pub const Bonuses = struct {
    attack: u32 = 0,
    defense: u32 = 0,
    hp: u32 = 0,
    mastery: u32 = 0,
    skill_levels: [system_skill_count]u32 = @splat(0),

    fn appendAttrs(result: *Bonuses, attrs: []const Attribute) void {
        for (attrs) |attr| {
            const value = switch (attr.key) {
                1 => &result.attack,
                3 => &result.defense,
                5 => &result.hp,
                229 => &result.mastery,
                else => unreachable,
            };
            value.* += attr.value;
        }
    }

    fn appendRune(result: *Bonuses, id: u32) void {
        const row = rune(id) orelse return;
        result.appendAttrs(row.attributes);
        if (row.skill) |skill| result.skill_levels[skill.system_slot] += skill.level_add;
    }
};

pub fn bonuses(hero_id: u32, rank: u32, current_runes: []const u32) Bonuses {
    var result: Bonuses = .{};
    const current = get(hero_id, rank) orelse return result;
    for (1..current.rank) |completed| {
        const row = get(hero_id, @intCast(completed)).?;
        result.appendAttrs(row.attributes);
        for (row.runes) |rune_id| result.appendRune(rune_id);
    }
    for (current_runes) |rune_id| result.appendRune(rune_id);
    return result;
}
