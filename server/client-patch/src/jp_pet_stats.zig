const std = @import("std");
const hurt_queue = @import("jp_hurt_queue.zig");
const mount = @import("jp_mount.zig");

const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_QueueEnableHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_ApplyQueued() callconv(.winapi) i32;

const sync_rva = 0x43576f0;
const pack_rva = 0x43bc5b0;
const guid_rva = 0x72d6b40;
const type_rva = 0x72d6bf0;
const owner_rva = 0x431ce60;
const trial_rva = 0x431d150;
const get_pet_rva = 0x4346160;
const get_template_attrs_rva = 0x4ff6510;
const pet_level_offset = 0x24;
const pet_config_offset = 0x28;
const try_get_rva = 0x88f7b50;
const init_metadata_rva = 0x1039870;
const try_get_method_slot_rva = 0x11e2c8c8;
const try_get_method_token = 0xc003732d;
const fraction_ids = [_]i32{ 401, 403, 601, 602, 603 };
const parse_hit_rva = 0x4461ff0;
const target_guid_rva = 0x72dae50;
const set_current_hp_rva = 0x72db070;
const find_alive_rva = 0x549a1f0;
const entity_type_rva = 0x181f5a0;
const is_main_control_rva = 0x19a4200;
const alive_property_rva = 0x19a3b70;
const local_hp_rva = 0x19c56a0;
const update_alive_rva = 0x1db2830;
const get_hero_entity_rva = 0x7e71770;
const get_hero_entity_slot = 0x1212f9a0;
const recovery_hp_rva = 0x1952d70;
const max_hp_rva = 0x19c6ac0;
const is_alive_rva = 0x19b94f0;
const pet_entity_type = 11;

const Method = ?*const anyopaque;
const Sync = *const fn (?*anyopaque, ?*anyopaque, Method) callconv(.winapi) void;
const Pack = *const fn (?*anyopaque, i32, f32, Method) callconv(.winapi) void;
const Guid = *const fn (*anyopaque, Method) callconv(.winapi) u64;
const Type = *const fn (*anyopaque, Method) callconv(.winapi) u32;
const GetBool = *const fn (*anyopaque, Method) callconv(.winapi) bool;
const GetPet = *const fn (*anyopaque, u64, bool, Method) callconv(.winapi) ?*anyopaque;
const GetTemplateAttrs = *const fn (u32, u32, bool, Method) callconv(.winapi) ?*anyopaque;
const TryGet = *const fn (*anyopaque, i32, *f32, *const anyopaque) callconv(.winapi) bool;
const InitMetadata = *const fn (*usize) callconv(.winapi) void;
const ParseHit = *const fn (?*anyopaque, ?*anyopaque, f32, Method) callconv(.winapi) ?*anyopaque;
const FindAlive = *const fn (u64, Method) callconv(.winapi) ?*anyopaque;
const GetPointer = *const fn (*anyopaque, Method) callconv(.winapi) ?*anyopaque;
const GetFloat = *const fn (*anyopaque, Method) callconv(.winapi) f32;
const SetHp = *const fn (*anyopaque, u32, Method) callconv(.winapi) void;
const UpdateAlive = *const fn (*anyopaque, f32, Method) callconv(.winapi) void;

var module_base: usize = 0;
var original_sync: ?*anyopaque = null;
var original_pack: ?*anyopaque = null;
var original_parse_hit: ?*anyopaque = null;
var original_update_alive: ?*anyopaque = null;
threadlocal var pet_fractions: [fraction_ids.len]?f32 = @splat(null);
const Recovery = struct { guid: u64, data: *anyopaque };
threadlocal var completed_recovery: [3]?Recovery = @splat(null);

