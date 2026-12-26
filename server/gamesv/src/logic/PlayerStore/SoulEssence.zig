pub const ItemMap = std.array_hash_map.Auto(u32, Item);

item_map: ItemMap,

pub const init: SoulEssenceData = .{
    .item_map = .empty,
};

pub fn deinit(self: *SoulEssenceData, gpa: std.mem.Allocator) void {
    self.item_map.deinit(gpa);
}

pub fn create(self: *SoulEssenceData, gpa: std.mem.Allocator, config_id: u32) !u32 {
    if (config_id == 0 or config_id > std.math.maxInt(u16) or tables.soulessence.getById(config_id) == null) return error.InvalidConfig;
    for (0..@as(usize, std.math.maxInt(u16)) + 1) |serial| {
        const guid: u32 = @bitCast(tables.soulessence.Guid{ .config_id = @intCast(config_id), .serial = @intCast(serial) });
        if (self.item_map.contains(guid)) continue;
        try self.item_map.put(gpa, guid, .init);
        return guid;
    }
    return error.InventoryFull;
}

pub const Item = struct {
    hero_id: u64,
    lv: u32,
    exp: u32,
    stars: Stars,
    rank: Rank,

    pub const init: Item = .{
        .hero_id = 0,
        .lv = 1,
        .exp = 0,
        .stars = .min,
        .rank = .min,
    };

    pub fn initMax(id: u32) Item {
        const max_rank = tables.soulessence_rank.getMaxRank(id).?;

        return .{
            .hero_id = 0,
            .lv = tables.soulessence_rank.getByIdAndRank(id, max_rank).?.rank_level_limit,
            .exp = 0,
            .stars = @enumFromInt(
                tables.skill_level.getMaxLevel(
                    tables.soulessence.getById(id).?.reishi_skill,
                ),
            ),
            .rank = @enumFromInt(max_rank),
        };
    }
};

pub const Stars = enum(u8) {
    min = 1,
    max = blk: {
        @setEvalBranchQuota(2_000_000);

        var stars: u32 = 1;

        for (tables.soulessence.list) |entry| {
            const level = tables.skill_level.getMaxLevel(entry.reishi_skill);

            if (level > stars) {
                stars = level;
            }
        }

        break :blk stars;
    },
    _,
};

pub const Rank = tables.soulessence_rank.Rank;

const tables = @import("../../tables.zig");

const std = @import("std");

const SoulEssenceData = @This();
