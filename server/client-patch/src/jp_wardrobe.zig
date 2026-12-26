const std = @import("std");
const interceptor = @import("interceptor.zig");
const winapi = @import("winapi.zig");

const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_EnableHook(*anyopaque) callconv(.winapi) i32;

const Method = ?*const anyopaque;
const Refresh = *const fn (*anyopaque, ?*anyopaque, Method) callconv(.c) void;
const Construct = *const fn (*anyopaque, Method) callconv(.c) void;
const SetDefault = *const fn (*anyopaque, i32, bool, Method) callconv(.c) void;

const sex_offset = 0x14;
const parts_offset = 0x20;
const dictionary_count_offset = 0x20;
const dictionary_free_count_offset = 0x28;

var base: usize = 0;
var original_refresh: ?*anyopaque = null;
var object_new: *const fn (*anyopaque) callconv(.c) ?*anyopaque = undefined;
var set_field: *const fn (*anyopaque, *?*anyopaque, ?*anyopaque) callconv(.c) void = undefined;

fn read(comptime T: type, object: *anyopaque, offset: usize) T {
    return @as(*align(1) const T, @ptrFromInt(@intFromPtr(object) + offset)).*;
}

fn refresh(avatar: *anyopaque, wardrobe: ?*anyopaque, method: Method) callconv(.c) void {
    const invoke: Refresh = @ptrCast(original_refresh.?);
    invoke(avatar, wardrobe, method);
    const parts = read(?*anyopaque, avatar, parts_offset) orelse return;
    if (read(i32, parts, dictionary_count_offset) != read(i32, parts, dictionary_free_count_offset)) return;
    const fresh = object_new(read(*anyopaque, avatar, 0)) orelse return;
    const construct: Construct = @ptrFromInt(base + 0x535d350);
    const set_default: SetDefault = @ptrFromInt(base + 0x535c7b0);
    construct(fresh, null);
    set_default(fresh, read(i32, avatar, sex_offset), true, null);
    const defaults = read(?*anyopaque, fresh, parts_offset) orelse return;
    set_field(avatar, @ptrFromInt(@intFromPtr(avatar) + parts_offset), defaults);
}

fn matches(address: usize, expected: []const u8) bool {
    return std.mem.eql(u8, @as([*]const u8, @ptrFromInt(address))[0..expected.len], expected);
}

pub fn install(module_base: usize) !void {
    base = module_base;
    const start = base + 0x2d4d600;
    const end = base + 0x2d3a810;
    if (!matches(start, &.{ 0x40, 0x56, 0x48, 0x83, 0xec, 0x20, 0x80, 0x3d, 0x74, 0x77, 0x92, 0x0f, 0x00, 0x48, 0x8b, 0xf1, 0x75, 0x37, 0x48, 0x8d, 0x0d, 0x6f, 0x95, 0x47, 0x0f, 0xe8, 0x52, 0xc2, 0x2e, 0xfe, 0x48, 0x8d }) or
        !matches(end, &.{ 0x40, 0x57, 0x48, 0x83, 0xec, 0x20, 0x80, 0x3d, 0x66, 0xa5, 0x93, 0x0f, 0x00, 0x48, 0x8b, 0xf9, 0x75, 0x2b, 0x48, 0x8d, 0x0d, 0x5f, 0xc3, 0x48, 0x0f, 0xe8, 0x42, 0xf0, 0x2f, 0xfe, 0x48, 0x8d }))
        return error.UnsupportedWardrobePage;

    const refresh_target = base + 0x535ab10;
    if (!matches(refresh_target, &.{ 0x4c, 0x89, 0x44, 0x24, 0x18, 0x48, 0x89, 0x54, 0x24, 0x10, 0x48, 0x89, 0x4c, 0x24, 0x08, 0x53, 0x56, 0x57, 0x41, 0x54, 0x41, 0x55, 0x41, 0x56 }) or
        !matches(base + 0x535d350, &.{ 0x40, 0x57, 0x48, 0x83, 0xec, 0x20, 0x80, 0x3d, 0x00, 0x8e, 0x33, 0x0d, 0x00, 0x48, 0x8b, 0xf9, 0x0f, 0x85, 0xaf, 0x00, 0x00, 0x00, 0x48, 0x8d }) or
        !matches(base + 0x535c7b0, &.{ 0x4c, 0x89, 0x4c, 0x24, 0x20, 0x44, 0x88, 0x44, 0x24, 0x18, 0x89, 0x54, 0x24, 0x10, 0x48, 0x89, 0x4c, 0x24, 0x08, 0x53, 0x56, 0x57, 0x41, 0x54 }))
        return error.UnsupportedAvatarData;
    const module: *winapi.HMODULE = @ptrFromInt(base);
    object_new = @ptrCast(winapi.GetProcAddress(module, "il2cpp_object_new") orelse return error.UnsupportedAvatarData);
    set_field = @ptrCast(winapi.GetProcAddress(module, "il2cpp_gc_wbarrier_set_field") orelse return error.UnsupportedAvatarData);

    try interceptor.replaceRaw(start, @ptrFromInt(end));
    if (MH_CreateHook(@ptrFromInt(refresh_target), &refresh, &original_refresh) != 0) return error.WardrobeHookFailed;
    if (MH_EnableHook(@ptrFromInt(refresh_target)) != 0) return error.WardrobeHookFailed;
}
