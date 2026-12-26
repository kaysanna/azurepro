const std = @import("std");

const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_QueueEnableHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_ApplyQueued() callconv(.winapi) i32;

const init_service_rva = 0x4461950;
const dispose_service_rva = 0x4461520;
const add_change_rva = 0x4460700;
const recover_rva = 0x1c94040;
const get_entity_rva = 0x1c94530;
const entity_type_rva = 0x181f5a0;
const main_control_rva = 0x19a4200;
const is_alive_rva = 0x19b94f0;
const get_property_rva = 0x19a3b70;
const get_sp_rva = 0x19c6f30;
const get_max_sp_rva = 0x19c6b20;
const set_sp_rva = 0x19c42d0;
const property_owner_rva = 0x19cbff0;
const find_alive_rva = 0x549a1f0;
const dodge_setter_return_rva = 0x22773ca;
const is_kibo_battle_rva = 0x1fbc890;
const get_world_rva = 0x6b29350;
const is_multiplayer_rva = 0x6b29560;
const macro_type_slot_rva = 0x1212c2c0;

const Method = ?*const anyopaque;
const Service = *const fn (*anyopaque, Method) callconv(.winapi) void;
const Recover = *const fn (*anyopaque, i32, f32, f32, Method) callconv(.winapi) void;
const AddChange = *const fn (*anyopaque, *const ChangeData, bool, Method) callconv(.winapi) void;
const GetPointer = *const fn (*anyopaque, Method) callconv(.winapi) ?*anyopaque;
const GetType = *const fn (*anyopaque, Method) callconv(.winapi) i32;
const GetBool = *const fn (*anyopaque, Method) callconv(.winapi) bool;
const GetFloat = *const fn (*anyopaque, Method) callconv(.winapi) f32;
const SetSp = *const fn (*anyopaque, f32, bool, Method) callconv(.winapi) void;
const FindAlive = *const fn (u64, Method) callconv(.winapi) ?*anyopaque;
const GetWorld = *const fn (Method) callconv(.winapi) ?*anyopaque;
const IsKiboBattle = *const fn (Method) callconv(.winapi) bool;

const ChangeData = extern struct {
    actor: *anyopaque,
    hp_delta: i32 = 0,
    has_sp: bool = false,
    sp: f32 = 0,
    has_delta: bool = true,
    delta: f32,

    comptime {
        std.debug.assert(@sizeOf(ChangeData) == 32);
        std.debug.assert(@offsetOf(ChangeData, "has_sp") == 0xc);
        std.debug.assert(@offsetOf(ChangeData, "has_delta") == 0x14);
        std.debug.assert(@offsetOf(ChangeData, "delta") == 0x18);
    }
};

const Remainder = struct {
    actor_guid: u64 = 0,
    fraction: f64 = 0,

    fn take(slot: *Remainder, delta: f32) i32 {
        const total = slot.fraction + @as(f64, delta) * 100;
        const cents: i32 = @intFromFloat(total);
        slot.fraction = total - @as(f64, @floatFromInt(cents));
        return cents;
    }
};

var module_base: usize = 0;
var original_init: ?*anyopaque = null;
var original_dispose: ?*anyopaque = null;
var original_recover: ?*anyopaque = null;
var original_set_sp: ?*anyopaque = null;
var original_enabled: ?*anyopaque = null;
var original_apply: ?*anyopaque = null;
var damage_service: ?*anyopaque = null;
threadlocal var remainders: [6]Remainder = @splat(.{});

