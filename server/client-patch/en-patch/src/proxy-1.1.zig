//! English text and font for the JP client, as a DLL loaded by a separate DLL loader.
//!
//! Built as `azur-en-patch.dll`. A loader must load it into the game process.
//! It retains the version.dll forwarding exports for compatibility and, once
//! GameAssembly.dll is in memory, installs the patch (root.zig), the same one a launcher
//! installs when it hosts this package.
//!
//! It changes nothing else: the game executable, login, server addresses and settings are
//! left alone. It does nothing at all on a client revision other than the one
//! text_compatibility.zig recognises. Progress is written to azur-en-patch.log beside the
//! game executable.
const std = @import("std");
const winapi = @import("winapi.zig");
const patch = @import("root-1.1.zig");
const display = @import("display_options.zig");
const status = @import("hook_status.zig");

/// The options in config.zon, read when the DLL is built.
const Config = struct {
    /// Windows virtual-key code that switches between English and Japanese text while the
    /// game runs (0x78 is F9; 0 turns the hotkey off).
    language_toggle_key: u32 = 0x78,
    /// Draw English text with the font embedded from assets/fonts.
    english_font: bool = true,
};
const config: Config = @import("config.zon");

extern "kernel32" fn CreateThread(?*anyopaque, usize, *const fn (?*anyopaque) callconv(.winapi) u32, ?*anyopaque, u32, ?*u32) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn CloseHandle(*anyopaque) callconv(.winapi) i32;
extern "kernel32" fn DisableThreadLibraryCalls(*anyopaque) callconv(.winapi) i32;
extern "kernel32" fn GetSystemDirectoryW([*]u16, u32) callconv(.winapi) u32;
extern "kernel32" fn LoadLibraryW([*:0]const u16) callconv(.winapi) ?*winapi.HMODULE;
extern "kernel32" fn GetModuleFileNameW(?*anyopaque, [*]u16, u32) callconv(.winapi) u32;
extern "c" fn _wfopen([*:0]const u16, [*:0]const u16) ?*anyopaque;
extern "c" fn fwrite([*]const u8, usize, usize, *anyopaque) usize;
extern "c" fn fread([*]u8, usize, usize, *anyopaque) usize;
extern "c" fn fclose(*anyopaque) i32;

// ---------------------------------------------------------------- version.dll forwarding

const forwarded = [_][:0]const u8{
    "GetFileVersionInfoA",        "GetFileVersionInfoByHandle", "GetFileVersionInfoExA",
    "GetFileVersionInfoExW",      "GetFileVersionInfoSizeA",    "GetFileVersionInfoSizeExA",
    "GetFileVersionInfoSizeExW",  "GetFileVersionInfoSizeW",    "GetFileVersionInfoW",
    "VerFindFileA",               "VerFindFileW",               "VerInstallFileA",
    "VerInstallFileW",            "VerLanguageNameA",           "VerLanguageNameW",
    "VerQueryValueA",             "VerQueryValueW",
};

/// Addresses of the real functions, filled in when the DLL is loaded. Exported so the
/// forwarding stubs below can name it from assembly.
export var azur_en_patch_version_targets: [forwarded.len]usize = @splat(0);

fn Forward(comptime index: usize) type {
    return struct {
        fn stub() callconv(.naked) noreturn {
            asm volatile (std.fmt.comptimePrint("jmpq *azur_en_patch_version_targets+{d}(%%rip)", .{index * 8}));
        }
    };
}

comptime {
    for (forwarded, 0..) |name, index| @export(&Forward(index).stub, .{ .name = name });
}

fn loadRealVersionDll() bool {
    const utf16 = std.unicode.utf8ToUtf16LeStringLiteral;
    var path: [300:0]u16 = undefined;
    const length = GetSystemDirectoryW(&path, 260);
    if (length == 0 or length >= 260) return false;
    const name = utf16("\\version.dll");
    @memcpy(path[length..][0..name.len], name);
    path[length + name.len] = 0;
    const real = LoadLibraryW(&path) orelse return false;
    for (forwarded, 0..) |function, index| {
        azur_en_patch_version_targets[index] = @intFromPtr(winapi.GetProcAddress(real, function) orelse return false);
    }
    return true;
}

// ---------------------------------------------------------------- the patch

