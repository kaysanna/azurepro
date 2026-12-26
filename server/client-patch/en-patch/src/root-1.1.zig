//! The English patch as a library, for a launcher that starts the game itself.
//!
//! A launcher adds this package as a dependency, imports it as `en_patch`, and calls `install`
//! once GameAssembly.dll is loaded and before the game runs. The same code is what the
//! azur-en-patch.dll (proxy-jp.zig) installs when loaded into the client; if both are
//! present in one process, only the first of them translates.
//!
//! The package brings MinHook with it: `install` initializes it, and a launcher that links
//! this package can declare the `MH_*` functions `extern` for hooks of its own.
const std = @import("std");
const winapi = @import("winapi.zig");
const catalog_jp = @import("english-jp.zig");
const ui = @import("ui_english.zig");

extern fn MH_CreateHook(*anyopaque, *const anyopaque, *?*anyopaque) callconv(.winapi) i32;
extern fn MH_EnableHook(?*anyopaque) callconv(.winapi) i32;

/// The language switch: `isEnglish`, and the game window while it has focus.
pub const language = @import("jp_language.zig");
/// Hiding the UID the game draws beside its connection indicator. Separate from the text:
/// call `uid.install` after the hook library is initialized.
/// The compiled translations of the JP client.
pub const catalog = catalog_jp;
/// Checks that the client is the revision whose text functions this package knows.
pub const verify = @import("text_compatibility.zig").verify;

/// The older CB2 client: its catalog and its text hooks, for a launcher that still hosts it.
pub const cb2 = struct {
    pub const catalog = @import("english.zig");
    pub const Hooks = ui.Hooks;
};

pub const Options = struct {
    /// Windows virtual-key code that switches between English and Japanese text while the
    /// game runs (0x78 is F9; 0 turns the hotkey off).
    language_toggle_key: u32 = 0x78,
    /// Draw English text with the font embedded from assets/fonts.
    english_font: bool = true,
    /// Display font; default keeps the build's -Dfont choice.
    font: @import("display_options.zig").Font = .default,
    /// A font installed in Windows to draw English text with in place of `font`: its file,
    /// and the names it may go by, likeliest first with `|` between them, as UTF-8. If the
    /// file cannot be used, `font` is drawn.
    font_file: []const u8 = "",
    font_name: []const u8 = "",
    /// A mark shown in place of the client's test-build notice (the line the game draws
    /// along the bottom of the screen while the server leaves that notice on): its text in
    /// the bottom right corner while English is shown, nothing with Japanese on. Without
    /// one, the notice is translated like any other text.
    notice_mark: ?NoticeMark = null,
};

pub const NoticeMark = ui.NoticeMark;

pub const InstallError = error{ UnsupportedClient, MissingStringFactory, NativeTextHookFailed, LanguageHookFailed };

const String = opaque {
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

const table_memory = @import("jp_table_memory.zig");
const TableTextFn = *const fn (?*String, i64, ?*anyopaque) callconv(.c) ?*String;

var original_table_text: ?*anyopaque = null;
/// TableMgr.GetLangValue: table text is translated before the game fills in its placeholders.
/// What is given English is remembered, to find its Japanese again after a switch.
///
/// The game also asks for text that has no table: a blank text reference has no group at all,
/// and the game answers it with an empty string. The shop's purchase popup does this for the
/// "special description" of anything that is not an ordinary item, such as an Anima. Reading
/// the missing group here crashed the game, so such a request is passed through untouched.
fn tableText(group: ?*String, key: i64, method: ?*anyopaque) callconv(.c) ?*String {
    const original: TableTextFn = @ptrCast(original_table_text.?);
    const text = original(group, key, method);
    if (!language.isEnglish()) return text;
    const table = (group orelse return text).slice();
    const source = (text orelse return text).slice();
    var buffer: [128]u16 = undefined;
    if (catalog_jp.tableTextAt(table, key, source, &buffer)) |replacement| {
        table_memory.remember(table, key, replacement);
        return String.fromUtf16(replacement);
    }
    return text;
}

/// Reads a remembered table entry again, for `table_memory.japaneseFor`. Main thread only.
fn tableFetch(group: []const u16, key: i64, japanese: []u16, english: []u16) ?table_memory.Texts {
    const original: TableTextFn = @ptrCast(original_table_text orelse return null);
    const source = (original(String.fromUtf16(group), key, null) orelse return null).slice();
    if (source.len > japanese.len) return null;
    @memcpy(japanese[0..source.len], source);
    var buffer: [128]u16 = undefined;
    const made = catalog_jp.tableTextAt(group, key, source, &buffer) orelse return null;
    if (made.len > english.len) return null;
    for (made, 0..) |unit, i| english[i] = unit;
    return .{ .japanese = japanese[0..source.len], .english = english[0..made.len] };
}

fn tableJapanese(shown: []const u16, buffer: []u16) ?[]const u16 {
    return table_memory.japaneseFor(shown, buffer, &tableFetch);
}

/// Installs the English text, font and language switch into the JP client whose
/// GameAssembly.dll is `module`. Returns false, having changed nothing, when another copy in
/// this process (a launcher or the proxy DLL) is already translating.
pub fn install(module: *winapi.HMODULE, options: Options) InstallError!bool {
    const base = @intFromPtr(module);
    try verify(base);
    if (!@import("english_claim.zig").claim()) return false;
    String.utf16 = @ptrCast(winapi.GetProcAddress(module, "il2cpp_string_new_utf16") orelse return error.MissingStringFactory);
    ui.table_japanese = &tableJapanese;
    ui.setNoticeMark(options.notice_mark);
    language.init(options.language_toggle_key);
    if (options.english_font) {
        @import("jp_font.zig").select(options.font);
        @import("jp_font.zig").useWindowsFont(options.font_file, options.font_name);
        @import("jp_font.zig").init(module);
    }
    try ui.HooksJP(String).init(base);
    const target: *anyopaque = @ptrFromInt(base + 0x6333ca0);
    if (MH_CreateHook(target, &tableText, &original_table_text) != 0 or MH_EnableHook(target) != 0)
        return error.LanguageHookFailed;
    return true;
}