pub fn install(base: usize) !void {
    const guards = .{
        .{ init_service_rva, "\x40\x57\x48\x83\xec\x20\x80\x3d\x33\x26\x22\x0e\x00\x48\x8b\xf9" },
        .{ dispose_service_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x68\x2a\x22\x0e\x00\x48\x8b\xd9" },
        .{ add_change_rva, "\x48\x89\x5c\x24\x08\x48\x89\x74\x24\x10\x57\x48\x83\xec\x40\x80" },
        .{ recover_rva, "\x48\x89\x74\x24\x10\x57\x48\x83\xec\x70\x80\x3d\xd0\x50\x9d\x10" },
        .{ get_entity_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xd3\x4b\x9d\x10\x00\x48\x8b\xd9" },
        .{ entity_type_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xe6\x60\xe4\x10\x00\x48\x8b\xd9" },
        .{ main_control_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xe6\x2b\xcc\x10\x00\x48\x8b\xd9" },
        .{ is_alive_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x4b\xd9\xca\x10\x00\x48\x8b\xd9" },
        .{ get_property_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x31\x32\xcc\x10\x00\x48\x8b\xd9" },
        .{ get_sp_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xb6\x00\xca\x10\x00\x48\x8b\xd9" },
        .{ get_max_sp_rva, "\x40\x53\x48\x83\xec\x30\x80\x3d\xc7\x04\xca\x10\x00\x48\x8b\xd9" },
        .{ set_sp_rva, "\x48\x89\x5c\x24\x10\x57\x48\x83\xec\x60\x80\x3d\x48\x2d\xca\x10" },
        .{ property_owner_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x35\xb1\xc9\x10\x00\x48\x8b\xd9" },
        .{ find_alive_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xc2\xce\x1f\x0d\x00\x48\x8b\xd9" },
        .{ 0x22773b1, "\xf3\x0f\x58\xb0\x30\x02\x00\x00\x45\x33\xc9\x45\x33\xc0\x0f\x28\xce" },
        .{ 0x22773c5, "\xe8\x06\xcf\x74\xff\x33\xc9\xe8\x7f\x1f\x8b\x04\x48\x85\xc0" },
        .{ is_kibo_battle_rva, "\x48\x83\xec\x28\x80\x3d\x2d\xe9\x6a\x10\x00\x75\x43\x48\x8d\x0d" },
        .{ get_world_rva, "\x48\x83\xec\x28\x80\x3d\x9f\xf6\xb7\x0b\x00\x75\x2b\x48\x8d\x0d" },
        .{ is_multiplayer_rva, "\x48\x89\x54\x24\x10\x57\x48\x83\xec\x40\x80\x3d\x98\xf4\xb7\x0b" },
        .{ 0x1c940d6, "\x48\x8b\x0d\xe3\x81\x49\x10\x48\x8b\x81\xb8\x00\x00\x00" },
        .{ 0x1c940e4, "\x80\xb8\x8b\x00\x00\x00\x00\x75\x4e" },
        .{ 0x1c94109, "\x80\xb8\x8d\x00\x00\x00\x00\x75\x29" },
        .{ 0x1c9412e, "\x80\xb8\x8e\x00\x00\x00\x00\x0f\x84\x62\x02\x00\x00" },
        .{ 0x1c9413b, "\xf3\x0f\x10\x47\x1c\x0f\x29\x7c\x24\x50" },
        .{ 0x4460805, "\x48\x8b\x92\x38\x01\x00\x00\x48\x85\xd2" },
        .{ 0x4460872, "\x48\x8b\x43\x08\x48\xc1\xe8\x20\x84\xc0" },
        .{ 0x4460899, "\x48\x8b\x43\x10\x48\xc1\xe8\x20\x84\xc0\x74\x1c\xf3\x0f\x10\x4b" },
    };
    inline for (guards) |guard| {
        const actual: [*]const u8 = @ptrFromInt(base + guard[0]);
        if (!std.mem.eql(u8, actual[0..guard[1].len], guard[1])) return error.UnexpectedJpEnergyCode;
    }

    module_base = base;
    const init_target: *anyopaque = @ptrFromInt(base + init_service_rva);
    const dispose_target: *anyopaque = @ptrFromInt(base + dispose_service_rva);
    const recover_target: *anyopaque = @ptrFromInt(base + recover_rva);
    const set_sp_target: *anyopaque = @ptrFromInt(base + set_sp_rva);
    if (MH_CreateHook(init_target, &initService, &original_init) != 0) return error.JpEnergyHookFailed;
    errdefer _ = MH_RemoveHook(init_target);
    if (MH_CreateHook(dispose_target, &disposeService, &original_dispose) != 0) return error.JpEnergyHookFailed;
    errdefer _ = MH_RemoveHook(dispose_target);
    if (MH_CreateHook(recover_target, &recover, &original_recover) != 0) return error.JpEnergyHookFailed;
    errdefer _ = MH_RemoveHook(recover_target);
    if (MH_CreateHook(set_sp_target, &setSp, &original_set_sp) != 0) return error.JpEnergyHookFailed;
    errdefer _ = MH_RemoveHook(set_sp_target);
    if (MH_QueueEnableHook(init_target) != 0 or MH_QueueEnableHook(dispose_target) != 0 or
        MH_QueueEnableHook(recover_target) != 0 or MH_QueueEnableHook(set_sp_target) != 0 or
        MH_ApplyQueued() != 0)
        return error.JpEnergyHookFailed;
    const hotfix = @import("jp_hotfix.zig");
    hotfix.createNew("SPSystem", "get_IsLocalRecoveryEnabled", 0, &localRecoveryEnabled, &original_enabled);
    hotfix.createNew("SPSystem", "ApplySPRecovery", 3, &applyRecovery, &original_apply);
}

fn localRecoveryEnabled(method: Method) callconv(.winapi) bool {
    return ordinarySoloWorld() or @as(IsKiboBattle, @ptrCast(original_enabled.?))(method);
}

fn applyRecovery(system: *anyopaque, reason: i32, base: f32, delta: f32, method: Method) callconv(.winapi) void {
    if (!ordinarySoloWorld()) return @as(Recover, @ptrCast(original_apply.?))(system, reason, base, delta, method);
    publishRecovery(system, delta);
}

fn initService(service: *anyopaque, method: Method) callconv(.winapi) void {
    const original: Service = @ptrCast(original_init.?);
    original(service, method);
    damage_service = service;
    remainders = @splat(.{});
}

fn disposeService(service: *anyopaque, method: Method) callconv(.winapi) void {
    if (damage_service == service) damage_service = null;
    const original: Service = @ptrCast(original_dispose.?);
    original(service, method);
}

fn recover(system: *anyopaque, reason: i32, base: f32, delta: f32, method: Method) callconv(.winapi) void {
    const original: Recover = @ptrCast(original_recover.?);
    if (original_apply != null) return original(system, reason, base, delta, method);
    original(system, reason, base, delta, method);
    if (ordinarySoloWorld()) publishRecovery(system, delta);
}

fn publishRecovery(system: *anyopaque, delta: f32) void {
    if (field(f32, system, @import("jp_hotfix.zig").at(.energy_lock)) > 0) return;
    const get_entity: GetPointer = @ptrFromInt(module_base + get_entity_rva);
    const actor = get_entity(system, null) orelse return;
    publishDelta(actor, delta);
}

fn setSp(property: *anyopaque, value: f32, from_server: bool, method: Method) callconv(.winapi) void {
    const original: SetSp = @ptrCast(original_set_sp.?);
    const dodge = @returnAddress() == module_base + dodge_setter_return_rva or
        @import("jp_hotfix.zig").calledFrom(@returnAddress(), "SkillUtility", "DodgeEnterWitchTime");
    if (from_server or !dodge) {
        original(property, value, from_server, method);
        return;
    }

    const get_sp: GetFloat = @ptrFromInt(module_base + get_sp_rva);
    const delta = value - get_sp(property, null);
    original(property, value, from_server, method);
    if (!ordinarySoloWorld()) return;
    const get_owner: GetPointer = @ptrFromInt(module_base + property_owner_rva);
    const data = get_owner(property, null) orelse return;
    const guid = field(u64, data, 0x3a0);
    if (guid >> 56 != 1) return;
    const find_alive: FindAlive = @ptrFromInt(module_base + find_alive_rva);
    const actor = find_alive(guid, null) orelse return;
    publishDelta(actor, delta);
}

fn ordinarySoloWorld() bool {
    if (damage_service == null or isSimulation()) return false;
    const is_kibo_battle: IsKiboBattle = @ptrFromInt(module_base + is_kibo_battle_rva);
    if (is_kibo_battle(null)) return false;
    const get_world: GetWorld = @ptrFromInt(module_base + get_world_rva);
    const world = get_world(null) orelse return false;
    const is_multi: GetBool = @ptrFromInt(module_base + is_multiplayer_rva);
    return !is_multi(world, null);
}

fn publishDelta(actor: *anyopaque, delta: f32) void {
    if (!std.math.isFinite(delta) or delta == 0) return;
    const service = damage_service orelse return;
    const alive: GetBool = @ptrFromInt(module_base + is_alive_rva);
    if (!alive(actor, null)) return;
    const data = field(?*anyopaque, actor, 0x138) orelse return;
    const guid = field(u64, data, 0x3a0);
    if (guid >> 56 != 1) {
        const get_type: GetType = @ptrFromInt(module_base + entity_type_rva);
        if (get_type(data, null) != 11) return;
        const owner = field(?*anyopaque, data, 0x470) orelse return;
        const owner_entity = field(?*anyopaque, owner, 0x10) orelse return;
        const owner_data = field(?*anyopaque, owner_entity, 0x138) orelse return;
        if (field(u64, owner_data, 0x3a0) >> 56 != 1) return;
        const bound_pet = field(?*anyopaque, owner_data, 0x438) orelse return;
        const bound_entity = field(?*anyopaque, bound_pet, 0x10) orelse return;
        if (field(?*anyopaque, bound_entity, 0x138) != data) return;
    }
    const main_control: GetBool = @ptrFromInt(module_base + main_control_rva);
    if (!main_control(data, null)) return;
    const get_property: GetPointer = @ptrFromInt(module_base + get_property_rva);
    const property = get_property(data, null) orelse return;
    const get_sp: GetFloat = @ptrFromInt(module_base + get_sp_rva);
    const get_max_sp: GetFloat = @ptrFromInt(module_base + get_max_sp_rva);
    const sp = get_sp(property, null);
    const max_sp = get_max_sp(property, null);
    if (!std.math.isFinite(sp) or !(max_sp > 0 and max_sp < 0x1p23 / 100.0)) return;
    const remainder = remainderFor(guid);
    if ((delta > 0 and sp >= max_sp) or (delta < 0 and sp <= 0)) {
        remainder.fraction = 0;
        return;
    }
    const cents = remainder.take(std.math.clamp(delta, -max_sp, max_sp));
    if (cents == 0) return;

    const cent_value: f32 = @floatFromInt(cents);
    const wire_value = (cent_value + if (cents > 0) @as(f32, 0.5) else -0.5) / 100;
    const change: ChangeData align(16) = .{ .actor = actor, .delta = wire_value };
    const add_change: AddChange = @ptrFromInt(module_base + add_change_rva);
    add_change(service, &change, true, null);
}

fn isSimulation() bool {
    const type_slot: *const usize = @ptrFromInt(module_base + macro_type_slot_rva);
    const type_address = type_slot.*;
    if (type_address < 0x1_0000 or type_address % @alignOf(usize) != 0) return true;
    const macro_type: *const anyopaque = @ptrFromInt(type_address);
    const static = field(?*const anyopaque, macro_type, 0xb8) orelse return true;
    return field(bool, static, 0x8b) or field(bool, static, 0x8d) or field(bool, static, 0x8e);
}

fn remainderFor(guid: u64) *Remainder {
    for (&remainders) |*slot| if (slot.actor_guid == guid) return slot;
    for (&remainders) |*slot| if (slot.actor_guid == 0) {
        slot.actor_guid = guid;
        return slot;
    };
    remainders[0] = .{ .actor_guid = guid };
    return &remainders[0];
}

fn field(comptime T: type, object: *const anyopaque, offset: usize) T {
    const value: *const T = @ptrFromInt(@intFromPtr(object) + offset);
    return value.*;
}
