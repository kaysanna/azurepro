const Entry = struct { id: u32, joint_strike_threshold: u32 };
const list: []const Entry = if (@import("proto").is_jp) @import("tables/enemy_weakness") else &.{};

pub fn jointStrikeThreshold(enemy_id: u32) ?u32 {
    for (list) |entry| {
        if (entry.id == enemy_id) return entry.joint_strike_threshold;
    }
    return null;
}
