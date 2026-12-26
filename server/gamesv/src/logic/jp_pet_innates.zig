const std = @import("std");
const data = @import("jp_pet_innates_data.zig");

pub fn listed(config_id: u32) []const u32 {
    return if (find(config_id)) |row| row.listed else &.{};
}

pub fn default(config_id: u32) ?u32 {
    return if (find(config_id)) |row| row.default else null;
}

pub fn legal(config_id: u32, innate_id: u32) bool {
    return std.mem.indexOfScalar(u32, listed(config_id), innate_id) != null;
}

pub const Attribute = data.Attribute;

pub fn stats(innate_id: u32) []const Attribute {
    for (data.stats) |row| if (row.innate_id == innate_id) return row.attributes;
    return &.{};
}

fn find(config_id: u32) ?data.Species {
    for (data.species) |row| if (row.config_id == config_id) return row;
    return null;
}
