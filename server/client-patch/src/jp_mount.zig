const std = @import("std");

const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_EnableHook(*anyopaque) callconv(.winapi) i32;

const try_get_mount_type_rva = 0x539a100;
const get_store_rva = 0x80ecd90;
const roulette_contains_rva = 0x42d10c0;
const get_pet_rva = 0x4346160;
const is_trial_rva = 0x431d150;
const get_mount_row_rva = 0xb4b2840;
const table_ready_rva = 0x6337cf0;
const resolve_slot_rva = 0x1039870;
const pet_store_slot = 0x11fda310;
const mount_store_slot = 0x11fd5e78;
const mount_row_slot = 0x11e50bf8;
const kibo = 0;

const Method = ?*const anyopaque;
const TryGetMountType = *const fn (u64, ?*i32, Method) callconv(.winapi) bool;
const GetStore = *const fn (*const anyopaque) callconv(.winapi) ?*anyopaque;
const RouletteContains = *const fn (*anyopaque, u64, i32, Method) callconv(.winapi) bool;
const GetPet = *const fn (*anyopaque, u64, bool, Method) callconv(.winapi) ?*anyopaque;
const GetBool = *const fn (*anyopaque, Method) callconv(.winapi) bool;
const GetMountRow = *const fn (u32, *const anyopaque) callconv(.winapi) u32;
const TableReady = *const fn (Method) callconv(.winapi) bool;
const ResolveSlot = *const fn (*usize) callconv(.winapi) void;

var module_base: usize = 0;
var original_get_type: ?*anyopaque = null;

