const std = @import("std");
const winapi = @import("winapi.zig");
const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_EnableHook(?*anyopaque) callconv(.winapi) i32;
const Ptr = *anyopaque;
const Update = *const fn (Ptr, f32, ?Ptr) callconv(.c) void;
const Vector3 = extern struct { x: f32, y: f32, z: f32 };
var base: usize = 0;
var original_update: ?Ptr = null;
var original_enabled: ?Ptr = null;
var original_bytes: ?Ptr = null;
var original_player_update: ?Ptr = null;
var string_new: *const fn ([*:0]const u8) callconv(.c) ?Ptr = undefined;
var handle_new: *const fn (Ptr, bool) callconv(.c) u32 = undefined;
var handle_get: *const fn (u32) callconv(.c) ?Ptr = undefined;
var handle_free: *const fn (u32) callconv(.c) void = undefined;
var write_barrier: *const fn (Ptr, *?Ptr, Ptr) callconv(.c) void = undefined;
var object_class: *const fn (Ptr) callconv(.c) Ptr = undefined;
var object_new: *const fn (Ptr) callconv(.c) ?Ptr = undefined;
var array_new: *const fn (Ptr, usize) callconv(.c) ?Ptr = undefined;
var class_name: *const fn (Ptr) callconv(.c) [*:0]const u8 = undefined;
threadlocal var cross_scene: i32 = 0;
threadlocal var handling_click: bool = false;
const Pending = struct { scene: i32, handle: u32, position: Vector3, encoding: Ptr, attempts: u32 = 0, destination_frames: u32 = 0 };
var pending: ?Pending = null;
var last_button_down: bool = false;

fn currentScene() ?i32 {
    const manager: *const fn (?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0x6b2b6b0);
    const get: *const fn (Ptr, ?Ptr) callconv(.c) i32 = @ptrFromInt(base + 0x6bd10d0);
    return get(manager(null) orelse return null, null);
}

fn groundAt(position: Vector3) ?Vector3 {
    var start = position;
    start.y = 2000;
    const direction: Vector3 = .{ .x = 0, .y = -1, .z = 0 };
    const raycast: *const fn (*const Vector3, *const Vector3, f32, i32, i32, ?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0xdde3a80);
    const hits = raycast(&start, &direction, 4000, -5, 1, null) orelse return null;
    const count = @as(*const usize, @ptrFromInt(@intFromPtr(hits) + 0x18)).*;
    if (count > 1024) return null;
    const collider: *const fn (Ptr, ?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0xdde9f10);
    var best: ?Vector3 = null;
    for (0..count) |i| {
        const hit: Ptr = @ptrFromInt(@intFromPtr(hits) + 0x20 + i * 44);
        const object = collider(hit, null) orelse continue;
        const kind = std.mem.span(class_name(object_class(object)));
        if (!std.mem.eql(u8, kind, "MeshCollider") and !std.mem.eql(u8, kind, "TerrainCollider")) continue;
        const normal_y = @as(*const f32, @ptrFromInt(@intFromPtr(hit) + 16)).*;
        const point = @as(*const Vector3, @ptrCast(@alignCast(hit))).*;
        if (!std.math.isFinite(point.y) or normal_y < 0.3) continue;
        if (best == null or point.y > best.?.y) best = point;
    }
    if (best) |*point| point.y += 0.05;
    return best;
}

fn setHeight(array: Ptr, encoding: Ptr, y: f32) bool {
    var buffer: [64]u8 = undefined;
    const text = std.fmt.bufPrintZ(&buffer, "{d}", .{@as(i32, @intFromFloat(@round(y * 100)))}) catch return false;
    const encode: *const fn (Ptr, ?Ptr, ?Ptr) callconv(.c) ?Ptr = @ptrCast(original_bytes.?);
    const bytes = encode(encoding, string_new(text), null) orelse return false;
    const slot: *?Ptr = @ptrFromInt(@intFromPtr(array) + 0x28);
    slot.* = bytes;
    write_barrier(array, slot, bytes);
    return true;
}

fn playerData(manager: Ptr) ?Ptr {
    const get: *const fn (Ptr, ?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0x53fc990);
    return get(manager, null);
}

fn actor(data: Ptr) ?Ptr {
    const get: *const fn (Ptr, bool, ?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0x53e6ae0);
    return get(data, false, null);
}

