const std = @import("std");
const winapi = @import("winapi.zig");

extern fn MH_Initialize() callconv(.winapi) i32;
extern fn MH_CreateHook(*anyopaque, *const anyopaque, *?*anyopaque) callconv(.winapi) i32;
extern fn MH_EnableHook(?*anyopaque) callconv(.winapi) i32;

const official = std.unicode.utf8ToUtf16LeStringLiteral("Software\\manjuu\\AzurPromilia");
const private = std.unicode.utf8ToUtf16LeStringLiteral("Software\\manjuu\\AzurPromilia-Azurepro");
const hkey_current_user: usize = 0xffffffff80000001;

const Buffer = [512]u16;
const SubKey = ?[*:0]const u16;

fn fold(unit: u16) u16 {
    return if (unit >= 'A' and unit <= 'Z') unit + ('a' - 'A') else unit;
}

fn redirect(root: usize, sub_key: SubKey, buffer: *Buffer) SubKey {
    if (root != hkey_current_user) return sub_key;
    const path = std.mem.span(sub_key orelse return sub_key);
    if (path.len < official.len) return sub_key;
    for (official, 0..) |unit, i| if (fold(path[i]) != fold(unit)) return sub_key;
    const rest = path[official.len..];
    if (rest.len != 0 and rest[0] != '\\') return sub_key;
    if (private.len + rest.len >= buffer.len) return sub_key;
    @memcpy(buffer[0..private.len], private);
    @memcpy(buffer[private.len..][0..rest.len], rest);
    buffer[private.len + rest.len] = 0;
    return @ptrCast(buffer);
}

const OpenKeyEx = *const fn (usize, SubKey, u32, u32, ?*usize) callconv(.winapi) i32;
const CreateKeyEx = *const fn (usize, SubKey, u32, ?[*:0]u16, u32, u32, ?*anyopaque, ?*usize, ?*u32) callconv(.winapi) i32;
const CreateKey = *const fn (usize, SubKey, ?*usize) callconv(.winapi) i32;

var original_open: ?*anyopaque = null;
var original_create_ex: ?*anyopaque = null;
var original_create: ?*anyopaque = null;

fn openKeyEx(root: usize, sub_key: SubKey, options: u32, access: u32, result: ?*usize) callconv(.winapi) i32 {
    var buffer: Buffer = undefined;
    const call: OpenKeyEx = @ptrCast(original_open.?);
    return call(root, redirect(root, sub_key, &buffer), options, access, result);
}

fn createKeyEx(root: usize, sub_key: SubKey, reserved: u32, class: ?[*:0]u16, options: u32, access: u32, security: ?*anyopaque, result: ?*usize, disposition: ?*u32) callconv(.winapi) i32 {
    var buffer: Buffer = undefined;
    const call: CreateKeyEx = @ptrCast(original_create_ex.?);
    return call(root, redirect(root, sub_key, &buffer), reserved, class, options, access, security, result, disposition);
}

fn createKey(root: usize, sub_key: SubKey, result: ?*usize) callconv(.winapi) i32 {
    var buffer: Buffer = undefined;
    const call: CreateKey = @ptrCast(original_create.?);
    return call(root, redirect(root, sub_key, &buffer), result);
}

fn hook(module: *winapi.HMODULE, name: [*:0]const u8, detour: *const anyopaque, original: *?*anyopaque) error{SettingsHookFailed}!void {
    const target: *anyopaque = @ptrCast(winapi.GetProcAddress(module, name) orelse return error.SettingsHookFailed);
    if (MH_CreateHook(target, detour, original) != 0 or MH_EnableHook(target) != 0) return error.SettingsHookFailed;
}

pub fn init() error{SettingsHookFailed}!void {
    const advapi32 = winapi.LoadLibraryA("advapi32.dll") orelse return error.SettingsHookFailed;
    const already_initialized = 1;
    const status = MH_Initialize();
    if (status != 0 and status != already_initialized) return error.SettingsHookFailed;
    try hook(advapi32, "RegOpenKeyExW", &openKeyEx, &original_open);
    try hook(advapi32, "RegCreateKeyExW", &createKeyEx, &original_create_ex);
    try hook(advapi32, "RegCreateKeyW", &createKey, &original_create);
}