pub fn install(base: usize) !void {
    try hurt_queue.verify(base);
    const guards = .{
        .{ sync_rva, "\x48\x89\x5c\x24\x20\x56\x48\x83\xec\x20\x80\x3d\x37\xb9\x32\x0e\x00\x48\x8b\xf2\x48\x8b\xd9\x75\x4f\x48\x8d\x0d\x58\x2b\xaa\x0d" },
        .{ pack_rva, "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x50\x80\x3d\xf8\x72\x2c\x0e\x00\x8b\xda\x0f\x29\x74\x24\x40\x48\x8b\xf9\x0f\x28\xf2\x75\x43" },
        .{ guid_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xd6\xa4\x3d\x0b" },
        .{ type_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x30\xa4\x3d\x0b" },
        .{ owner_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x62\x61\x36\x0e" },
        .{ trial_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x74\x5e\x36\x0e" },
        .{ get_pet_rva, "\x48\x89\x5c\x24\x08\x48\x89\x74\x24\x10\x4c\x89" },
        .{ get_template_attrs_rva, "\x48\x89\x5c\x24\x08\x48\x89\x74\x24\x10\x4c\x89\x4c\x24\x20\x57\x41\x56\x41\x57\x48\x81\xec\xa0\x00\x00\x00\x41\x0f\xb6\xf8\x44\x8b\xfa\x44\x8b\xf1" },
        .{ 0x536b269, "\x8b\x46\x28\x89\x47\x18\x48\x8b\x56\x10\x48\x89\x57\x10\x48\x8d\x4f\x10\xe8\xa0\xd8\xcc\xfb\x8b\x46\x24\x89\x47\x1c" },
        .{ try_get_rva, "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x20\x49\x8b\x41\x20\x49\x8b\xd8\x48\x8b\xf9\x4c\x8b\x80\xc0\x00\x00\x00" },
        .{ init_metadata_rva, "\x48\x83\xec\x28\xe8\xf7\xa0\x00\x00\xf0\x83\x0c\x24\x00\x48\x83\xc4\x28\xc3" },
        .{ 0x4ff6843, "\x4c\x8b\x0d\x7e\x60\xe3\x0c\x4c\x8d\x84\x24\xd8\x00\x00\x00\x8b\xd3\x49\x8b\xce\xe8\xf4\x12\x90\x03" },
        .{ parse_hit_rva, "\x48\x89\x5c\x24\x18\x57\x48\x83\xec\x40\x80\x3d\x9d\x1f\x22\x0e" },
        .{ target_guid_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xfe\x60\x3d\x0b" },
        .{ set_current_hp_rva, "\x48\x89\x5c\x24\x08\x4c\x89\x44\x24\x18\x57\x48\x83\xec\x20\x80" },
        .{ find_alive_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xc2\xce\x1f\x0d" },
        .{ entity_type_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xe6\x60\xe4\x10" },
        .{ is_main_control_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\xe6\x2b\xcc\x10" },
        .{ alive_property_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x31\x32\xcc\x10" },
        .{ local_hp_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x32\x19\xca\x10" },
        .{ update_alive_rva, "\x48\x8b\xc4\x4c\x89\x40\x18\xf3\x0f\x11\x48\x10\x48\x89\x48\x08" },
        .{ recovery_hp_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x8a\x3e\xd1\x10\x00\x48\x8b\xd9" },
        .{ max_hp_rva, "\x40\x53\x48\x83\xec\x30\x80\x3d\x1f\x05\xca\x10\x00\x48\x8b\xd9" },
        .{ is_alive_rva, "\x40\x53\x48\x83\xec\x20\x80\x3d\x4b\xd9\xca\x10\x00\x48\x8b\xd9" },
        .{ 0x1db2962, "\x48\x8b\x73\x18\x48\x85\xf6\x0f\x84\x3a\x0c\x00\x00" },
        .{ 0x1db2e35, "\x8b\x86\xb0\x02\x00\x00\x48\x8b\x4b\x18\x83\xf8\x04" },
        .{ 0x1db2fbc, "\xe8\xff\x3a\xc1\xff\x0f\x2f\xf0\x0f\x82\x39\xff\xff\xff" },
        .{ 0x1db2ff0, "\x80\xb8\x8b\x00\x00\x00\x00\x0f\x84\x06\xff\xff\xff" },
        .{ 0x1db3302, "\x48\x8b\x88\x70\x04\x00\x00\x48\x85\xc9\x0f\x84\xf1\xfb\xff\xff\x48\x8b\x15\x87\xc6\x37\x10\xe8\x52\xe4\x0b\x06" },
        .{ get_hero_entity_rva, "\x48\x89\x5c\x24\x10\x57\x48\x83\xec\x20\x48\x83\x7a\x38\x00\x48\x8b\xda\x48\x8b\xf9" },
        .{ 0x7e717ac, "\x33\xd2\xe8\x2d\xfb\x16\xfa\x84\xc0\x75\x0d" },
        .{ 0x446081e, "\x48\x8b\x92\xa0\x03\x00\x00\x45\x33\xc0\x48\x8b\xc8" },
        .{ 0x44617b3, "\x48\x8b\xbf\x38\x01\x00\x00\x48\x85\xff\x0f\x84\x69" },
        .{ 0x4460cd6, "\xe8\xc5\xb9\x55\xfd\x33\xc9\xe8\xbe\x2c\x00\x00" },
        .{ 0x4460dd5, "\x45\x33\xc9\x0f\x28\xd7\x48\x8b\xd3\x49\x8b\xcd\xe8\x0a\x12\x00\x00\x48\x8b\xd8\x48\x85\xc0\x0f\x84\x96\x00\x00\x00" },
        .{ 0x1f5286f, "\xba\x0b\x00\x00\x00\xe8\xf7\x99\x8c\xff" },
    };
    inline for (guards) |guard| {
        const actual: [*]const u8 = @ptrFromInt(base + guard[0]);
        if (!std.mem.eql(u8, actual[0..guard[1].len], guard[1])) return error.UnexpectedPetStatCode;
    }

    module_base = base;
    const sync_target: *anyopaque = @ptrFromInt(base + sync_rva);
    const pack_target: *anyopaque = @ptrFromInt(base + pack_rva);
    const parse_hit_target: *anyopaque = @ptrFromInt(base + parse_hit_rva);
    const update_alive_target: *anyopaque = @ptrFromInt(base + update_alive_rva);
    if (MH_CreateHook(sync_target, &syncPet, &original_sync) != 0) return error.PetStatHookFailed;
    errdefer _ = MH_RemoveHook(sync_target);
    if (MH_CreateHook(pack_target, &packAttr, &original_pack) != 0) return error.PetStatHookFailed;
    errdefer _ = MH_RemoveHook(pack_target);
    if (MH_CreateHook(parse_hit_target, &parseHit, &original_parse_hit) != 0) return error.PetStatHookFailed;
    errdefer _ = MH_RemoveHook(parse_hit_target);
    if (MH_CreateHook(update_alive_target, &updateAlive, &original_update_alive) != 0) return error.PetStatHookFailed;
    errdefer _ = MH_RemoveHook(update_alive_target);
    if (MH_QueueEnableHook(sync_target) != 0 or MH_QueueEnableHook(pack_target) != 0 or
        MH_QueueEnableHook(parse_hit_target) != 0 or MH_QueueEnableHook(update_alive_target) != 0 or
        MH_ApplyQueued() != 0)
        return error.PetStatHookFailed;
}

fn updateAlive(system: *anyopaque, delta: f32, method: Method) callconv(.winapi) void {
    const original: UpdateAlive = @ptrCast(original_update_alive.?);
    const data = field(?*anyopaque, system, 0x18);
    const was_recovering = if (data) |pet| field(u32, pet, 0x2b0) == 4 else false;
    original(system, delta, method);
    const pet = data orelse return;
    const previous = recoveryIndex(pet);
    if (!was_recovering or field(?*anyopaque, system, 0x18) != pet or field(u32, pet, 0x2b0) != 4) {
        if (previous) |slot| completed_recovery[slot] = null;
        return;
    }

    const entity_type: Type = @ptrFromInt(module_base + entity_type_rva);
    const main_control: GetBool = @ptrFromInt(module_base + is_main_control_rva);
    if (entity_type(pet, null) != pet_entity_type or !main_control(pet, null)) return;
    const handle = field(?*anyopaque, pet, 0x470) orelse return;
    const get_hero: GetPointer = @ptrFromInt(module_base + get_hero_entity_rva);
    const owner = get_hero(handle, hurt_queue.resolve(module_base, get_hero_entity_slot)) orelse return;
    const is_alive: GetBool = @ptrFromInt(module_base + is_alive_rva);
    if (!is_alive(owner, null)) return;
    const get_property: GetPointer = @ptrFromInt(module_base + alive_property_rva);
    const property = get_property(pet, null) orelse return;
    const get_hp: GetFloat = @ptrFromInt(module_base + recovery_hp_rva);
    const get_max_hp: GetFloat = @ptrFromInt(module_base + max_hp_rva);
    const hp = get_hp(property, null);
    const max_hp = get_max_hp(property, null);
    if (!std.math.isFinite(hp) or !std.math.isFinite(max_hp) or max_hp < 1 or max_hp >= 0x1p32) return;
    if (hp < max_hp or previous != null) return;
    const guid = field(u64, pet, 0x3a0);
    if (guid == 0) return;
    const slot = availableRecoverySlot() orelse return;
    const hurt = hurt_queue.begin(module_base, guid, guid) orelse return;
    const set_hp: SetHp = @ptrFromInt(module_base + set_current_hp_rva);
    set_hp(hurt, @intFromFloat(max_hp), null);
    completed_recovery[slot] = .{ .guid = guid, .data = pet };
    hurt_queue.enqueue(module_base, hurt);
}

fn recoveryIndex(pet: *anyopaque) ?usize {
    for (&completed_recovery, 0..) |entry, index| {
        if (entry) |record| if (record.data == pet) return index;
    }
    return null;
}

fn availableRecoverySlot() ?usize {
    const find_alive: FindAlive = @ptrFromInt(module_base + find_alive_rva);
    for (&completed_recovery, 0..) |entry, index| {
        const record = entry orelse return index;
        const entity = find_alive(record.guid, null) orelse return index;
        if (field(?*anyopaque, entity, 0x138) != record.data) return index;
    }
    return null;
}

fn field(comptime T: type, object: *const anyopaque, offset: usize) T {
    const value: *const T = @ptrFromInt(@intFromPtr(object) + offset);
    return value.*;
}

fn parseHit(service: ?*anyopaque, record: ?*anyopaque, sync_damage: f32, method: Method) callconv(.winapi) ?*anyopaque {
    const original: ParseHit = @ptrCast(original_parse_hit.?);
    const hit = original(service, record, sync_damage, method) orelse return null;
    const get_target: Guid = @ptrFromInt(module_base + target_guid_rva);
    const guid = get_target(hit, null);
    if (guid == 0) return hit;
    const find_alive: FindAlive = @ptrFromInt(module_base + find_alive_rva);
    const entity = find_alive(guid, null) orelse return hit;
    const data_field: *const ?*anyopaque = @ptrFromInt(@intFromPtr(entity) + 0x138);
    const data = data_field.* orelse return hit;
    const entity_type: Type = @ptrFromInt(module_base + entity_type_rva);
    const is_main_control: GetBool = @ptrFromInt(module_base + is_main_control_rva);
    if (entity_type(data, null) != pet_entity_type or !is_main_control(data, null)) return hit;
    const get_property: GetPointer = @ptrFromInt(module_base + alive_property_rva);
    const property = get_property(data, null) orelse return hit;
    const local_hp: GetFloat = @ptrFromInt(module_base + local_hp_rva);
    const hp = local_hp(property, null);
    if (!std.math.isFinite(hp) or hp >= 0x1p32) return hit;
    const set_hp: SetHp = @ptrFromInt(module_base + set_current_hp_rva);
    set_hp(hit, @intFromFloat(@max(0, hp)), null);
    return hit;
}

fn syncPet(store: ?*anyopaque, info: ?*anyopaque, method: Method) callconv(.winapi) void {
    const previous = pet_fractions;
    defer pet_fractions = previous;
    pet_fractions = @splat(null);
    if (store != null and info != null) pet_fractions = readFractions(store.?, info.?);
    const original: Sync = @ptrCast(original_sync.?);
    original(store, info, method);
}

fn readFractions(store: *anyopaque, info: *anyopaque) [fraction_ids.len]?f32 {
    var result: [fraction_ids.len]?f32 = @splat(null);
    const get_type: Type = @ptrFromInt(module_base + type_rva);
    if (get_type(info, null) != 2) return result;
    const get_guid: Guid = @ptrFromInt(module_base + guid_rva);
    const guid = get_guid(info, null);
    if (guid == 0) return result;
    const get_pet: GetPet = @ptrFromInt(module_base + get_pet_rva);
    const pet = get_pet(store, guid, false, null) orelse return result;
    const is_trial: GetBool = @ptrFromInt(module_base + trial_rva);
    const get_owner: Guid = @ptrFromInt(module_base + owner_rva);
    if (is_trial(pet, null)) return result;
    const has_owner = get_owner(pet, null) != 0;
    if (!has_owner and !mount.isOwnedKibo(guid)) return result;

    const level: *const u32 = @ptrFromInt(@intFromPtr(pet) + pet_level_offset);
    const config: *const u32 = @ptrFromInt(@intFromPtr(pet) + pet_config_offset);
    if (level.* < 1 or level.* > 100 or config.* == 0) return result;
    const get_template_attrs: GetTemplateAttrs = @ptrFromInt(module_base + get_template_attrs_rva);
    const values = get_template_attrs(config.*, level.*, false, null) orelse return result;

    const method_slot: *usize = @ptrFromInt(module_base + try_get_method_slot_rva);
    if (@atomicLoad(usize, method_slot, .acquire) == try_get_method_token) {
        const init_metadata: InitMetadata = @ptrFromInt(module_base + init_metadata_rva);
        init_metadata(method_slot);
    }
    const method_address = @atomicLoad(usize, method_slot, .acquire);
    if (method_address == 0 or method_address % @alignOf(usize) != 0) return result;
    const method: *const anyopaque = @ptrFromInt(method_address);
    const try_get: TryGet = @ptrFromInt(module_base + try_get_rva);
    for (fraction_ids, &result) |id, *value| {
        var local: f32 = 0;
        if (try_get(values, id, &local, method) and local > 0 and local < 1) value.* = local;
    }
    return result;
}

fn packAttr(attrs: ?*anyopaque, id: i32, value: f32, method: Method) callconv(.winapi) void {
    const original: Pack = @ptrCast(original_pack.?);
    original(attrs, id, valueFor(pet_fractions, id, value), method);
}

fn valueFor(values: [fraction_ids.len]?f32, id: i32, raw: f32) f32 {
    if (raw != 0) return raw;
    for (fraction_ids, values) |attr, value| if (attr == id) return value orelse raw;
    return raw;
}
