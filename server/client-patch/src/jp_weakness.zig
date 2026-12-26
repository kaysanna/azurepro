const std = @import("std");
const hurt_queue = @import("jp_hurt_queue.zig");

const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_EnableHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;

const log_calculation_rva = 0x6f399c0;
const regular_caller_rva = 0x6f3cbcc;
const weakness_damage_caller_rva = 0x6f36d51;
const use_local_logic_rva = 0x1caff00;
const get_world_rva = 0x6b29350;
const is_multiplayer_rva = 0x6b29560;
const alive_type_slot_rva = 0x122113c8;
const get_property_rva = 0x19a3b70;
const set_weakness_rva = 0x72dafd0;
const set_force_rva = 0x72db750;
const calculate_formula_rva = 0x2237bb0;
const change_break_formula_call_rva = 0x1ab8f6d;
const get_element_config_rva = 0x1a85740;
const set_element_unique_id_rva = 0x72db3d0;

const Method = ?*const anyopaque;
const LogCalculation = *const fn (
    ?*anyopaque,
    ?*anyopaque,
    ?*anyopaque,
    i32,
    f32,
    f32,
    f32,
    f32,
    f32,
    f32,
    f32,
    f32,
    f32,
    ?*const String,
    Method,
) callconv(.winapi) void;
const GetGlobal = *const fn (Method) callconv(.winapi) ?*anyopaque;
const GetFlag = *const fn (Method) callconv(.winapi) bool;
const GetPointer = *const fn (*anyopaque, Method) callconv(.winapi) ?*anyopaque;
const GetBool = *const fn (*anyopaque, Method) callconv(.winapi) bool;
const SetInt = *const fn (*anyopaque, i32, Method) callconv(.winapi) void;
const SetBool = *const fn (*anyopaque, bool, Method) callconv(.winapi) void;
const CalculateFormula = *const fn (?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque, Method) callconv(.winapi) f32;
const GetInt = *const fn (*anyopaque, Method) callconv(.winapi) i32;
const SetUuid = *const fn (*anyopaque, u64, Method) callconv(.winapi) void;

const String = extern struct {
    header: [2]usize,
    length: i32,
    first: u16,

    fn equals(self: *const String, comptime text: []const u8) bool {
        return self.length == text.len and std.mem.eql(u16, @as([*]const u16, @ptrCast(&self.first))[0..text.len], std.unicode.utf8ToUtf16LeStringLiteral(text));
    }
};

var base_address: usize = 0;
var original: ?*anyopaque = null;
var original_formula: ?*anyopaque = null;

