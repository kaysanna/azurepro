const std = @import("std");
const winapi = @import("winapi.zig");

const keyboard_input = 1;
const vk_to_scan_code = 4;

const RawKeyboard = extern struct {
    make_code: u16,
    flags: u16,
    reserved: u16,
    virtual_key: u16,
    message: u32,
    extra_information: u32,
};

const MapVirtualKey = *const fn (u32, u32) callconv(.winapi) u32;
const RawInputHandler = *const fn (*const u32, *const anyopaque, u8) callconv(.c) void;
var map_virtual_key: MapVirtualKey = undefined;
var original_handler: ?*anyopaque = null;

extern fn MH_CreateHook(*anyopaque, *const anyopaque, *?*anyopaque) callconv(.winapi) i32;
extern fn MH_EnableHook(?*anyopaque) callconv(.winapi) i32;

fn repair(input_type: u32, data: *const anyopaque, map_key: MapVirtualKey) ?RawKeyboard {
    if (input_type != keyboard_input) return null;
    const keyboard: *const RawKeyboard = @ptrCast(@alignCast(data));
    if (keyboard.make_code != 0) return null;
    if (keyboard.virtual_key == 0 or keyboard.virtual_key >= 0xff) return null;

    const mapped = map_key(keyboard.virtual_key, vk_to_scan_code);
    const scan_code = mapped & 0xff;
    if (scan_code == 0 or scan_code > 0x7f) return null;
    const extended: u16 = switch (mapped >> 8) {
        0 => 0,
        0xe0 => 2,
        0xe1 => 4,
        else => return null,
    };
    if (extended != 0 and keyboard.flags & 6 != 0 and keyboard.flags & 6 != extended) return null;
    var corrected = keyboard.*;
    corrected.make_code = @intCast(scan_code);
    corrected.flags |= extended;
    return corrected;
}

fn handleRawInput(header: *const u32, data: *const anyopaque, active: u8) callconv(.c) void {
    const original: RawInputHandler = @ptrCast(original_handler.?);
    if (active != 0) {
        if (repair(header.*, data, map_virtual_key)) |corrected| {
            return original(header, &corrected, active);
        }
    }
    return original(header, data, active);
}

pub fn init(unity: *winapi.HMODULE) !void {
    const image: [*]const u8 = @ptrCast(unity);
    const pe_offset = 0x148;
    if (!std.mem.eql(u8, image[0..2], "MZ") or
        std.mem.readInt(u32, image[0x3c..][0..4], .little) != pe_offset or
        !std.mem.eql(u8, image[pe_offset..][0..6], "PE\x00\x00\x64\x86"))
        return error.UnsupportedUnityPlayer;
    const timestamp = std.mem.readInt(u32, image[pe_offset + 8 ..][0..4], .little);
    const size = std.mem.readInt(u32, image[pe_offset + 24 + 56 ..][0..4], .little);
    const updated = timestamp == 0x6afd9a40 and size == 0x218d000;
    if (!updated and !(timestamp == 0x6ac9e761 and size == 0x215c000)) return error.UnsupportedUnityPlayer;
    const handler_rva: usize = if (updated) 0xa712f0 else 0xa4d640;

    var handler_prefix = [_]u8{
        0x48, 0x89, 0x6c, 0x24, 0x20, 0x41, 0x56, 0x48, 0x83, 0xec, 0x20, 0x48, 0x89, 0x74, 0x24, 0x38,
        0x48, 0x8b, 0xea, 0x48, 0x8b, 0x35, 0x56, 0x48, 0x34, 0x01, 0x4c, 0x8b, 0xf1, 0x48, 0x85, 0xf6,
    };
    if (!updated) handler_prefix[22] = 0x26;
    const keyboard_branch = [_]u8{
        0x83, 0x39, 0x01, 0x0f, 0x85, 0x31, 0x01, 0x00, 0x00, 0x44, 0x0f, 0xb6,
        0x42, 0x02, 0x0f, 0xb6, 0x52, 0x02, 0x41, 0xf6, 0xd0, 0x0f, 0xb6, 0x4d,
    };
    if (!std.mem.eql(u8, image[handler_rva..][0..handler_prefix.len], &handler_prefix) or
        !std.mem.eql(u8, image[handler_rva + 0x192 ..][0..keyboard_branch.len], &keyboard_branch))
        return error.UnsupportedUnityPlayer;

    const user32 = winapi.GetModuleHandleA("user32.dll") orelse return error.MissingKeyboardApi;
    map_virtual_key = @ptrCast(winapi.GetProcAddress(user32, "MapVirtualKeyW") orelse return error.MissingKeyboardApi);
    const target: *anyopaque = @ptrFromInt(@intFromPtr(unity) + handler_rva);
    if (MH_CreateHook(target, &handleRawInput, &original_handler) != 0 or MH_EnableHook(target) != 0)
        return error.RawInputHookFailed;
}
