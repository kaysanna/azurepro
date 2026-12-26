pub const Entry = struct { id: u32, hero: u32 };
pub const list: []const Entry = if (@import("proto").is_jp) @import("tables/hero_clothing") else &.{};

pub fn belongsTo(id: u32, hero: u32) bool {
    for (list) |entry| if (entry.id == id) return entry.hero == hero;
    return false;
}