pub fn observeCommand(packet: ?Ptr) void {
    const request = packet orelse return;
    const get_command: *const fn (Ptr, ?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0x70690f0);
    const command = get_command(request, null) orelse return;
    const command_length = @as(*const usize, @ptrFromInt(@intFromPtr(command) + 0x18)).*;
    if (command_length != 15) return;
    const command_chars: [*]const u8 = @ptrFromInt(@intFromPtr(command) + 0x20);
    const same_map = handling_click and std.mem.eql(u8, command_chars[0..command_length], "SameMapTeleport");
    const scene: i32 = if (same_map) currentScene() orelse return else if (std.mem.eql(u8, command_chars[0..command_length], "MapTeleport:100")) 100 else if (std.mem.eql(u8, command_chars[0..command_length], "MapTeleport:101")) 101 else if (std.mem.eql(u8, command_chars[0..command_length], "MapTeleport:200")) 200 else return;
    const get_encoding: *const fn (?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0xc870170);
    const encoding = get_encoding(null) orelse return;
    const args: *const fn (Ptr, ?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0x70690a0);
    const list = args(request, null) orelse return;
    const address = @intFromPtr(list);
    if (@as(*const i32, @ptrFromInt(address + 0x18)).* != 3) return;
    const array = @as(*const ?Ptr, @ptrFromInt(address + 0x10)).* orelse return;
    var coordinates: [3]f32 = undefined;
    for (0..3) |i| {
        const bytes = @as(*const ?Ptr, @ptrFromInt(@intFromPtr(array) + 0x20 + i * 8)).* orelse return;
        const length = @as(*const usize, @ptrFromInt(@intFromPtr(bytes) + 0x18)).*;
        if (length > 64) return;
        const chars: [*]const u8 = @ptrFromInt(@intFromPtr(bytes) + 0x20);
        coordinates[i] = (std.fmt.parseFloat(f32, chars[0..length]) catch |err| {
            std.log.warn("map coordinate {d} could not be read: {s} ({s})", .{ i, chars[0..length], @errorName(err) });
            return;
        }) / 100;
    }
    const position: Vector3 = .{ .x = coordinates[0], .y = coordinates[1], .z = coordinates[2] };
    if (same_map) if (groundAt(position)) |ground| {
        if (setHeight(array, encoding, ground.y)) {
            if (pending) |old| handle_free(old.handle);
            pending = null;
            return;
        }
    };
    const copy = object_new(object_class(request)) orelse return;
    const rooted = handle_new(copy, false);
    var retained = false;
    defer if (!retained) handle_free(rooted);
    const construct: *const fn (Ptr, ?Ptr) callconv(.c) void = @ptrFromInt(base + 0x7069000);
    construct(copy, null);
    const copy_list = args(copy, null) orelse return;
    const first = @as(*const ?Ptr, @ptrFromInt(@intFromPtr(array) + 0x20)).* orelse return;
    const copy_array = array_new(object_class(first), 3) orelse return;
    for (0..3) |i| {
        const value = @as(*const ?Ptr, @ptrFromInt(@intFromPtr(array) + 0x20 + i * 8)).* orelse return;
        const slot: *?Ptr = @ptrFromInt(@intFromPtr(copy_array) + 0x20 + i * 8);
        slot.* = value;
        write_barrier(copy_array, slot, value);
    }
    const items: *?Ptr = @ptrFromInt(@intFromPtr(copy_list) + 0x10);
    items.* = copy_array;
    write_barrier(copy_list, items, copy_array);
    @as(*i32, @ptrFromInt(@intFromPtr(copy_list) + 0x18)).* = 3;
    if (pending) |old| handle_free(old.handle);
    pending = .{ .scene = scene, .handle = rooted, .position = position, .encoding = encoding };
    retained = true;
    std.log.info("cross-region landing queued for map {d}", .{scene});
}

