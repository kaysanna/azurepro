const std = @import("std");

const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_QueueEnableHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_ApplyQueued() callconv(.winapi) i32;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;

const condition_rva = 0x48ba720;
const Condition = *const fn (*anyopaque, i32, i32, ?*const anyopaque) callconv(.winapi) bool;
const Unlock = *const fn (*anyopaque, i32, ?*const anyopaque) callconv(.winapi) bool;
const UnlockAndTip = *const fn (*anyopaque, i32, f32, ?*const anyopaque) callconv(.winapi) bool;

const Route = enum {
    menu_button,
    commission_page,
    daily_tile,
    material_page,

    fn callerRva(route: Route) usize {
        return switch (route) {
            .menu_button => 0x36fa039,
            .commission_page => 0x2dd5a38,
            .daily_tile => 0x2dc664c,
            .material_page => 0x2e169fa,
        };
    }

    fn allowsSystem(route: Route, id: i32, base: usize, caller: usize) bool {
        const expected_id: i32 = switch (route) {
            .menu_button, .commission_page => 173,
            .daily_tile, .material_page => 1734,
        };
        return id == expected_id and caller == base + route.callerRva();
    }
};

var module_base: usize = 0;
var original_condition: ?*anyopaque = null;
var original_system_open: ?*anyopaque = null;
var original_unlock: ?*anyopaque = null;
var original_unlock_and_tip: ?*anyopaque = null;

pub fn install(base: usize) !void {
    const hooks = [_]struct {
        rva: usize,
        prefix: []const u8,
        detour: *const anyopaque,
        original: *?*anyopaque,
    }{
        .{
            .rva = condition_rva,
            .prefix = "\x48\x89\x5c\x24\x08\x48\x89\x74\x24\x10\x57\x48\x83\xec\x20\x80\x3d\xd2\xcb\xdc\x0d\x00\x41\x8b\xd8\x8b\xf2\x48\x8b\xf9\x75\x1f",
            .detour = &checkCondition,
            .original = &original_condition,
        },
        .{
            .rva = 0x439b440,
            .prefix = "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x20\x80\x3d\xca\x81\x2e\x0e\x00\x8b\xda\x48\x8b\xf9\x75",
            .detour = &checkSystemOpen,
            .original = &original_system_open,
        },
        .{
            .rva = 0x2e81950,
            .prefix = "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x20\x80\x3d\xea\x40\x7f\x0f\x00\x8b\xfa\x48\x8b\xd9\x75",
            .detour = &checkUnlock,
            .original = &original_unlock,
        },
        .{
            .rva = 0x2e814a0,
            .prefix = "\x48\x89\x74\x24\x10\x4c\x89\x4c\x24\x20\x57\x48\x83\xec\x40\x80\x3d\x96\x45\x7f\x0f\x00\x8b\xf2\x0f\x29\x74\x24\x30",
            .detour = &checkUnlockAndTip,
            .original = &original_unlock_and_tip,
        },
    };
    const sites = [_]struct { call: usize, code: []const u8 }{
        .{ .call = Route.menu_button.callerRva() - 5, .code = "\xe8\x07\x14\xca\x00\x84\xc0\x75\x16" },
        .{ .call = Route.commission_page.callerRva() - 5, .code = "\xe8\x68\xba\x0a\x00\x84\xc0" },
        .{ .call = Route.daily_tile.callerRva() - 5, .code = "\xe8\x04\xb3\x0b\x00\x48\x8d\x8b\xe8\x03\x00\x00\x88\x83\x70\x05\x00\x00" },
        .{ .call = Route.material_page.callerRva() - 5, .code = "\xe8\x56\xaf\x06\x00\x84\xc0\x75\x0d" },
    };
    for (hooks) |hook| if (!matches(base + hook.rva, hook.prefix)) return error.UnexpectedMaterialConditionCode;
    for (sites) |site| if (!matches(base + site.call, site.code)) return error.UnexpectedMaterialConditionCode;

    module_base = base;
    var created: usize = 0;
    errdefer for (hooks[0..created]) |hook| {
        _ = MH_RemoveHook(@ptrFromInt(base + hook.rva));
        hook.original.* = null;
    };
    for (hooks) |hook| {
        if (MH_CreateHook(@ptrFromInt(base + hook.rva), hook.detour, hook.original) != 0)
            return error.MaterialConditionHookFailed;
        created += 1;
    }
    for (hooks) |hook| {
        if (MH_QueueEnableHook(@ptrFromInt(base + hook.rva)) != 0) return error.MaterialConditionHookFailed;
    }
    if (MH_ApplyQueued() != 0) return error.MaterialConditionHookFailed;
}

fn matches(address: usize, expected: []const u8) bool {
    const bytes: [*]const u8 = @ptrFromInt(address);
    return std.mem.eql(u8, expected, bytes[0..expected.len]);
}

fn checkSystemOpen(store: *anyopaque, id: i32, method: ?*const anyopaque) callconv(.winapi) bool {
    if (id == 1700) return true;
    const caller = @returnAddress();
    if (Route.menu_button.allowsSystem(id, module_base, caller)) return true;
    const original: Unlock = @ptrCast(original_system_open.?);
    return original(store, id, method);
}

fn checkUnlock(manager: *anyopaque, id: i32, method: ?*const anyopaque) callconv(.winapi) bool {
    if (id == 1700) return true;
    const caller = @returnAddress();
    if (Route.daily_tile.allowsSystem(id, module_base, caller) or
        Route.material_page.allowsSystem(id, module_base, caller)) return true;
    const original: Unlock = @ptrCast(original_unlock.?);
    return original(manager, id, method);
}

fn checkUnlockAndTip(manager: *anyopaque, id: i32, seconds: f32, method: ?*const anyopaque) callconv(.winapi) bool {
    if (id == 1700) return true;
    if (Route.commission_page.allowsSystem(id, module_base, @returnAddress())) return true;
    const original: UnlockAndTip = @ptrCast(original_unlock_and_tip.?);
    return original(manager, id, seconds, method);
}

fn checkCondition(manager: *anyopaque, id: i32, kind: i32, method: ?*const anyopaque) callconv(.winapi) bool {
    if (allows(id, kind)) return true;
    const original: Condition = @ptrCast(original_condition.?);
    return original(manager, id, kind, method);
}

fn allows(id: i32, kind: i32) bool {
    return switch (kind) {
        0, 1 => id == 2,
        2, 3 => id >= 201 and id <= 207,
        4, 5 => {
            const family = @divTrunc(id, 100);
            const tier = @rem(id, 100);
            return family >= 201 and family <= 207 and tier >= 1 and tier <= 6;
        },
        else => false,
    };
}