pub fn install(base: usize) !void {
    try hurt_queue.verify(base);
    const guards = .{
        .{ log_calculation_rva, "\x48\x89\x5c\x24\x18\x48\x89\x74\x24\x20\x55\x57\x41\x54\x48\x8d" },
        .{ regular_caller_rva, "\xe8\xef\xcd\xff\xff\x33\xc9\xe8\x98\x86\xb6\xfa" },
        .{ weakness_damage_caller_rva, "\xe8\x6a\x2c\x00\x00\x33\xc9\xe8\x13\xe5\xb6\xfa" },
        .{ use_local_logic_rva, "\x48\x83\xec\x28\x80\x3d\x67\x92\x9b\x10\x00\x75\x1f\x48\x8d\x0d" },
        .{ get_world_rva, "\x48\x83\xec\x28\x80\x3d\x9f\xf6\xb7\x0b\x00\x75\x2b\x48\x8d\x0d" },
        .{ is_multiplayer_rva, "\x48\x89\x54\x24\x10\x57\x48\x83\xec\x40\x80\x3d\x98\xf4\xb7\x0b" },
        .{ get_property_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x31\x32\xcc\x10\x00\x48\x8b\xd9" },
        .{ calculate_formula_rva, "\x48\x89\x5c\x24\x08\x48\x89\x74\x24\x10\x48\x89\x7c\x24\x18\x4c" },
        .{ change_break_formula_call_rva, "\xe8\x3e\xec\x77\x00\x33\xd2\x48\x8b\xcf\x0f\x28\xf8" },
        .{ get_element_config_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xed\x24\xbe\x10\x00\x48\x8b\xd9" },
        .{ set_element_unique_id_rva, "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x30\x80\x3d\xaa\x5b\x3d\x0b" },
    };
    inline for (guards) |guard| {
        const actual: [*]const u8 = @ptrFromInt(base + guard[0]);
        if (!std.mem.eql(u8, actual[0..guard[1].len], guard[1])) return error.UnexpectedJpWeaknessCode;
    }

    base_address = base;
    const target: *anyopaque = @ptrFromInt(base + log_calculation_rva);
    const formula: *anyopaque = @ptrFromInt(base + calculate_formula_rva);
    if (MH_CreateHook(target, &logCalculation, &original) != 0) return error.JpWeaknessHookFailed;
    errdefer _ = MH_RemoveHook(target);
    if (MH_CreateHook(formula, &calculateFormula, &original_formula) != 0) return error.JpWeaknessHookFailed;
    errdefer _ = MH_RemoveHook(formula);
    if (MH_EnableHook(target) != 0) return error.JpWeaknessHookFailed;
    if (MH_EnableHook(formula) != 0) return error.JpWeaknessHookFailed;
}

fn logCalculation(
    element: ?*anyopaque,
    target: ?*anyopaque,
    attacker: ?*anyopaque,
    damage_type: i32,
    points: f32,
    level_pressure: f32,
    min_points: f32,
    max_points: f32,
    type_modifier: f32,
    damage_modifier: f32,
    break_ability: f32,
    skill_modifier: f32,
    setter_input: f32,
    branch_name: ?*const String,
    method: Method,
) callconv(.winapi) void {
    const caller = @returnAddress();
    const stock: LogCalculation = @ptrCast(original.?);
    stock(element, target, attacker, damage_type, points, level_pressure, min_points, max_points, type_modifier, damage_modifier, break_ability, skill_modifier, setter_input, branch_name, method);
    if (caller != base_address + regular_caller_rva + 5 and
        caller != base_address + weakness_damage_caller_rva + 5 and
        !@import("jp_hotfix.zig").calledFromClass(caller, "CombatNumericalCalculationUtility")) return;
    const branch = branch_name orelse return;
    const force = branch.equals("OneBreakForce");
    if (!force and !branch.equals("Normal") and !branch.equals("OneBreakDamage") and
        !branch.equals("OneBreakThresholdNotMet")) return;

    if (!ordinaryWorld()) return;
    const target_data = aliveData(target orelse return) orelse return;
    const attacker_data = aliveData(attacker orelse return) orelse return;
    const target_guid = field(u64, target_data, 0x3a0);
    const attacker_guid = field(u64, attacker_data, 0x3a0);
    const kind = target_guid >> 56;
    if ((kind != 3 and kind != 4) or attacker_guid == 0 or attacker_guid == target_guid) return;

    const get_property: GetPointer = @ptrFromInt(base_address + get_property_rva);
    const property = get_property(target_data, null) orelse return;
    const native_meter = field(f32, property, 0x48);
    const delta = @round(setter_input - native_meter);
    if (!std.math.isFinite(delta) or !(delta < 0 and delta >= -0x1p30)) return;
    queue(attacker_guid, target_guid, @intFromFloat(delta), force, null);
}

fn calculateFormula(
    formula: ?*anyopaque,
    element: ?*anyopaque,
    params: ?*anyopaque,
    self: ?*anyopaque,
    target: ?*anyopaque,
    source: ?*anyopaque,
    method: Method,
) callconv(.winapi) f32 {
    const caller = @returnAddress();
    const stock: CalculateFormula = @ptrCast(original_formula.?);
    const delta = stock(formula, element, params, self, target, source, method);
    if ((caller != base_address + change_break_formula_call_rva + 5 and
        !@import("jp_hotfix.zig").calledFrom(caller, "ChangeBreakElement", "Execute")) or
        !std.math.isFinite(delta) or delta == 0 or !ordinaryWorld()) return delta;

    const target_data = target orelse return delta;
    const target_guid = field(u64, target_data, 0x3a0);
    const attacker_guid = field(u64, self orelse return delta, 0x3a0);
    const kind = target_guid >> 56;
    if ((kind != 3 and kind != 4) or attacker_guid == 0) return delta;
    const get_property: GetPointer = @ptrFromInt(base_address + get_property_rva);
    if (get_property(target_data, null) == null) return delta;

    const get_config: GetInt = @ptrFromInt(base_address + get_element_config_rva);
    const config = get_config(element orelse return delta, null);
    if (config > 0) {
        queue(attacker_guid, target_guid, @bitCast(delta), false, @intCast(config));
    }
    return delta;
}

fn ordinaryWorld() bool {
    const use_local: GetFlag = @ptrFromInt(base_address + use_local_logic_rva);
    const get_world: GetGlobal = @ptrFromInt(base_address + get_world_rva);
    const multiplayer: GetBool = @ptrFromInt(base_address + is_multiplayer_rva);
    const world = get_world(null) orelse return false;
    return !use_local(null) and !multiplayer(world, null);
}

fn aliveData(entity: *anyopaque) ?*anyopaque {
    const expected = hurt_queue.resolve(base_address, alive_type_slot_rva);
    const class = field(?*const anyopaque, entity, 0) orelse return null;
    const depth = field(u8, expected, 0x130);
    if (depth == 0 or field(u8, class, 0x130) < depth) return null;
    const hierarchy = field(?[*]const *const anyopaque, class, 0xc8) orelse return null;
    if (hierarchy[depth - 1] != expected) return null;
    return field(?*anyopaque, entity, 0x138);
}

fn queue(source: u64, target: u64, delta: i32, force: bool, config: ?u64) void {
    const hurt = hurt_queue.begin(base_address, source, target) orelse return;
    const set_weakness: SetInt = @ptrFromInt(base_address + set_weakness_rva);
    const set_force: SetBool = @ptrFromInt(base_address + set_force_rva);
    set_weakness(hurt, delta, null);
    set_force(hurt, force, null);
    if (config) |id| {
        const set_config: SetUuid = @ptrFromInt(base_address + set_element_unique_id_rva);
        set_config(hurt, id, null);
    }
    hurt_queue.enqueue(base_address, hurt);
}

fn field(comptime T: type, object: *const anyopaque, offset: usize) T {
    const value: *const T = @ptrFromInt(@intFromPtr(object) + offset);
    return value.*;
}