var log_path: [600:0]u16 = undefined;
var log_ready = false;

fn log(comptime format: []const u8, args: anytype) void {
    if (!log_ready) return;
    var buffer: [300]u8 = undefined;
    const line = std.fmt.bufPrint(&buffer, format ++ "\r\n", args) catch return;
    const file = _wfopen(&log_path, std.unicode.utf8ToUtf16LeStringLiteral("ab")) orelse return;
    defer _ = fclose(file);
    _ = fwrite(line.ptr, 1, line.len, file);
}

var own_module: ?*anyopaque = null;

fn readDisplayOptions() display.Options {
    var path: [600:0]u16 = undefined;
    const length = GetModuleFileNameW(own_module, &path, 512);
    if (length == 0 or length >= 512) return .{};
    var directory: usize = length;
    while (directory > 0 and path[directory - 1] != '\\') directory -= 1;
    const name = std.unicode.utf8ToUtf16LeStringLiteral("azur-en-patch.ini");
    @memcpy(path[directory..][0..name.len], name);
    path[directory + name.len] = 0;
    const file = _wfopen(&path, std.unicode.utf8ToUtf16LeStringLiteral("rb")) orelse return .{};
    defer _ = fclose(file);
    var data: [4096]u8 = undefined;
    const count = fread(&data, 1, data.len, file);
    return display.parse(data[0..count]);
}

fn install(module: *winapi.HMODULE, options: display.Options) !void {
    const installed = try patch.install(module, .{
        .language_toggle_key = options.hotkey(config.language_toggle_key),
        .english_font = config.english_font,
        .font = options.font,
        .font_file = options.font_file.slice(),
        .font_name = options.font_name.slice(),
    });
    if (!installed) return error.LauncherAlreadyTranslating;
}

fn start(_: ?*anyopaque) callconv(.winapi) u32 {
    status.init(own_module);
    const options = readDisplayOptions();
    log("Runtime options: language switch key 0x{x}; font {s}{s}", .{
        options.hotkey(config.language_toggle_key),                                 @tagName(options.font),
        if (options.font_file.len > 0) ", or a font installed in Windows" else "",
    });
    // The game loads GameAssembly.dll a moment after this DLL. Asking for it waits for the
    // loader, so the hooks go in as soon as its code is mapped, before the game runs any of it.
    var waited: u32 = 0;
    const module = while (waited < 300_000) : (waited += 2) {
        if (winapi.GetModuleHandleA("GameAssembly.dll")) |found| break found;
        winapi.Sleep(2);
    } else {
        status.fail("GameAssemblyTimeout");
        log("not installed: GameAssembly.dll did not load within five minutes", .{});
        return 0;
    };
    install(module, options) catch |err| {
        status.fail(@errorName(err));
        log("not installed: {t} (the game is left as it is)", .{err});
        return 0;
    };
    status.ready();
    log("English text hooks installed after {d} ms; language switch key 0x{x} (0 is off), English font {s}", .{
        waited, options.hotkey(config.language_toggle_key), if (config.english_font) "on" else "off",
    });
    return 0;
}

pub fn DllMain(instance: std.os.windows.HINSTANCE, reason: std.os.windows.DWORD, _: std.os.windows.LPVOID) callconv(.winapi) std.os.windows.BOOL {
    const process_attach = 1;
    if (reason != process_attach) return .TRUE;
    own_module = @ptrCast(instance);
    _ = DisableThreadLibraryCalls(instance);
    if (!loadRealVersionDll()) return .FALSE; // without the real functions the game could not run

    var exe: [512]u16 = undefined;
    const length = GetModuleFileNameW(null, &exe, exe.len);
    if (length > 0 and length < exe.len) {
        var directory: usize = length;
        while (directory > 0 and exe[directory - 1] != '\\') directory -= 1;
        const name = std.unicode.utf8ToUtf16LeStringLiteral("azur-en-patch.log");
        @memcpy(log_path[0..directory], exe[0..directory]);
        @memcpy(log_path[directory..][0..name.len], name);
        log_path[directory + name.len] = 0;
        log_ready = true;
    }
    if (CreateThread(null, 0, &start, null, 0, null)) |thread| _ = CloseHandle(thread);
    return .TRUE;
}
