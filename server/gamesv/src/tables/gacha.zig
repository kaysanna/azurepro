pub const Item = struct { type: u8, id: u32 };
pub const Entry = struct {
    id: u32,
    time_id: u32,
    ticket: u32,
    top: []const Item,
    middle: []const Item,
    common: Item,
};
pub const list: []const Entry = if (@import("proto").is_jp) @import("tables/gacha") else &.{};

pub const ticket_count = 9999;

pub fn indexOf(id: u32) ?usize {
    for (list, 0..) |entry, index| if (entry.id == id) return index;
    return null;
}

pub fn pick(items: []const Item, roll: u64) Item {
    return items[@intCast(roll % items.len)];
}

pub fn isTicket(item_id: u32) bool {
    for (list) |entry| if (entry.ticket == item_id) return true;
    return false;
}
