const Reward = @import("PlayerStore/WorldProgress.zig").Reward;

pub const first_level: u32 = rows[0].level;
pub const max_clear_seconds: u32 = 600;
pub const diamond_id: u32 = 1;
pub const abyss_coin_id: u32 = 417;
pub const profile_dress_id: u32 = 10222;

pub const Row = struct {
    level: u32,
    star_requirement: u32,
    pass_rewards: []const Reward,
    star_rewards: []const Reward,
};

pub const rows = @import("jp_endgame_catalog.zig").rows;

pub fn row(level: u32) ?*const Row {
    if (level < first_level or level >= first_level + rows.len) return null;
    return &rows[level - first_level];
}

pub fn isPast(level: u32) bool {
    return switch (level) {
        101001...101007, 101101...101107 => true,
        else => false,
    };
}

pub fn stars(seconds: u32) u32 {
    return 1 + @as(u32, @intFromBool(seconds <= 360)) + @as(u32, @intFromBool(seconds <= 240));
}
