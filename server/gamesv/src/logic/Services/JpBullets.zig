const JpBullets = @This();
const std = @import("std");
const logic = @import("../../logic.zig");

const Entry = struct {
    source: u64,
    config_id: u32,
    arrival: u64,
};

const bullet_type: logic.Uuid.ObjectType = @enumFromInt(16);
const max_entries = 4096;

entries: std.AutoHashMapUnmanaged(u64, Entry) = .empty,
arrival: u64 = 0,

pub fn deinit(bullets: *JpBullets, gpa: std.mem.Allocator) void {
    bullets.entries.deinit(gpa);
}

pub fn clear(bullets: *JpBullets) void {
    bullets.entries.clearRetainingCapacity();
    bullets.arrival = 0;
}

pub fn register(
    bullets: *JpBullets,
    gpa: std.mem.Allocator,
    player_id: u32,
    source: u64,
    guid: u64,
    config_id: u32,
) std.mem.Allocator.Error!bool {
    const uuid = logic.Uuid.fromInt(guid);
    if (uuid.player_id != player_id or uuid.object_type != bullet_type or config_id == 0) return false;
    if (bullets.entries.get(guid)) |existing| {
        return existing.source == source and existing.config_id == config_id;
    }

    if (bullets.entries.count() == max_entries) bullets.evictOldest();
    try bullets.entries.put(gpa, guid, .{
        .source = source,
        .config_id = config_id,
        .arrival = bullets.arrival,
    });
    bullets.arrival += 1;
    return true;
}

pub fn remove(bullets: *JpBullets, source: u64, guid: u64) bool {
    const entry = bullets.entries.get(guid) orelse return false;
    return source == entry.source and bullets.entries.remove(guid);
}

fn evictOldest(bullets: *JpBullets) void {
    var entries = bullets.entries.iterator();
    var oldest = entries.next().?;
    while (entries.next()) |entry| {
        if (entry.value_ptr.arrival < oldest.value_ptr.arrival) oldest = entry;
    }
    _ = bullets.entries.remove(oldest.key_ptr.*);
}
