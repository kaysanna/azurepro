const std = @import("std");
const winapi = @import("winapi.zig");
const interceptor = @import("interceptor.zig");
const en_patch = @import("en_patch");
const config = @import("jp_options.zig").config;
extern "kernel32" fn SetStdHandle(u32, ?*anyopaque) callconv(.winapi) i32;
const diagnostics = @import("debug.zig");
pub const std_options: std.Options = .{ .log_level = .info, .logFn = diagnostics.log };

const String = opaque {
    var utf8: *const fn ([*:0]const u8) callconv(.c) *String = undefined;
    var utf16: *const fn ([*]align(1) const u16, i32) callconv(.c) *String = undefined;
    pub fn fromUtf16(text: []align(1) const u16) *String {
        return utf16(text.ptr, @intCast(text.len));
    }
    pub fn slice(self: *String) []const u16 {
        const address = @intFromPtr(self);
        const length: *const i32 = @ptrFromInt(address + 16);
        const chars: [*]const u16 = @ptrFromInt(address + 20);
        return chars[0..@intCast(length.*)];
    }
};

fn apiUrl() callconv(.c) *String {
    return String.utf8(config.cdnsv_url);
}
fn logUrl() callconv(.c) *String {
    return String.utf8(config.logsv_url);
}
fn disabled() callconv(.c) bool {
    return false;
}
fn internalClient() callconv(.c) bool {
    return true;
}
fn standalonePlatform() callconv(.c) i32 {
    return 1;
}

extern fn MH_CreateHook(*anyopaque, *const anyopaque, *?*anyopaque) callconv(.winapi) i32;
extern fn MH_EnableHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;

var originalVersionSuccess: *const fn (*anyopaque, ?*anyopaque, ?*const anyopaque) callconv(.c) void = undefined;
var originalGetHostServerUrl: *const fn (?*const anyopaque) callconv(.c) ?*anyopaque = undefined;
var getAppVersion: *const fn (?*const anyopaque) callconv(.c) ?*String = undefined;
var initCacheVersion: *const fn (*String, bool, ?*const anyopaque) callconv(.c) void = undefined;
var setCdnUrl: *const fn (*String, ?*const anyopaque) callconv(.c) void = undefined;
var arrayNew: *const fn (*anyopaque, usize) callconv(.c) ?*anyopaque = undefined;
var objectClass: *const fn (*anyopaque) callconv(.c) ?*anyopaque = undefined;
var setManagedField: *const fn (*anyopaque, *?*anyopaque, ?*anyopaque) callconv(.c) void = undefined;
var initializedResourceCache = std.atomic.Value(bool).init(false);
var loggedResourceHost = std.atomic.Value(bool).init(false);

fn managedPointer(object: *anyopaque, offset: usize) ?*anyopaque {
    const field: *const ?*anyopaque = @ptrFromInt(@intFromPtr(object) + offset);
    return field.*;
}

fn onVersionSuccess(state: *anyopaque, response: ?*anyopaque, method: ?*const anyopaque) callconv(.c) void {
    const fsm_info_data = managedPointer(state, 0x18);
    const game_config = if (fsm_info_data) |info| managedPointer(info, 0x48) else null;
    const options = if (game_config) |game| managedPointer(game, 0x30) else null;
    if (options) |launch_options| {
        const address = @intFromPtr(launch_options);
        const use_hot_update: *u8 = @ptrFromInt(address + 0x42);
        const custom_hot_update_version: *?*anyopaque = @ptrFromInt(address + 0x50);
        if (custom_hot_update_version.* != null) setManagedField(launch_options, custom_hot_update_version, null);
        use_hot_update.* = 1;
        std.log.info("Official resource hot updates enabled", .{});
    }
    originalVersionSuccess(state, response, method);
}

fn hostCount(hosts: *anyopaque) usize {
    return @as(*const usize, @ptrFromInt(@intFromPtr(hosts) + 0x18)).*;
}

