const std = @import("std");
const winapi = @import("winapi.zig");
const names = @import("jp_hotfix_names.zig").rows;

const Ptr = ?*anyopaque;
extern fn MH_CreateHook(*anyopaque, *const anyopaque, *Ptr) callconv(.winapi) i32;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_EnableHook(*anyopaque) callconv(.winapi) i32;
extern "kernel32" fn TlsGetValue(u32) callconv(.winapi) Ptr;
extern "kernel32" fn VirtualAlloc(Ptr, usize, u32, u32) callconv(.winapi) Ptr;

const load_rva = 0xc5d4870;
const load_step_rva = 0x751d330;
const switch_rva = 0x10693f0;
const execute_rva = 0x10911d7;
const push_frame_rva = 0x10a4ddc;
const thread_slot_rva = 0x126e9610;
const bridge_first_rva = 0x10c0000;
const bridge_last_rva = 0x13a0000;
const main_assembly = "Assembly-CSharp";
const thunk_size = 48;

const Entry = struct { rva: u32, hook: *const anyopaque, original: *Ptr, name: usize };
const Load = *const fn (Ptr, Ptr, Ptr, Ptr, Ptr) callconv(.winapi) i32;
const Step = *const fn (*anyopaque, Ptr) callconv(.winapi) void;

var base: usize = 0;
var entries: [256]Entry = undefined;
var count: usize = 0;
const Added = struct { class: []const u8, method: []const u8, parameters: u8, hook: *const anyopaque, original: *Ptr };
var added: [16]Added = undefined;
var added_count: usize = 0;
var original_load: Ptr = null;
var original_step: Ptr = null;
var thunks: []u8 = &.{};
threadlocal var loading_main = false;

fn api(comptime T: type, name: [*:0]const u8) T {
    return @ptrCast(winapi.GetProcAddress(@ptrFromInt(base), name).?);
}

fn field(comptime T: type, object: *const anyopaque, offset: usize) T {
    return @as(*align(1) const T, @ptrFromInt(@intFromPtr(object) + offset)).*;
}

fn set(comptime T: type, object: *anyopaque, offset: usize, value: T) void {
    @as(*align(1) T, @ptrFromInt(@intFromPtr(object) + offset)).* = value;
}

pub fn install(module: usize) !void {
    const guards = .{
        .{ load_rva, "\x48\x89\x5c\x24\x08\x48\x89\x6c\x24\x10\x48\x89\x74\x24\x18\x57\x48\x83\xec\x20" },
        .{ switch_rva, "\x40\x53\x48\x83\xec\x20\xf6\x41\x53\x20\x48\x8b\xd9\x74\x0e\x48\xc7\x41\x58\x00\x00\x00\x00" },
        .{ execute_rva, "\x48\x8b\x0d\x32\x84\x65\x11\x8b\x09\xff\x15" },
        .{ push_frame_rva, "\x48\x63\x4b\x20\x48\x8b\x43\x18\x48\xc1\xe1\x06\x48\x03\xc1\xff\x43\x20" },
    };
    inline for (guards) |guard| {
        const bytes: [*]const u8 = @ptrFromInt(module + guard[0]);
        if (!std.mem.eql(u8, bytes[0..guard[1].len], guard[1])) return error.UnexpectedHotfixCode;
    }
    base = module;
    const memory = VirtualAlloc(null, (entries.len + added.len) * thunk_size, 0x3000, 0x40) orelse return error.HotfixMemoryFailed;
    thunks = @as([*]u8, @ptrCast(memory))[0 .. (entries.len + added.len) * thunk_size];
    const load_target: *anyopaque = @ptrFromInt(base + load_rva);
    const step_target: *anyopaque = @ptrFromInt(base + load_step_rva);
    if (MH_CreateHook(load_target, &load, &original_load) != 0) return error.HotfixHookFailed;
    errdefer _ = MH_RemoveHook(load_target);
    if (MH_CreateHook(step_target, &step, &original_step) != 0) return error.HotfixHookFailed;
    errdefer _ = MH_RemoveHook(step_target);
    if (MH_EnableHook(load_target) != 0 or MH_EnableHook(step_target) != 0) return error.HotfixHookFailed;
}

