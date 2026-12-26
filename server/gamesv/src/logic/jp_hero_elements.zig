const std = @import("std");
const pb = @import("proto").pb;
const logic = @import("../logic.zig");
const grades = @import("jp_hero_grade.zig");
const HeroId = logic.PlayerStore.Hero.ID;

pub fn elementSync(arena: std.mem.Allocator, guid: u64, id: HeroId, previous: ?grades.Grade, next: grades.Grade, refresh: bool) !?pb.SCElementSync {
    const config_id = @intFromEnum(id);
    const old = if (previous) |grade| grades.elementsForGrade(config_id, grade) else &.{};
    const new = grades.elementsForGrade(config_id, next);
    var sync: pb.SCElementSync = .{ .reason = .ElementSyncReason_ESRHeroGrade };
    try sync.del_elements.ensureUnusedCapacity(arena, old.len);
    try sync.add_elements.ensureUnusedCapacity(arena, new.len);
    for (old) |effect| {
        if (!refresh and std.mem.findScalar(u32, new, effect) != null) continue;
        sync.del_elements.appendAssumeCapacity(.{
            .element_guid = elementGuid(config_id, effect),
            .executor_id = guid,
        });
    }
    for (new) |effect| {
        if (!refresh and std.mem.findScalar(u32, old, effect) != null) continue;
        sync.add_elements.appendAssumeCapacity(.{
            .element_guid = elementGuid(config_id, effect),
            .element_conf_id = effect,
            .attacker_id = guid,
            .executor_id = guid,
            .source_id = guid,
            .creator_id = guid,
            .number_layers = 1,
            .verify_source_type = .SkillVerifyType_SkillVerifyTypeHeroGrade,
        });
    }
    if (sync.add_elements.items.len == 0 and sync.del_elements.items.len == 0) return null;
    return sync;
}

fn elementGuid(hero_config_id: u32, element_config_id: u32) u64 {
    return (@as(u64, 1) << 63) | (@as(u64, hero_config_id) << 32) | element_config_id;
}
