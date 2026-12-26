const std = @import("std");
const winapi = @import("winapi.zig");

const String = opaque {};
const Method = opaque {};
const Stream = opaque {};
const CreateViewStream = *const fn (?*String, ?*const Method) callconv(.c) ?*Stream;
const Sha256 = std.crypto.hash.sha2.Sha256;

const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_EnableHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;
extern "kernel32" fn CreateFileW([*:0]const u16, u32, u32, ?*anyopaque, u32, u32, ?winapi.HANDLE) callconv(.winapi) winapi.HANDLE;
extern "kernel32" fn GetFileSizeEx(winapi.HANDLE, *i64) callconv(.winapi) i32;
extern "kernel32" fn ReadFile(winapi.HANDLE, [*]u8, u32, *u32, ?*anyopaque) callconv(.winapi) i32;
extern "kernel32" fn CloseHandle(winapi.HANDLE) callconv(.winapi) i32;

const create_stream_rva = 0x6ddb950;
const core_call_rva = 0x63352be;
const vstrings_change_call_rva = 0x6decbcc;
const vstrings_construct_call_rva = 0x6dedbd3;
const core_name = std.unicode.utf8ToUtf16LeStringLiteral("qokea7r2gyo01bqmciwaqa.r");
const vstrings_name = std.unicode.utf8ToUtf16LeStringLiteral("lktwgvxjuykwxkvck9dwva.r");
const create_stream_prefix = "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x20\x80\x3d\x3e\xeb\x8c\x0b\x00\x48\x8b\xf9\x75\x1f\x48\x8d\x0d\x2b\x08\x30\x0b\xe8\xfe\xde";
const core_call_prefix = "\xe8\x8d\x66\xaa\x00\x48\x89\x43\x10\x48\x8d\x4b\x10\x48\x8b\xd0\xe8\x4d\x38\xd0\xfa\x4c\x8b\x43\x10\x4d\x85\xc0\x0f\x84\xe7\x02";
const vstrings_change_call_prefix = "\xe8\x7f\xed\xfe\xff\x48\x8d\x4e\x30\x48\x89\x46\x30\x48\x8b\xd0\xe8\x3f\xbf\x24\xfa\x48\x8b\x0d\x58\xb3\x0b\x0b\x48\x8b\x5e\x30";
const vstrings_construct_call_prefix = "\xe8\x78\xdd\xfe\xff\x48\x8d\x4d\x30\x48\x89\x45\x30\x48\x8b\xd0\xe8\x38\xaf\x24\xfa\x48\x8b\x0d\x51\xa3\x0b\x0b\x48\x8b\x5d\x30";

const Resource = enum { core, vstrings };

var module_base: usize = undefined;
var core_path: [:0]const u8 = undefined;
var vstrings_path: [:0]const u8 = undefined;
var string_new: *const fn ([*:0]const u8) callconv(.c) ?*String = undefined;
var original_create_stream: ?*anyopaque = null;

fn hasBasename(path: []const u16, expected: []const u16) bool {
    const basename_start = if (std.mem.lastIndexOfAny(u16, path, &.{ '/', '\\' })) |index| index + 1 else 0;
    return std.mem.eql(u16, path[basename_start..], expected);
}

fn resourceAt(caller_rva: usize, path: []const u16) ?Resource {
    return switch (caller_rva) {
        core_call_rva + 5 => if (hasBasename(path, core_name)) .core else null,
        vstrings_change_call_rva + 5, vstrings_construct_call_rva + 5 => if (hasBasename(path, vstrings_name)) .vstrings else null,
        else => null,
    };
}

fn pathSlice(path: *String) []const u16 {
    const address = @intFromPtr(path);
    const length: *const i32 = @ptrFromInt(address + 16);
    const chars: [*]const u16 = @ptrFromInt(address + 20);
    return chars[0..@intCast(length.*)];
}

fn createStream(path: ?*String, method: ?*const Method) callconv(.c) ?*Stream {
    const original: CreateViewStream = @ptrCast(original_create_stream.?);
    const value = path orelse return original(path, method);
    const resource = resourceAt(@returnAddress() -% module_base, pathSlice(value)) orelse return original(path, method);
    const overlay = switch (resource) {
        .core => core_path,
        .vstrings => vstrings_path,
    };
    const replacement = string_new(overlay) orelse return null;
    return original(replacement, method);
}

