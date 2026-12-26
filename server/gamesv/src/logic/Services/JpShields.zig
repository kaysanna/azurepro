shields: std.ArrayList(Entry),

pub const init: JpShields = .{ .shields = .empty };

const Entry = struct {
    holder: u64,
    id: u32,
    hp: i32,
};

pub fn deinit(state: *JpShields, gpa: std.mem.Allocator) void {
    state.shields.deinit(gpa);
}

pub fn clear(state: *JpShields) void {
    state.shields.clearRetainingCapacity();
}

pub fn clearUnit(state: *JpShields, holder: u64) void {
    var index = state.shields.items.len;
    while (index != 0) {
        index -= 1;
        if (state.shields.items[index].holder == holder) _ = state.shields.swapRemove(index);
    }
}

pub fn clearMonsterGroup(state: *JpShields, group: ?logic.Uuid) void {
    var index = state.shields.items.len;
    while (index != 0) {
        index -= 1;
        const uuid = logic.Uuid.fromInt(state.shields.items[index].holder);
        if (uuid.isWorldEnemy() and (group == null or uuid.sameEnemyGroup(group.?))) {
            _ = state.shields.swapRemove(index);
        }
    }
}

fn find(state: *const JpShields, holder: u64, id: u32) ?usize {
    for (state.shields.items, 0..) |entry, index| {
        if (entry.holder == holder and entry.id == id) return index;
    }
    return null;
}

pub fn update(state: *JpShields, gpa: std.mem.Allocator, holder: u64, snapshots: []const pb.ShieldInfo) !void {
    try state.shields.ensureUnusedCapacity(gpa, snapshots.len);
    for (snapshots) |shield| {
        const id = shield.id orelse continue;
        const hp = shield.val orelse continue;
        if (id == 0 or hp < 0) continue;
        if (state.find(holder, id)) |index| {
            if (hp == 0) {
                _ = state.shields.swapRemove(index);
            } else {
                state.shields.items[index].hp = hp;
            }
        } else if (hp != 0) {
            state.shields.appendAssumeCapacity(.{ .holder = holder, .id = id, .hp = hp });
        }
    }
}

pub fn remove(state: *JpShields, holder: u64, ids: []const u32) void {
    for (ids) |id| {
        const index = state.find(holder, id) orelse continue;
        _ = state.shields.swapRemove(index);
    }
}

pub fn applyHit(
    state: *JpShields,
    arena: std.mem.Allocator,
    holder: u64,
    changes: []const pb.ShieldInfo,
) !std.ArrayList(pb.ShieldInfo) {
    var current: std.ArrayList(pb.ShieldInfo) = try .initCapacity(arena, changes.len);
    for (changes) |shield| {
        const id = shield.id orelse continue;
        const delta = shield.val orelse continue;
        const index = state.find(holder, id) orelse continue;
        const hp = @max(0, state.shields.items[index].hp +| delta);
        if (hp == 0) {
            _ = state.shields.swapRemove(index);
        } else {
            state.shields.items[index].hp = hp;
        }
        current.appendAssumeCapacity(.{ .id = id, .val = hp });
    }
    return current;
}

const JpShields = @This();
const logic = @import("../../logic.zig");
const pb = @import("proto").pb;
const std = @import("std");
