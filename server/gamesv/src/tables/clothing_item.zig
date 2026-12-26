pub const Entry = struct { id: u32, type: u8 };
pub const list: []const Entry = if (@import("proto").is_jp) @import("tables/clothing_item") else &.{};

pub fn exists(id: u32) bool {
    for (list) |entry| if (entry.id == id) return true;
    return false;
}