pub fn install(base: usize) !void {
    const guards = .{
        .{ try_get_mount_type_rva, "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x20\x80\x3d\x9a\xc2\x2f\x0d\x00\x48\x8b\xfa\x48\x8b\xd9\x75" },
        .{ get_store_rva, "\x40\x56\x48\x83\xec\x30\x48\x83\x79\x38\x00\x48\x8b\xf1\x75\x57\x48\x8d\x0d\xc9\xe0\xe9\x09\xe8" },
        .{ roulette_contains_rva, "\x48\x89\x5c\x24\x08\x48\x89\x74\x24\x10\x57\x48\x83\xec\x20\x80\x3d\x53\x1a\x3b\x0e\x00\x41\x8b" },
        .{ get_pet_rva, "\x48\x89\x5c\x24\x08\x48\x89\x74\x24\x10\x4c\x89\x4c\x24\x20\x57\x48\x83\xec\x20\x80\x3d\xc0\xce" },
        .{ is_trial_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x74\x5e\x36\x0e\x00\x48\x8b\xd9\x75\x1f\x48\x8d\x0d\xcf\xb1\xad" },
        .{ get_mount_row_rva, "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x20\x80\x3d\x4d\x2a\x21\x07\x00\x48\x8b\xda\x8b\xf9\x75\x13" },
        .{ table_ready_rva, "\x48\x83\xec\x28\x80\x3d\xda\xac\x36\x0c\x00\x75\x1f\x48\x8d\x0d\xc4\xca\xd3\x0b" },
        .{ resolve_slot_rva, "\x48\x83\xec\x28\xe8\xf7\xa0\x00\x00\xf0\x83\x0c\x24\x00\x48\x83\xc4\x28\xc3" },
        .{ 0x5399f6d, "\x48\x8b\x0d\x9c\x03\xc4\x0c\xe8\x17\x2e\xd5\x02\x48\x85\xc0\x74\x25\x45\x33\xc9\x45\x33\xc0\x48" },
        .{ 0x5399f84, "\x48\x8b\xd3\x48\x8b\xc8\xe8\xd1\xc1\xfa\xfe\x48\x85\xc0\x74\x09\x8b\x40\x28\x48\x83\xc4\x20\x5b" },
        .{ 0x43461ec, "\x48\x8b\x4f\x20\x48\xc7\x44\x24\x48\x00\x00\x00\x00\x48\x85\xc9" },
        .{ 0x538d917, "\x48\x8b\x15\xda\x32\xac\x0c\x8b\xcd\xe8\x1b\x4f\x12\x06\x4c\x8b\x05\xdc\x75\xa9\x0c\x48\x8d\x4c" },
        .{ 0x4f85cba, "\x48\x8b\x15\xdf\x04\xea\x0c\x84\xc9\x48\x8d\x4c\x24\x30\x75\x05\x48\x8d\x4c\x24\x38\xe8\xbc\x06\x7c\x05\x85\xc0\x0f\x94" },
        .{ 0x368adf6, "\x48\x8b\x0d\x7b\xb0\x94\x0e\x48\x8b\xf8\xe8\x8b\x1f\xa6\x04\x48\x85\xc0\x0f\x84\x0a\x01\x00\x00" },
        .{ 0x539a52e, "\x45\x33\xc0\xba\x02\x00\x00\x00\x48\x8b\xcb\xe8\x92\x7b\x7a\x03\x4c\x8b\x0d\xfb\xee\xbc\x0c\xba" },
    };
    inline for (guards) |guard| {
        const actual: [*]const u8 = @ptrFromInt(base + guard[0]);
        if (!std.mem.eql(u8, actual[0..guard[1].len], guard[1])) return error.UnexpectedMountCode;
    }

    module_base = base;
    const target: *anyopaque = @ptrFromInt(base + try_get_mount_type_rva);
    if (MH_CreateHook(target, &tryGetMountType, &original_get_type) != 0) return error.MountTypeHookFailed;
    errdefer _ = MH_RemoveHook(target);
    if (MH_EnableHook(target) != 0) return error.MountTypeHookFailed;
}

fn read(comptime T: type, object: *const anyopaque, offset: usize) T {
    return @as(*align(1) const T, @ptrFromInt(@intFromPtr(object) + offset)).*;
}

fn resolveMethod(slot_rva: usize, expected_token: usize) Method {
    const slot: *usize = @ptrFromInt(module_base + slot_rva);
    if (@atomicLoad(usize, slot, .acquire) == expected_token) {
        const resolve: ResolveSlot = @ptrFromInt(module_base + resolve_slot_rva);
        resolve(slot);
    }
    const method = @atomicLoad(usize, slot, .acquire);
    if (method < 0x10000 or method % @alignOf(usize) != 0) return null;
    return @ptrFromInt(method);
}

fn legacyKiboGuid(guid: u64) bool {
    return guid > 1 and guid >> 56 == 0;
}

fn completeMountType(known: bool, out: ?*i32, guid: u64, comptime lookup: type) bool {
    if (known) return true;
    const mount_type = out orelse return false;
    if (!legacyKiboGuid(guid)) return false;
    const config_id = lookup.ownedPetConfig(guid) orelse return false;
    if (config_id == 0 or !lookup.hasMountRow(config_id)) return false;
    mount_type.* = kibo;
    return true;
}

pub fn isOwnedKibo(guid: u64) bool {
    if (module_base == 0 or guid <= 1) return false;
    const config_id = Native.ownedPetConfig(guid) orelse return false;
    return config_id != 0 and Native.hasMountRow(config_id);
}

const Native = struct {
    fn ownedPetConfig(guid: u64) ?u32 {
        const get_store: GetStore = @ptrFromInt(module_base + get_store_rva);
        const roulette_contains: RouletteContains = @ptrFromInt(module_base + roulette_contains_rva);
        const mount_store = get_store(resolveMethod(mount_store_slot, 0xc01a1d83) orelse return null) orelse return null;
        if (!roulette_contains(mount_store, guid, kibo, null)) return null;

        const pet_store = get_store(resolveMethod(pet_store_slot, 0xc01a1d99) orelse return null) orelse return null;
        if (read(?*anyopaque, pet_store, 0x20) == null) return null;
        const get_pet: GetPet = @ptrFromInt(module_base + get_pet_rva);
        const pet = get_pet(pet_store, guid, false, null) orelse return null;
        const is_trial: GetBool = @ptrFromInt(module_base + is_trial_rva);
        if (is_trial(pet, null)) return null;
        return read(u32, pet, 0x28);
    }

    fn hasMountRow(config_id: u32) bool {
        const table_ready: TableReady = @ptrFromInt(module_base + table_ready_rva);
        if (!table_ready(null)) return false;
        const get_mount_row: GetMountRow = @ptrFromInt(module_base + get_mount_row_rva);
        const mount_row_method = resolveMethod(mount_row_slot, 0xc01989d1) orelse return false;
        return get_mount_row(config_id, mount_row_method) != 0;
    }
};

fn tryGetMountType(guid: u64, out: ?*i32, method: Method) callconv(.winapi) bool {
    const original: TryGetMountType = @ptrCast(original_get_type.?);
    return completeMountType(original(guid, out, method), out, guid, Native);
}