pub fn create(target: *anyopaque, hook: *const anyopaque, original: anytype) i32 {
    const status = MH_CreateHook(target, hook, @ptrCast(original));
    if (status != 0 or base == 0 or @intFromPtr(target) < base) return status;
    const rva = @intFromPtr(target) - base;
    for (names, 0..) |row, index| {
        if (row.rva != rva or count == entries.len) continue;
        entries[count] = .{ .rva = row.rva, .hook = hook, .original = @ptrCast(original), .name = index };
        count += 1;
        break;
    }
    return status;
}

pub fn createNew(comptime class: []const u8, comptime method: []const u8, parameters: u8, hook: *const anyopaque, original: *Ptr) void {
    if (added_count == added.len) return;
    added[added_count] = .{ .class = class, .method = method, .parameters = parameters, .hook = hook, .original = original };
    added_count += 1;
}

fn step(state: *anyopaque, method: Ptr) callconv(.winapi) void {
    const previous = loading_main;
    defer loading_main = previous;
    loading_main = isMain(field(Ptr, state, 0x20));
    @as(Step, @ptrCast(original_step.?))(state, method);
}

fn isMain(string: Ptr) bool {
    const text = string orelse return false;
    const length = field(i32, text, 0x10);
    if (length < main_assembly.len) return false;
    const chars: [*]align(1) const u16 = @ptrFromInt(@intFromPtr(text) + 0x14);
    for (main_assembly, 0..) |expected, index| if (chars[index] != expected) return false;
    return length == main_assembly.len or chars[main_assembly.len] == '.';
}

fn load(a: Ptr, b: Ptr, c: Ptr, d: Ptr, method: Ptr) callconv(.winapi) i32 {
    const result = @as(Load, @ptrCast(original_load.?))(a, b, c, d, method);
    if (result == 0 and loading_main) attach();
    return result;
}

fn findClass(image_name: []const u8, namespace: [*:0]const u8, path: []const u8) Ptr {
    const domain = api(*const fn () callconv(.c) Ptr, "il2cpp_domain_get")();
    var total: usize = 0;
    const list = api(*const fn (Ptr, *usize) callconv(.c) [*]Ptr, "il2cpp_domain_get_assemblies")(domain, &total);
    const get_image = api(*const fn (Ptr) callconv(.c) Ptr, "il2cpp_assembly_get_image");
    const get_name = api(*const fn (Ptr) callconv(.c) [*:0]const u8, "il2cpp_image_get_name");
    const from_name = api(*const fn (Ptr, [*:0]const u8, [*:0]const u8) callconv(.c) Ptr, "il2cpp_class_from_name");
    const nested = api(*const fn (Ptr, *Ptr) callconv(.c) Ptr, "il2cpp_class_get_nested_types");
    for (list[0..total]) |assembly| {
        const image = get_image(assembly);
        if (!std.mem.eql(u8, std.mem.span(get_name(image)), image_name)) continue;
        var parts = std.mem.splitScalar(u8, path, '/');
        var buffer: [256]u8 = undefined;
        const first = std.fmt.bufPrintZ(&buffer, "{s}", .{parts.first()}) catch return null;
        var class = from_name(image, namespace, first.ptr) orelse return null;
        while (parts.next()) |part| {
            var iterator: Ptr = null;
            class = while (nested(class, &iterator)) |inner| {
                if (std.mem.eql(u8, className(inner), part)) break inner;
            } else return null;
        }
        return class;
    }
    return null;
}

fn className(class: *const anyopaque) []const u8 {
    return std.mem.span(api(*const fn (*const anyopaque) callconv(.c) [*:0]const u8, "il2cpp_class_get_name")(class));
}

