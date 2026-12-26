clothes: []u8,

pub const init: Wardrobe = .{ .clothes = &.{} };

pub const max_bytes = 16 * 1024;
pub const max_parts = 32;
pub const max_colors = 64;

pub fn deinit(self: *Wardrobe, gpa: Allocator) void {
    gpa.free(self.clothes);
    self.clothes = &.{};
}

pub fn replace(self: *Wardrobe, gpa: Allocator, bytes: []u8) void {
    gpa.free(self.clothes);
    self.clothes = bytes;
}

pub const stockings_type = 99;

pub fn valid(info: *const pb.ClothesInfo) bool {
    if (info.parts.items.len > max_parts) return false;
    if (info.clothesid) |id| if (id != 0 and !tables.clothing_item.exists(id)) return false;
    for (info.parts.items) |part| {
        if (part.colors.items.len > max_colors or part.color_formular_ids.items.len > max_colors) return false;
        if ((part.type orelse 0) == stockings_type) continue;
        const id = part.id orelse 0;
        if (id != 0 and !tables.clothing_item.exists(id)) return false;
    }
    return true;
}

const Allocator = std.mem.Allocator;
const tables = @import("../../tables.zig");
const proto = @import("proto");
const pb = proto.pb;
const std = @import("std");
const Wardrobe = @This();