fn playerUpdate(this: Ptr, dt: f32, method: ?Ptr) callconv(.c) void {
    const original: Update = @ptrCast(original_player_update.?);
    original(this, dt, method);
    if (currentScene()) |scene| {
        if (scene == 100 or scene == 101 or scene == 200)
            @import("jp_endgame.zig").onMainThread();
    }
    const entry = if (pending) |*value| value else return;
    entry.attempts += 1;
    if (entry.attempts > 3600) {
        handle_free(entry.handle);
        pending = null;
        std.log.warn("cross-region landing correction timed out", .{});
        return;
    }
    const get_area: *const fn (?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0x6b2b6b0);
    const area = get_area(null) orelse return;
    const get_scene: *const fn (Ptr, ?Ptr) callconv(.c) i32 = @ptrFromInt(base + 0x6bd10d0);
    if (get_scene(area, null) != entry.scene) return;
    const data = playerData(this) orelse return;
    _ = actor(data) orelse return;
    entry.destination_frames += 1;
    if (entry.destination_frames < 180 or entry.destination_frames % 15 != 0) return;
    const ground = groundAt(entry.position) orelse return;
    const request = handle_get(entry.handle) orelse return;
    const args: *const fn (Ptr, ?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0x70690a0);
    const list = args(request, null) orelse return;
    const array = @as(*const ?Ptr, @ptrFromInt(@intFromPtr(list) + 0x10)).* orelse return;
    if (!setHeight(array, entry.encoding, ground.y)) return;
    const encode: *const fn (Ptr, ?Ptr, ?Ptr) callconv(.c) ?Ptr = @ptrCast(original_bytes.?);
    const set_command: *const fn (Ptr, ?Ptr, ?Ptr) callconv(.c) void = @ptrFromInt(base + 0x70691b0);
    set_command(request, encode(entry.encoding, string_new("SameMapTeleport"), null), null);
    const handle = entry.handle;
    pending = null;
    const send: *const fn (u32, ?Ptr, ?Ptr, bool, u32, ?Ptr) callconv(.c) void = @ptrFromInt(base + 0x6350360);
    send(19901, request, null, true, 0, null);
    handle_free(handle);
    std.log.info("cross-region teleport grounded at {d}", .{ground.y});
}

fn commandBytes(this: Ptr, text: ?Ptr, method: ?Ptr) callconv(.c) ?Ptr {
    const original: *const fn (Ptr, ?Ptr, ?Ptr) callconv(.c) ?Ptr = @ptrCast(original_bytes.?);
    if (cross_scene != 0) {
        if (text) |value| {
            const address = @intFromPtr(value);
            const length = @as(*const i32, @ptrFromInt(address + 16)).*;
            const chars: [*]const u16 = @ptrFromInt(address + 20);
            const expected = std.unicode.utf8ToUtf16LeStringLiteral("SameMapTeleport");
            if (length == expected.len and std.mem.eql(u16, chars[0..expected.len], expected)) {
                const replacement = string_new(switch (cross_scene) {
                    100 => "MapTeleport:100",
                    101 => "MapTeleport:101",
                    200 => "MapTeleport:200",
                    else => return original(this, text, method),
                });
                return original(this, replacement, method);
            }
        }
    }
    return original(this, text, method);
}

fn enabled(_: Ptr, _: ?Ptr) callconv(.c) bool {
    return handling_click;
}

fn update(this: Ptr, dt: f32, method: ?Ptr) callconv(.c) void {
    const original: Update = @ptrCast(original_update.?);
    original(this, dt, method);
    const down: *const fn (i32, ?Ptr) callconv(.c) bool = @ptrFromInt(base + 0xdd9a380);
    const button_down = down(1, null);
    const fresh_click = button_down and !last_button_down;
    last_button_down = button_down;
    if (!fresh_click) return;
    const address = @intFromPtr(this);
    const data = @as(*const ?Ptr, @ptrFromInt(address + 0x1378)).* orelse return;
    const scene = @as(*const i32, @ptrFromInt(@intFromPtr(data) + 0x18)).*;
    const get_manager: *const fn (?Ptr) callconv(.c) ?Ptr = @ptrFromInt(base + 0x6b2b6b0);
    const manager = get_manager(null) orelse return;
    const get_scene: *const fn (Ptr, ?Ptr) callconv(.c) i32 = @ptrFromInt(base + 0x6bd10d0);
    if (scene != 100 and scene != 101 and scene != 200) return;
    if (@as(*const u8, @ptrFromInt(address + 0x1590)).* != 0) return;
    var mouse: Vector3 = undefined;
    const position: *const fn (*Vector3, ?Ptr) callconv(.c) void = @ptrFromInt(base + 0xdd9acf0);
    position(&mouse, null);
    const xy: u64 = @bitCast([2]f32{ mouse.x, mouse.y });
    const content: *const fn (Ptr, u64, ?Ptr) callconv(.c) bool = @ptrFromInt(base + 0x3767c60);
    if (!content(this, xy, null)) return;
    const teleport: *const fn (Ptr, u64, ?Ptr) callconv(.c) bool = @ptrFromInt(base + 0x37606a0);
    handling_click = true;
    cross_scene = if (scene != get_scene(manager, null)) scene else 0;
    defer {
        cross_scene = 0;
        handling_click = false;
    }
    _ = teleport(this, xy, null);
}