fn firstHost(url: [:0]const u8, method: ?*const anyopaque) ?*anyopaque {
    setCdnUrl(String.utf8(url), null);
    const hosts = originalGetHostServerUrl(method) orelse return null;
    return if (hostCount(hosts) == 0) null else managedPointer(hosts, 0x20);
}

fn hostsWithBackup(hosts: ?*anyopaque, backup: ?*anyopaque) ?*anyopaque {
    const current = hosts orelse return null;
    const extra = backup orelse return current;
    if (hostCount(current) != 1) return current;
    const first = managedPointer(current, 0x20) orelse return current;
    const class = objectClass(first) orelse return current;
    const both = arrayNew(class, 2) orelse return current;
    for ([_]*anyopaque{ first, extra }, 0..) |host, index|
        setManagedField(both, @ptrFromInt(@intFromPtr(both) + 0x20 + index * 8), host);
    return both;
}

fn getHostServerUrl(method: ?*const anyopaque) callconv(.c) ?*anyopaque {
    if (getAppVersion(null)) |app_version| {
        if (!initializedResourceCache.swap(true, .monotonic)) {
            initCacheVersion(app_version, true, null);
            std.log.info("Official resource cache key initialized", .{});
        }
    }
    const backup = if (config.backup_resource_url) |url| firstHost(url, method) else null;
    setCdnUrl(String.utf8(config.resource_url), null);
    const hosts = hostsWithBackup(originalGetHostServerUrl(method), backup);
    if (!loggedResourceHost.swap(true, .monotonic)) std.log.info("Official resource CDN hosts initialized: {d}", .{if (hosts) |list| hostCount(list) else 0});
    return hosts;
}

