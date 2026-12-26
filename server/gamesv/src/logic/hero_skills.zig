const std = @import("std");
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const proto = @import("proto");
const pb = proto.pb;
const skill_children = @import("hero_skill_children.zig");
const outfit_skills = @import("hero_outfit_skills.zig");
const Hero = logic.PlayerStore.Hero;
const ultimate_slot: u32 = @intFromEnum(logic.big_world.ESkillSlotType.ultra_skill);

pub fn level(hero: *const Hero.Item, conf: *const tables.hero.Entry, skill_id: u32) u32 {
    for (conf.skill_system, 0..) |system_id, slot| {
        if (system_id != skill_id or slot >= hero.system_skill_levels.len) continue;
        const stored: u32 = @intFromEnum(hero.system_skill_levels[slot]);
        return if (tables.skill_level.getByIdAndLevel(skill_id, stored) != null) stored else 1;
    }
    if (comptime proto.is_jp) for (skill_children.entries) |entry| {
        if (entry.child != skill_id) continue;
        const slot = std.mem.indexOfScalar(u32, conf.skill_system, entry.parent) orelse return 1;
        if (slot >= hero.system_skill_levels.len) return 1;
        const stored: u32 = @intFromEnum(hero.system_skill_levels[slot]);
        if (tables.skill_level.getByIdAndLevel(entry.parent, stored) == null) return 1;
        return if (std.mem.indexOfScalar(u32, entry.levels, stored) != null) stored else 1;
    };
    return 1;
}

pub fn pack(arena: std.mem.Allocator, hero: *const Hero.Item, conf: *const tables.hero.Entry) !std.ArrayList(pb.UnitSkillInfo) {
    var result: std.ArrayList(pb.UnitSkillInfo) = try .initCapacity(arena, conf.skill_list.len + conf.aerial_skill_list.len + conf.passive_skill_list.len + conf.backup_skill_list.len + 1);
    for (conf.skill_list) |skill| result.appendAssumeCapacity(.{
        .skill_id = skill.value,
        .skill_slot = skill.key,
        .skill_lv = level(hero, conf, skill.value),
        .type = 0,
    });
    for (conf.aerial_skill_list) |skill| result.appendAssumeCapacity(.{
        .skill_id = skill.value,
        .skill_slot = skill.key,
        .skill_lv = level(hero, conf, skill.value),
        .type = 0,
    });
    for (conf.passive_skill_list) |id| result.appendAssumeCapacity(.{
        .skill_id = id,
        .skill_lv = level(hero, conf, id),
        .type = 0,
    });
    for (conf.backup_skill_list) |id| result.appendAssumeCapacity(.{
        .skill_id = id,
        .skill_lv = level(hero, conf, id),
        .type = 0,
    });
    result.appendAssumeCapacity(.{
        .skill_id = conf.attack_skill,
        .skill_slot = 1,
        .skill_lv = level(hero, conf, conf.attack_skill),
        .type = 0,
    });
    return result;
}

fn outfitUltimate(hero_id: u32, clothing: u32) ?*const outfit_skills.Entry {
    if (comptime proto.is_jp) for (&outfit_skills.entries) |*entry| {
        if (entry.hero == hero_id and entry.clothing == clothing and tables.hero_clothing.belongsTo(clothing, hero_id))
            return entry;
    };
    return null;
}

pub fn clothingChangesSkills(hero_id: u32, previous: u32, current: u32) bool {
    return outfitUltimate(hero_id, previous) != outfitUltimate(hero_id, current);
}

pub fn skillSlot(conf: *const tables.hero.Entry, clothing: u32, skill_id: u32) ?u32 {
    if (outfitUltimate(conf.id, clothing)) |outfit| {
        if (skill_id == outfit.variant and conf.getSkillSlot(outfit.canonical) == ultimate_slot)
            return ultimate_slot;
    }
    return conf.getSkillSlot(skill_id);
}

pub fn packForClothing(arena: std.mem.Allocator, hero: *const Hero.Item, conf: *const tables.hero.Entry, clothing: u32) !std.ArrayList(pb.UnitSkillInfo) {
    var result = try pack(arena, hero, conf);
    errdefer result.deinit(arena);
    const outfit = outfitUltimate(conf.id, clothing) orelse return result;
    for (result.items) |*row| {
        if (row.skill_id != outfit.canonical or row.skill_slot != ultimate_slot) continue;
        const base_skill = row.*;
        row.skill_id = outfit.variant;
        var unslotted = base_skill;
        unslotted.skill_slot = null;
        try result.append(arena, unslotted);
        break;
    }
    return result;
}
