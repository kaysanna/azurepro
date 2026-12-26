pub const Style = struct {
    item: u32,
    room: u32,
    room_night: u32,
};
pub const Topic = struct {
    story: u32,
    favor: u32,
};
pub const Entry = struct {
    hero_id: u32,
    can_enter: bool,
    room: u32,
    room_night: u32,
    styles: []const Style,
    topics: []const Topic,

    pub fn roomFor(entry: *const Entry, item: u32, night: bool) u32 {
        for (entry.styles) |style| {
            if (style.item == item) return if (night) style.room_night else style.room;
        }
        return if (night) entry.room_night else entry.room;
    }
};
pub const list: []const Entry = if (@import("proto").is_jp) @import("tables/home_dorm_scene") else &.{};

pub fn indexOf(hero_id: u32) ?usize {
    for (list, 0..) |entry, index| if (entry.hero_id == hero_id) return index;
    return null;
}
