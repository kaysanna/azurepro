const proto = @import("proto");
const Reward = @import("PlayerStore/WorldProgress.zig").Reward;

pub const Grade = enum(u8) {
    zero = 0,
    one,
    two,
    three,
    four,
    five,
    six,

    pub fn toInt(self: Grade) u8 {
        return @intFromEnum(self);
    }
};

const Entry = struct {
    hero_id: u32,
    grade: u8,
    attributes: []const struct { key: u32, value: i32 } = &.{},
    elements: []const u32 = &.{},
    cost: ?Reward = null,
    rewards: []const Reward = &.{},
};

pub const entries: []const Entry = if (proto.is_jp) @import("tables/hero_grade") else &.{};

pub fn elementsForGrade(hero_id: u32, grade: Grade) []const u32 {
    for (entries) |entry| {
        if (entry.hero_id == hero_id and entry.grade == grade.toInt()) return entry.elements;
    }
    return &.{};
}

pub fn maximum(hero_id: u32) Grade {
    var result: u8 = 0;
    for (entries) |entry| {
        if (entry.hero_id == hero_id) result = @max(result, entry.grade);
    }
    return @enumFromInt(result);
}

pub fn parse(hero_id: u32, value: u32) ?Grade {
    if (value == 0) return .zero;
    for (entries) |entry| {
        if (entry.hero_id == hero_id and entry.grade == value) return @enumFromInt(entry.grade);
    }
    return null;
}
