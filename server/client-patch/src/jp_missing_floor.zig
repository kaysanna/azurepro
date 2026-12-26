const std = @import("std");
const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_EnableHook(*anyopaque) callconv(.winapi) i32;

const CanCreate = *const fn (*anyopaque, ?*anyopaque, *anyopaque, *i32, ?*const anyopaque) callconv(.winapi) bool;

const can_create_rva = 0x6ba9f50;
const spawner_offset = 0x60;
const missing_floor_spawner = 8000023;
const blocked_by_condition = 3;

var original: ?*anyopaque = null;
var reported = false;

fn canCreate(this: *anyopaque, item: ?*anyopaque, bounds: *anyopaque, reason: *i32, method: ?*const anyopaque) callconv(.winapi) bool {
    if (item) |object| {
        const spawner: *align(1) const i32 = @ptrFromInt(@intFromPtr(object) + spawner_offset);
        if (spawner.* == missing_floor_spawner) {
            if (!reported) std.log.info("Skipping the room floor object this client has no model for", .{});
            reported = true;
            reason.* = blocked_by_condition;
            return false;
        }
    }
    return @as(CanCreate, @ptrCast(original.?))(this, item, bounds, reason, method);
}

pub fn install(base: usize) !void {
    const target: *anyopaque = @ptrFromInt(base + can_create_rva);
    const prefix = "\x48\x89\x5c\x24\x18\x48\x89\x7c\x24\x20\x55\x41\x56\x41\x57\x48\x8d\x6c\x24\xc1\x48\x81\xec\xc0\x00\x00\x00";
    if (!std.mem.eql(u8, @as([*]const u8, @ptrCast(target))[0..prefix.len], prefix)) return error.UnsupportedRoomObjectCheck;
    if (MH_CreateHook(target, &canCreate, &original) != 0) return error.RoomObjectHookFailed;
    errdefer _ = MH_RemoveHook(target);
    if (MH_EnableHook(target) != 0) return error.RoomObjectHookFailed;
}