pub fn install(module_base: usize) !void {
    base = module_base;
    const module: *winapi.HMODULE = @ptrFromInt(base);
    string_new = @ptrCast(winapi.GetProcAddress(module, "il2cpp_string_new") orelse return error.MissingStringFactory);
    handle_new = @ptrCast(winapi.GetProcAddress(module, "il2cpp_gchandle_new") orelse return error.MissingGcHandle);
    handle_get = @ptrCast(winapi.GetProcAddress(module, "il2cpp_gchandle_get_target") orelse return error.MissingGcHandle);
    handle_free = @ptrCast(winapi.GetProcAddress(module, "il2cpp_gchandle_free") orelse return error.MissingGcHandle);
    write_barrier = @ptrCast(winapi.GetProcAddress(module, "il2cpp_gc_wbarrier_set_field") orelse return error.MissingGcHandle);
    object_class = @ptrCast(winapi.GetProcAddress(module, "il2cpp_object_get_class") orelse return error.MissingGcHandle);
    object_new = @ptrCast(winapi.GetProcAddress(module, "il2cpp_object_new") orelse return error.MissingGcHandle);
    array_new = @ptrCast(winapi.GetProcAddress(module, "il2cpp_array_new") orelse return error.MissingGcHandle);
    class_name = @ptrCast(winapi.GetProcAddress(module, "il2cpp_class_get_name") orelse return error.MissingGcHandle);
    for ([_]struct { rva: usize, prefix: []const u8 }{
        .{ .rva = 0x37606a0, .prefix = &.{ 0x4c, 0x89, 0x44, 0x24, 0x18, 0x55, 0x57 } },
        .{ .rva = 0x3767c60, .prefix = &.{ 0x4c, 0x89, 0x44, 0x24, 0x18, 0x57 } },
        .{ .rva = 0x374d080, .prefix = &.{ 0x40, 0x53, 0x48, 0x83, 0xec, 0x20, 0x80, 0x3d, 0xe2, 0xe3, 0xf2, 0x0e, 0x00, 0x48, 0x8b, 0xd9 } },
        .{ .rva = 0x37607ba, .prefix = &.{ 0xe8, 0xc1, 0xc8, 0xfe, 0xff, 0x84, 0xc0, 0x0f, 0x84, 0x74, 0x04, 0x00, 0x00 } },
        .{ .rva = 0x3767e00, .prefix = &.{ 0x40, 0x53, 0x48, 0x83, 0xec, 0x20 } },
    }) |entry| {
        const bytes: [*]const u8 = @ptrFromInt(base + entry.rva);
        if (!std.mem.eql(u8, bytes[0..entry.prefix.len], entry.prefix)) return error.UnsupportedMapClient;
    }
    const update_target: Ptr = @ptrFromInt(base + 0x376b820);
    const enabled_target: Ptr = @ptrFromInt(base + 0x374d080);
    const bytes_target: Ptr = @ptrFromInt(base + 0xc86cf70);
    const player_update_target: Ptr = @ptrFromInt(base + 0x53f8470);
    if (MH_CreateHook(update_target, &update, &original_update) != 0 or
        MH_CreateHook(enabled_target, &enabled, &original_enabled) != 0 or
        MH_CreateHook(bytes_target, &commandBytes, &original_bytes) != 0 or
        MH_CreateHook(player_update_target, &playerUpdate, &original_player_update) != 0 or
        MH_EnableHook(player_update_target) != 0 or
        MH_EnableHook(bytes_target) != 0 or MH_EnableHook(enabled_target) != 0 or MH_EnableHook(update_target) != 0)
        return error.MapTeleportHookFailed;
    std.log.info("right-click map teleport enabled", .{});
}
