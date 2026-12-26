const Entry = struct { enemy_id: u32, phase_weights: []const u32 };
const list: []const Entry = if (@import("proto").is_jp) @import("tables/enemy_hp_phases") else &.{};

pub fn weights(enemy_id: u32) []const u32 {
    for (list) |entry| {
        if (entry.enemy_id == enemy_id) return entry.phase_weights;
    }
    return &.{};
}
