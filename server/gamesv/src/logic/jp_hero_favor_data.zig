pub const experience = [_]u32{ 1000, 2000, 3000, 4500, 6000, 7500, 9000, 10500, 12500, 16000, 0 };
pub const heroes = [_]u32{ 101003, 101007, 101008, 101010, 101012, 101013, 101014, 102001, 103002, 104001, 107001, 107002, 107003, 108001, 108002, 108003, 108005, 109001, 109002, 111001, 112001, 112002, 199003, 199008 };
pub const Attribute = struct { level: u8, id: u32, value: i64 };
pub const attributes = [_]Attribute{
    .{ .level = 1, .id = 2001, .value = 6 },
    .{ .level = 3, .id = 2005, .value = 55 },
    .{ .level = 5, .id = 2001, .value = 6 },
    .{ .level = 7, .id = 2005, .value = 55 },
    .{ .level = 9, .id = 2001, .value = 6 },
};
pub const Reward = struct { hero: u32 = 0, level: u8, item_type: u32, item_id: u32, count: u32 };
pub const rewards = [_]Reward{
    .{ .level = 2, .item_type = 10, .item_id = 2, .count = 20000 },
    .{ .level = 4, .item_type = 3, .item_id = 400002, .count = 5 },
    .{ .level = 6, .item_type = 10, .item_id = 2, .count = 60000 },
    .{ .level = 8, .item_type = 3, .item_id = 400003, .count = 5 },
    .{ .hero = 107003, .level = 10, .item_type = 3, .item_id = 112001, .count = 1 },
    .{ .hero = 111001, .level = 10, .item_type = 3, .item_id = 112003, .count = 1 },
    .{ .hero = 104001, .level = 10, .item_type = 3, .item_id = 112004, .count = 1 },
    .{ .hero = 108002, .level = 10, .item_type = 3, .item_id = 112005, .count = 1 },
    .{ .hero = 199003, .level = 10, .item_type = 3, .item_id = 112006, .count = 1 },
    .{ .hero = 108001, .level = 10, .item_type = 3, .item_id = 112007, .count = 1 },
    .{ .hero = 107001, .level = 10, .item_type = 3, .item_id = 112008, .count = 1 },
    .{ .hero = 101003, .level = 10, .item_type = 3, .item_id = 112009, .count = 1 },
    .{ .hero = 102001, .level = 10, .item_type = 3, .item_id = 112010, .count = 1 },
    .{ .hero = 108003, .level = 10, .item_type = 3, .item_id = 112011, .count = 1 },
    .{ .hero = 101007, .level = 10, .item_type = 3, .item_id = 112012, .count = 1 },
    .{ .hero = 112002, .level = 10, .item_type = 3, .item_id = 112013, .count = 1 },
    .{ .hero = 103002, .level = 10, .item_type = 3, .item_id = 112014, .count = 1 },
    .{ .hero = 112001, .level = 10, .item_type = 3, .item_id = 112015, .count = 1 },
    .{ .hero = 107002, .level = 10, .item_type = 3, .item_id = 112016, .count = 1 },
    .{ .hero = 109001, .level = 10, .item_type = 3, .item_id = 112017, .count = 1 },
    .{ .hero = 108005, .level = 10, .item_type = 3, .item_id = 112018, .count = 1 },
    .{ .hero = 101010, .level = 10, .item_type = 3, .item_id = 112019, .count = 1 },
    .{ .hero = 109002, .level = 10, .item_type = 3, .item_id = 112021, .count = 1 },
    .{ .hero = 101014, .level = 10, .item_type = 3, .item_id = 112022, .count = 1 },
    .{ .hero = 199008, .level = 10, .item_type = 3, .item_id = 112023, .count = 1 },
    .{ .hero = 101008, .level = 10, .item_type = 3, .item_id = 112024, .count = 1 },
    .{ .hero = 101012, .level = 10, .item_type = 3, .item_id = 112025, .count = 1 },
    .{ .hero = 101013, .level = 10, .item_type = 3, .item_id = 112026, .count = 1 },
};
pub const daily_gift_limit = 10;
pub const Gift = struct { id: u32, value: u32, favorite_value: u32, favorite_heroes: []const u32 };
pub const gifts = [_]Gift{
    .{ .id = 110001, .value = 80, .favorite_value = 120, .favorite_heroes = &.{ 101008, 107001, 107002, 108003, 112001, 112002, 101014, 101012 } },
    .{ .id = 110002, .value = 80, .favorite_value = 120, .favorite_heroes = &.{ 101007, 108001, 108005, 109002, 111001 } },
    .{ .id = 110003, .value = 80, .favorite_value = 120, .favorite_heroes = &.{ 101010, 102001, 104001, 108002, 109001 } },
    .{ .id = 110004, .value = 80, .favorite_value = 120, .favorite_heroes = &.{ 101003, 103002, 107003, 199003, 199008, 101013 } },
    .{ .id = 110005, .value = 160, .favorite_value = 240, .favorite_heroes = &.{ 101003, 107001, 107002, 109001, 112002, 101013 } },
    .{ .id = 110006, .value = 160, .favorite_value = 240, .favorite_heroes = &.{ 101007, 107003, 108001, 108003, 112001 } },
    .{ .id = 110007, .value = 160, .favorite_value = 240, .favorite_heroes = &.{ 101008, 104001, 108005, 199008 } },
    .{ .id = 110008, .value = 160, .favorite_value = 240, .favorite_heroes = &.{ 101010, 102001, 103002, 108002, 109002, 111001, 199003, 101014, 101012 } },
    .{ .id = 110009, .value = 240, .favorite_value = 360, .favorite_heroes = &.{ 102001, 103002, 107001, 107002, 107003, 108002, 108005, 109001, 109002, 199003, 101014 } },
    .{ .id = 110010, .value = 240, .favorite_value = 360, .favorite_heroes = &.{ 101003, 101007, 101008, 101010, 104001, 108001, 108003, 111001, 112001, 112002, 199008, 101013, 101012 } },
    .{ .id = 110011, .value = 160, .favorite_value = 240, .favorite_heroes = &.{} },
};
