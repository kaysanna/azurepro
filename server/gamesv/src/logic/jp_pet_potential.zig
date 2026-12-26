const source = @import("jp_pet_combat_data.zig");

pub const Dimensions = [source.training.len]u32;
pub const max_level: u8 = 9;
pub const definitions = source.training;

pub fn byFruit(item_id: u32) ?source.Training {
    for (definitions) |entry| if (entry.fruit_id == item_id) return entry;
    return null;
}

pub fn nextLevel(current: u8, count: u32) ?u8 {
    if (count == 0 or current == 0 or current > max_level or count > max_level - current) return null;
    return current + @as(u8, @intCast(count));
}
