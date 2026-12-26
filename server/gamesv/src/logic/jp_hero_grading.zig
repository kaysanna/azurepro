const std = @import("std");
const Progress = @import("PlayerStore/WorldProgress.zig");
const hero_grade = @import("jp_hero_grade.zig");
const HeroId = @import("../tables.zig").hero.Id;

pub const Upgrade = struct {
    grade: hero_grade.Grade,
    cost: Progress.Reward,
    rewards: []const Progress.Reward,
};

pub fn next(hero_id: HeroId, current: hero_grade.Grade) ?Upgrade {
    const next_grade = current.toInt() + 1;
    for (hero_grade.entries) |entry| {
        if (entry.hero_id != @intFromEnum(hero_id) or entry.grade != next_grade) continue;
        return .{ .grade = @enumFromInt(next_grade), .cost = entry.cost.?, .rewards = entry.rewards };
    }
    return null;
}

pub fn profileDressIds(arena: std.mem.Allocator, progress: *const Progress) std.mem.Allocator.Error!std.ArrayList(u32) {
    var result: std.ArrayList(u32) = .empty;
    errdefer result.deinit(arena);
    for (progress.entries.keys(), progress.entries.values()) |key, entry| {
        const item = Progress.inventoryItem(key, entry) orelse continue;
        if (item.item_type == Progress.profile_dress_type) try result.append(arena, item.item_id);
    }
    return result;
}
