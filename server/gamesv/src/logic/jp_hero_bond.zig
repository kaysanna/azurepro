const std = @import("std");
const data = @import("jp_hero_favor_data.zig");
const favor = @import("jp_hero_favor.zig");
const dorms = @import("../tables.zig").home_dorm_scene;
const Progress = @import("PlayerStore/WorldProgress.zig");

pub const daily_limit: u32 = data.daily_gift_limit;
pub const gift_type: u32 = 3;
pub const gift_stock: u32 = 999;

pub const Gift = data.Gift;
pub const gifts = &data.gifts;

pub fn gift(id: u32) ?*const Gift {
    for (&data.gifts) |*item| if (item.id == id) return item;
    return null;
}

pub fn giftValue(item: *const Gift, hero_id: u32) u32 {
    return if (std.mem.indexOfScalar(u32, item.favorite_heroes, hero_id) != null) item.favorite_value else item.value;
}

pub fn add(state: favor.State, amount: u32) favor.State {
    var next = state;
    var exp = @as(u64, state.exp) + amount;
    while (next.level < favor.max_level) {
        const needed = data.experience[next.level];
        if (exp < needed) {
            next.exp = @intCast(exp);
            return next;
        }
        exp -= needed;
        next.level += 1;
    }
    next.exp = 0;
    return next;
}

pub const LevelMask = u16;

pub fn rewardLevels(hero_id: u32) LevelMask {
    var mask: LevelMask = 0;
    for (data.rewards) |reward| {
        if (reward.hero == 0 or reward.hero == hero_id) mask |= bit(reward.level);
    }
    return mask;
}

pub fn pending(progress: *const Progress, hero_id: u32, level: u8) LevelMask {
    if (!favor.supports(hero_id)) return 0;
    const reached = (@as(LevelMask, 1) << @intCast(@min(level, favor.max_level) + 1)) - 1;
    return rewardLevels(hero_id) & reached & ~progress.heroFavorClaimed(hero_id);
}

pub fn collect(arena: std.mem.Allocator, hero_id: u32, levels: LevelMask) std.mem.Allocator.Error![]Progress.Reward {
    var list: std.ArrayList(Progress.Reward) = .empty;
    for (data.rewards) |reward| {
        if ((reward.hero != 0 and reward.hero != hero_id) or levels & bit(reward.level) == 0) continue;
        try list.append(arena, .{ .item_type = reward.item_type, .item_id = reward.item_id, .count = reward.count });
    }
    return list.items;
}

fn bit(level: u8) LevelMask {
    return @as(LevelMask, 1) << @intCast(level);
}

pub fn day(seconds: i64) u32 {
    return @intCast(@import("jp_pet_favor.zig").resetDay(@intCast(@max(seconds, 0))));
}

pub fn topic(hero_id: u32, today: u32) ?dorms.Topic {
    const index = dorms.indexOf(hero_id) orelse return null;
    const topics = dorms.list[index].topics;
    if (topics.len == 0) return null;
    return topics[(today +% hero_id) % topics.len];
}