fn initialize(base: usize) !void {
    try @import("jp_compatibility.zig").verify(base);
    try @import("jp_sdk.zig").verify(base);
    try @import("jp_combat_clock.zig").verify(base);
    const module: *winapi.HMODULE = @ptrFromInt(base);
    String.utf8 = @ptrCast(winapi.GetProcAddress(module, "il2cpp_string_new") orelse return error.MissingStringFactory);
    String.utf16 = @ptrCast(winapi.GetProcAddress(module, "il2cpp_string_new_utf16") orelse return error.MissingStringFactory);
    setManagedField = @ptrCast(winapi.GetProcAddress(module, "il2cpp_gc_wbarrier_set_field") orelse return error.MissingWriteBarrier);
    arrayNew = @ptrCast(winapi.GetProcAddress(module, "il2cpp_array_new") orelse return error.MissingArrayFactory);
    objectClass = @ptrCast(winapi.GetProcAddress(module, "il2cpp_object_get_class") orelse return error.MissingObjectClass);
    getAppVersion = @ptrFromInt(base + 0x7549bf0);
    initCacheVersion = @ptrFromInt(base + 0xe0dabd0);
    setCdnUrl = @ptrFromInt(base + 0x7548600);
    try interceptor.replace(base + 0x7549b50, apiUrl);
    try interceptor.replace(base + 0x75446c0, logUrl);
    try interceptor.replace(base + 0x75440e0, disabled);
    try interceptor.replace(base + 0x7542b80, disabled);
    try interceptor.replace(base + 0x7544140, internalClient);
    try interceptor.replace(base + 0x75447d0, standalonePlatform);
    const picker: [*]const u8 = @ptrFromInt(base + 0x75227d0);
    if (!std.mem.eql(u8, picker[0..11], &.{ 0x48, 0x83, 0xec, 0x28, 0x33, 0xc9, 0xe8, 0x55, 0x7b, 0x02, 0x00 }))
        return error.UnsupportedVersionPicker;
    try interceptor.replace(base + 0x75227d0, disabled);
    try interceptor.replaceRaw(base + 0x7508fa0, @ptrFromInt(base + 0x7508410));
    try interceptor.replaceRaw(base + 0x7508c40, @ptrFromInt(base + 0x75082d0));
    try @import("jp_sdk.zig").init(base, config.resource_url);
    if (config.english_translation) {
        _ = try en_patch.install(module, .{
            .language_toggle_key = config.language_toggle_key,
            .english_font = config.english_font,
        });
    }
    try @import("jp_settings.zig").init();
    try @import("jp_hotfix.zig").install(base);
    const version_success: *anyopaque = @ptrFromInt(base + 0x6f4e1d0);
    var trampoline: ?*anyopaque = null;
    if (MH_CreateHook(version_success, &onVersionSuccess, &trampoline) != 0) return error.ResourceVersionHookFailed;
    errdefer _ = MH_RemoveHook(version_success);
    originalVersionSuccess = @ptrCast(trampoline orelse return error.ResourceVersionHookFailed);
    if (MH_EnableHook(version_success) != 0) return error.ResourceVersionHookFailed;
    const host_url: *anyopaque = @ptrFromInt(base + 0x7547930);
    trampoline = null;
    if (MH_CreateHook(host_url, &getHostServerUrl, &trampoline) != 0) return error.ResourceHostHookFailed;
    errdefer _ = MH_RemoveHook(host_url);
    originalGetHostServerUrl = @ptrCast(trampoline orelse return error.ResourceHostHookFailed);
    if (MH_EnableHook(host_url) != 0) return error.ResourceHostHookFailed;
    try @import("jp_map_teleport.zig").install(base);
    try @import("jp_experimental_core.zig").install(
        base,
        config.experimental_core_path,
        config.experimental_core_sha256,
        config.experimental_vstrings_path,
        config.experimental_vstrings_sha256,
    );
    try @import("jp_wardrobe.zig").install(base);
    if (config.disable_close_camera_fade) try @import("jp_camera_fade.zig").install(base);
    try @import("jp_pet_stats.zig").install(base);
    try @import("jp_mount.zig").install(base);
    try @import("jp_energy.zig").install(base);
    try @import("jp_weakness.zig").install(base);
    try @import("jp_shield_expiry.zig").install(base);
    try @import("jp_freeplay_material.zig").install(base);
    try @import("jp_endgame.zig").install(base);
    try @import("jp_missing_floor.zig").install(base);
    try @import("jp_combat_clock.zig").install(base);
}

pub fn main(init: std.process.Init) u8 {
    winapi.FreeConsole();
    for ([_]u32{ 0xffff_fff5, 0xffff_fff4 }) |stream| _ = SetStdHandle(stream, null);
    diagnostics.init(init.io, init.environ_map.get("AZUREPRO_LOG_FILE"));
    std.log.info("Starting official JP bootstrap: game 1.0.100.26 / resource 35166676", .{});
    const unity = winapi.LoadLibraryA("UnityPlayer.dll") orelse std.process.fatal("UnityPlayer.dll is missing", .{});
    const assembly = winapi.LoadLibraryA("GameAssembly.dll") orelse std.process.fatal("GameAssembly.dll is missing", .{});
    initialize(@intFromPtr(assembly)) catch |err| std.process.fatal("JP client initialization failed: {t}", .{err});
    @import("jp_input.zig").init(unity) catch |err| std.process.fatal("JP keyboard compatibility initialization failed: {t}", .{err});
    @import("jp_exe_name.zig").init(unity) catch |err| std.process.fatal("JP data folder lookup initialization failed: {t}", .{err});
    const unity_main: *const fn (*winapi.HMODULE, ?*winapi.HMODULE, winapi.LPWSTR, i32) callconv(.c) void =
        @ptrCast(winapi.GetProcAddress(unity, "UnityMain") orelse std.process.fatal("UnityMain is missing", .{}));
    std.log.info("JP hooks initialized; entering Unity", .{});
    unity_main(winapi.GetModuleHandleA(null).?, null, winapi.GetCommandLineW(), 1);
    std.log.info("UnityMain returned", .{});
    return 0;
}