fn attach() void {
    locateFields();
    var attached: usize = 0;
    for (entries[0..count], 0..) |entry, index| {
        const row = names[entry.name];
        const class = findClass(row.image, row.namespace, row.class) orelse {
            std.log.warn("Hotfix class missing: {s}", .{row.class});
            continue;
        };
        const method = findMethod(class, row.method, row.parameters, row.types) orelse {
            std.log.warn("Hotfix function missing: {s}.{s}", .{ row.class, row.method });
            continue;
        };
        attached += @intFromBool(redirect(method, thunks[index * thunk_size ..][0..thunk_size], entry.hook, entry.original));
    }
    std.log.info("Hotfix functions attached: {d} of {d} hooks", .{ attached, count });
    for (added[0..added_count], 0..) |entry, index| {
        const slot = thunks[(entries.len + index) * thunk_size ..][0..thunk_size];
        const class = findClass("Assembly-CSharp.dll", "Lens.Gameplay.Modules.BigWorld", entry.class);
        const method = if (class) |c| findMethod(c, entry.method, entry.parameters, "") else null;
        const done = if (method) |m| redirect(m, slot, entry.hook, entry.original) else false;
        if (done) {
            std.log.info("Hotfix function added: {s}.{s}", .{ entry.class, entry.method });
        } else std.log.warn("Hotfix function not added: {s}.{s}", .{ entry.class, entry.method });
    }
}

fn findMethod(class: *anyopaque, name: []const u8, parameters: u8, types: []const u8) Ptr {
    const next_method = api(*const fn (Ptr, *Ptr) callconv(.c) Ptr, "il2cpp_class_get_methods");
    var iterator: Ptr = null;
    while (next_method(class, &iterator)) |candidate| {
        if (field(u8, candidate, 0x52) == parameters and
            std.mem.eql(u8, std.mem.span(field([*:0]const u8, candidate, 0x18)), name) and
            (types.len == 0 or sameTypes(candidate, types))) return candidate;
    }
    return null;
}

fn redirect(method: *anyopaque, code: *[thunk_size]u8, hook: *const anyopaque, original: *Ptr) bool {
    if (field(u8, method, 0x53) & 0x20 == 0) return false;
    const bridge = field(usize, method, 0x60);
    if (bridge == 0) return false;
    writeThunk(code, @intFromPtr(method), bridge, methodArgument(method));
    @atomicStore(Ptr, original, @ptrCast(code), .release);
    for ([_]usize{ 0, 8, 0x60, 0x68 }) |offset| set(usize, method, offset, @intFromPtr(hook));
    set(u8, method, 0x53, field(u8, method, 0x53) & ~@as(u8, 0x20));
    return true;
}

fn sameTypes(method: *anyopaque, types: []const u8) bool {
    const get_type = api(*const fn (Ptr, u32) callconv(.c) Ptr, "il2cpp_method_get_param");
    const from_type = api(*const fn (Ptr) callconv(.c) Ptr, "il2cpp_class_from_type");
    var expected = std.mem.splitScalar(u8, types, ',');
    var index: u32 = 0;
    while (expected.next()) |name| : (index += 1) {
        const class = from_type(get_type(method, index)) orelse return false;
        if (!std.mem.eql(u8, std.mem.trimEnd(u8, className(class), "&"), std.mem.trimEnd(u8, name, "&"))) return false;
    }
    return true;
}

fn methodArgument(method: *anyopaque) usize {
    const instance = api(*const fn (Ptr) callconv(.c) bool, "il2cpp_method_is_instance")(method);
    const result = api(*const fn (Ptr) callconv(.c) Ptr, "il2cpp_method_get_return_type")(method);
    const class = api(*const fn (Ptr) callconv(.c) Ptr, "il2cpp_class_from_type")(result);
    const is_value = api(*const fn (Ptr) callconv(.c) bool, "il2cpp_class_is_valuetype")(class);
    var alignment: u32 = 0;
    const size = if (is_value) api(*const fn (Ptr, *u32) callconv(.c) i32, "il2cpp_class_value_size")(class, &alignment) else 8;
    const hidden = switch (size) {
        0, 1, 2, 4, 8 => false,
        else => true,
    };
    return @as(usize, field(u8, method, 0x52)) + @intFromBool(instance) + @intFromBool(hidden);
}

