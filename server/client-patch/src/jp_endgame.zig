const std = @import("std");
const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_QueueEnableHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_ApplyQueued() callconv(.winapi) i32;
const Check = *const fn (usize, usize) callconv(.winapi) bool;
const CheckFloor = *const fn (usize, i32, usize) callconv(.winapi) bool;
var original: ?*anyopaque = null;
var original_floor: ?*anyopaque = null;
var module_base: usize = 0;
var shortcut_down = false;
extern "user32" fn GetAsyncKeyState(i32) callconv(.winapi) i16;
extern "user32" fn GetForegroundWindow() callconv(.winapi) ?*anyopaque;
extern "user32" fn GetWindowThreadProcessId(?*anyopaque, *u32) callconv(.winapi) u32;
extern "kernel32" fn GetCurrentProcessId() callconv(.winapi) u32;

pub fn onMainThread() void {
    if (module_base == 0) return;
    var foreground_pid: u32 = 0;
    _ = GetWindowThreadProcessId(GetForegroundWindow(), &foreground_pid);
    if (foreground_pid != GetCurrentProcessId()) {
        shortcut_down = false;
        return;
    }
    const sample = GetAsyncKeyState(0x79);
    const down = sample < 0;
    defer shortcut_down = down;
    if (shortcut_down or (!down and sample & 1 == 0)) return;
    const manager: *const fn (?*anyopaque) callconv(.c) ?*anyopaque = @ptrFromInt(module_base + 0x6b29b90);
    const jump_manager = manager(null) orelse return;
    const jump: *const fn (*anyopaque, i32, ?*anyopaque, ?*anyopaque) callconv(.c) bool = @ptrFromInt(module_base + 0x5e0de60);
    _ = jump(jump_manager, 9024, null, null);
}

const first_floor = 2000001;
const last_floor = 2000021;

fn opensLevel(prerequisite: i32) bool {
    return prerequisite == 10007 or prerequisite == 20007 or
        (prerequisite >= first_floor and prerequisite < last_floor);
}

fn check(this: usize, method: usize) callconv(.winapi) bool {
    const prerequisite: *align(1) const i32 = @ptrFromInt(this + 0x38);
    if (opensLevel(prerequisite.*)) return true;
    const native: Check = @ptrCast(original.?);
    return native(this, method);
}

fn checkFloor(this: usize, level_id: i32, method: usize) callconv(.winapi) bool {
    if (level_id >= first_floor and level_id <= last_floor) return true;
    const native: CheckFloor = @ptrCast(original_floor.?);
    return native(this, level_id, method);
}

pub fn install(base: usize) !void {
    for ([_]struct { rva: usize, prefix: []const u8 }{
        .{ .rva = 0x6b29b90, .prefix = &.{ 0x48, 0x83, 0xec, 0x28, 0x80, 0x3d, 0x96, 0xef, 0xb7, 0x0b, 0x00, 0x75, 0x1f, 0x48, 0x8d, 0x0d } },
        .{ .rva = 0x5e0de60, .prefix = &.{ 0x4c, 0x89, 0x4c, 0x24, 0x20, 0x53, 0x55, 0x56, 0x48, 0x83, 0xec, 0x20, 0x80, 0x3d, 0xf2, 0x07, 0x89, 0x0c, 0x00, 0x49, 0x8b, 0xd8, 0x8b, 0xea } },
    }) |entry| {
        const bytes: [*]const u8 = @ptrFromInt(base + entry.rva);
        if (!std.mem.eql(u8, bytes[0..entry.prefix.len], entry.prefix)) return error.UnsupportedEndgameJump;
    }
    const hooks = [_]struct { rva: usize, prefix: []const u8, replacement: *const anyopaque, trampoline: *?*anyopaque }{
        .{
            .rva = 0x598ab60,
            .prefix = "\x40\x57\x48\x83\xec\x20\x80\x3d\xde\x05\xd1\x0c\x00\x48\x8b\xf9",
            .replacement = &check,
            .trampoline = &original,
        },
        .{
            .rva = 0x6398110,
            .prefix = "\x4c\x89\x44\x24\x18\x57\x41\x57\x48\x83\xec\x28\x80\x3d\x41\xaf\x30\x0c\x00\x8b\xfa\x4c\x8b\xf9",
            .replacement = &checkFloor,
            .trampoline = &original_floor,
        },
    };
    for (hooks) |hook| {
        const code: [*]const u8 = @ptrFromInt(base + hook.rva);
        if (!std.mem.eql(u8, code[0..hook.prefix.len], hook.prefix)) return error.UnsupportedEndgameCondition;
    }
    var created: usize = 0;
    errdefer for (hooks[0..created]) |hook| {
        if (MH_RemoveHook(@ptrFromInt(base + hook.rva)) == 0) hook.trampoline.* = null;
    };
    for (hooks) |hook| {
        if (MH_CreateHook(@ptrFromInt(base + hook.rva), hook.replacement, hook.trampoline) != 0)
            return error.EndgameConditionHookFailed;
        created += 1;
    }
    for (hooks) |hook| {
        if (MH_QueueEnableHook(@ptrFromInt(base + hook.rva)) != 0)
            return error.EndgameConditionHookFailed;
    }
    if (MH_ApplyQueued() != 0)
        return error.EndgameConditionHookFailed;
    module_base = base;
}