fn decodeDigest(text: []const u8) ![Sha256.digest_length]u8 {
    var digest: [Sha256.digest_length]u8 = undefined;
    if (text.len != 2 * digest.len) return error.InvalidExperimentalCoreSha256;
    _ = std.fmt.hexToBytes(&digest, text) catch return error.InvalidExperimentalCoreSha256;
    return digest;
}

fn verifyOverlay(path: []const u8, expected: [Sha256.digest_length]u8) !void {
    if (!std.fs.path.isAbsoluteWindows(path)) return error.RelativeExperimentalCorePath;
    const allocator = std.heap.page_allocator;
    const wide_path = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
    defer allocator.free(wide_path);
    if (hasBasename(wide_path, core_name) or hasBasename(wide_path, vstrings_name))
        return error.ExperimentalCoreUsesOfficialFilename;

    const generic_read = 0x80000000;
    const share_read = 1;
    const open_existing = 3;
    const sequential_scan = 0x08000000;
    const file = CreateFileW(wide_path, generic_read, share_read, null, open_existing, sequential_scan, null);
    if (file == std.os.windows.INVALID_HANDLE_VALUE) return error.ExperimentalCoreOpenFailed;
    defer _ = CloseHandle(file);

    var size: i64 = undefined;
    if (GetFileSizeEx(file, &size) == 0 or size <= 4120 or size > 256 * 1024 * 1024)
        return error.InvalidExperimentalCoreSize;
    var remaining: usize = @intCast(size);
    var sha = Sha256.init(.{});
    var buffer: [64 * 1024]u8 = undefined;
    while (remaining != 0) {
        const requested: u32 = @intCast(@min(buffer.len, remaining));
        var count: u32 = undefined;
        if (ReadFile(file, &buffer, requested, &count, null) == 0 or count == 0)
            return error.ExperimentalCoreReadFailed;
        sha.update(buffer[0..count]);
        remaining -= count;
    }
    var actual: [Sha256.digest_length]u8 = undefined;
    sha.final(&actual);
    if (!std.mem.eql(u8, &actual, &expected)) return error.ExperimentalCoreSha256Mismatch;
}

fn matchesCode(address: usize, expected: []const u8) bool {
    const actual: [*]const u8 = @ptrFromInt(address);
    return std.mem.eql(u8, actual[0..expected.len], expected);
}

pub fn install(
    base: usize,
    table_path: ?[:0]const u8,
    table_sha256: ?[:0]const u8,
    strings_path: ?[:0]const u8,
    strings_sha256: ?[:0]const u8,
) !void {
    if (table_path == null and table_sha256 == null and strings_path == null and strings_sha256 == null) return;
    const table = table_path orelse return error.MissingExperimentalCorePath;
    const strings = strings_path orelse return error.MissingExperimentalVStringsPath;
    const table_digest = try decodeDigest(table_sha256 orelse return error.MissingExperimentalCoreSha256);
    const strings_digest = try decodeDigest(strings_sha256 orelse return error.MissingExperimentalVStringsSha256);
    if (!matchesCode(base + create_stream_rva, create_stream_prefix) or
        !matchesCode(base + core_call_rva, core_call_prefix) or
        !matchesCode(base + vstrings_change_call_rva, vstrings_change_call_prefix) or
        !matchesCode(base + vstrings_construct_call_rva, vstrings_construct_call_prefix))
        return error.UnexpectedExperimentalCoreLoader;
    try verifyOverlay(table, table_digest);
    try verifyOverlay(strings, strings_digest);

    const module: *winapi.HMODULE = @ptrFromInt(base);
    string_new = @ptrCast(winapi.GetProcAddress(module, "il2cpp_string_new") orelse return error.MissingStringFactory);
    module_base = base;
    core_path = table;
    vstrings_path = strings;

    const target: *anyopaque = @ptrFromInt(base + create_stream_rva);
    if (MH_CreateHook(target, &createStream, &original_create_stream) != 0)
        return error.ExperimentalCoreHookFailed;
    errdefer {
        _ = MH_RemoveHook(target);
        original_create_stream = null;
    }
    if (MH_EnableHook(target) != 0) return error.ExperimentalCoreHookFailed;
}