fn writeThunk(code: *[thunk_size]u8, method: usize, bridge: usize, argument: usize) void {
    var writer: std.Io.Writer = .fixed(code);
    writer.writeAll(switch (argument) {
        0 => "\x48\xb9",
        1 => "\x48\xba",
        2 => "\x49\xb8",
        3 => "\x49\xb9",
        else => "\x48\xb8",
    }) catch unreachable;
    writer.writeInt(u64, method, .little) catch unreachable;
    if (argument >= 4) {
        writer.writeAll("\x48\x89\x84\x24") catch unreachable;
        writer.writeInt(u32, @intCast(0x28 + (argument - 4) * 8), .little) catch unreachable;
    }
    writer.writeAll("\x48\xb8") catch unreachable;
    writer.writeInt(u64, bridge, .little) catch unreachable;
    writer.writeAll("\xff\xe0") catch unreachable;
}

fn currentMethod(return_address: usize) Ptr {
    if (base == 0 or return_address < base + bridge_first_rva or return_address >= base + bridge_last_rva) return null;
    const slot = field(?*const u32, @ptrFromInt(base + thread_slot_rva), 0) orelse return null;
    const state = TlsGetValue(slot.*) orelse return null;
    const top = field(i32, state, 0x20);
    const frames = field(Ptr, state, 0x18) orelse return null;
    if (top <= 0) return null;
    return field(Ptr, frames, @as(usize, @intCast(top - 1)) * 0x40);
}

pub fn calledFromClass(return_address: usize, class: []const u8) bool {
    const method = currentMethod(return_address) orelse return false;
    return std.mem.eql(u8, className(field(*const anyopaque, method, 0x20)), class);
}

pub fn calledFrom(return_address: usize, class: []const u8, name: []const u8) bool {
    const method = currentMethod(return_address) orelse return false;
    return std.mem.eql(u8, std.mem.span(field([*:0]const u8, method, 0x18)), name) and
        std.mem.eql(u8, className(field(*const anyopaque, method, 0x20)), class);
}

pub const Field = enum {
    element_config,
    shield_id,
    shield_entity,
    energy_lock,
};
const FieldRow = struct { class: []const u8, name: [:0]const u8, position: usize };
var fields = [_]FieldRow{
    .{ .class = "BaseElement", .name = "<elementConfigId>k__BackingField", .position = 0xe8 },
    .{ .class = "ShieldElement", .name = "m_id", .position = 0x250 },
    .{ .class = "ShieldElement", .name = "m_currentEntity", .position = 0x260 },
    .{ .class = "SPSystem", .name = "m_lockGetTimer", .position = 0x1c },
};

pub fn at(comptime name: Field) usize {
    return @atomicLoad(usize, &fields[@intFromEnum(name)].position, .monotonic);
}

fn locateFields() void {
    const get_field = api(*const fn (Ptr, [*:0]const u8) callconv(.c) Ptr, "il2cpp_class_get_field_from_name");
    const get_offset = api(*const fn (Ptr) callconv(.c) usize, "il2cpp_field_get_offset");
    var moved: usize = 0;
    for (&fields) |*row| {
        const class = findClass("Assembly-CSharp.dll", "Lens.Gameplay.Modules.BigWorld", row.class);
        const found = if (class) |c| get_field(c, row.name.ptr) else null;
        if (found == null) {
            std.log.warn("Hotfix field missing: {s}.{s}", .{ row.class, row.name });
            continue;
        }
        const position = get_offset(found);
        moved += @intFromBool(position != row.position);
        @atomicStore(usize, &row.position, position, .monotonic);
    }
    std.log.info("Hotfix fields moved: {d} of {d}", .{ moved, fields.len });
}
