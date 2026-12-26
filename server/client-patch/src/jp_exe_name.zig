const std = @import("std");
const winapi = @import("winapi.zig");

const official = std.unicode.utf8ToUtf16LeStringLiteral("AzurPromilia.exe");
const insufficient_buffer = 122;
const page_readwrite = 4;

const GetModuleFileName = *const fn (?*anyopaque, [*]u16, u32) callconv(.winapi) u32;
extern "kernel32" fn SetLastError(u32) callconv(.winapi) void;
extern "kernel32" fn VirtualProtect(*anyopaque, usize, u32, *u32) callconv(.winapi) i32;
var original: GetModuleFileName = undefined;
var executable: ?*anyopaque = null;

fn rename(buffer: []u16, length: usize) usize {
    const folder = if (std.mem.lastIndexOfScalar(u16, buffer[0..length], '\\')) |slash| slash + 1 else 0;
    const fits = @min(official.len, buffer.len - 1 - folder);
    @memcpy(buffer[folder..][0..fits], official[0..fits]);
    buffer[folder + fits] = 0;
    return if (fits == official.len) folder + fits else buffer.len;
}

fn getModuleFileName(module: ?*anyopaque, buffer: [*]u16, size: u32) callconv(.winapi) u32 {
    const length = original(module, buffer, size);
    if ((module != null and module != executable) or length == 0 or length >= size) return length;
    const result = rename(buffer[0..size], length);
    if (result == size) SetLastError(insufficient_buffer);
    return @intCast(result);
}

fn read(comptime T: type, image: [*]const u8, offset: usize) T {
    return std.mem.readInt(T, image[offset..][0..@sizeOf(T)], .little);
}

pub fn init(unity: *winapi.HMODULE) !void {
    const image: [*]u8 = @ptrCast(unity);
    const optional = read(u32, image, 0x3c) + 24;
    var descriptor: usize = read(u32, image, optional + 112 + 8);
    if (descriptor == 0) return error.MissingImports;
    while (read(u32, image, descriptor + 12) != 0) : (descriptor += 20) {
        var names: usize = read(u32, image, descriptor);
        var slots: usize = read(u32, image, descriptor + 16);
        if (names == 0) continue;
        while (read(u64, image, names) != 0) : ({
            names += 8;
            slots += 8;
        }) {
            const entry = read(u64, image, names);
            if (entry >> 63 != 0) continue;
            const name: [*:0]const u8 = @ptrCast(image + @as(usize, @intCast(entry)) + 2);
            if (!std.mem.eql(u8, std.mem.span(name), "GetModuleFileNameW")) continue;
            const slot: *GetModuleFileName = @ptrCast(@alignCast(image + slots));
            var protection: u32 = 0;
            if (VirtualProtect(@ptrCast(slot), @sizeOf(GetModuleFileName), page_readwrite, &protection) == 0) return error.ImportProtected;
            executable = @ptrCast(winapi.GetModuleHandleA(null));
            original = slot.*;
            slot.* = &getModuleFileName;
            _ = VirtualProtect(@ptrCast(slot), @sizeOf(GetModuleFileName), protection, &protection);
            return;
        }
    }
    return error.MissingImport;
}
