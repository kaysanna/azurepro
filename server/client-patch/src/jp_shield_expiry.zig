const std = @import("std");
const hotfix = @import("jp_hotfix.zig");
const hurt_queue = @import("jp_hurt_queue.zig");

const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_QueueEnableHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_ApplyQueued() callconv(.winapi) i32;

const reset_rva = 0x1af9430;
const send_rva = 0x6350360;
const battle_send_return_rva = 0x34b7129;
const damage_service_method_slot = 0x11fdf838;
const Method = ?*const anyopaque;
const Reset = *const fn (*anyopaque, Method) callconv(.winapi) void;
const Send = *const fn (u32, ?*anyopaque, ?*anyopaque, bool, u32, Method) callconv(.winapi) void;
const Singleton = *const fn (Method) callconv(.winapi) ?*anyopaque;
const GetObject = *const fn (*anyopaque, Method) callconv(.winapi) ?*anyopaque;
const GetBool = *const fn (*anyopaque, Method) callconv(.winapi) bool;
const GetInt = *const fn (*anyopaque, Method) callconv(.winapi) i32;
const FindEntity = *const fn (u64, Method) callconv(.winapi) ?*anyopaque;
const FindShield = *const fn (*anyopaque, i32, Method) callconv(.winapi) ?*anyopaque;
const DeleteShield = *const fn (*anyopaque, *anyopaque, i32, Method) callconv(.winapi) void;

const Removal = struct {
    holder: u64,
    unique: u64,
    entity_id: i32,
    shield_id: i32,

    fn matches(removal: Removal, hero: Hero) bool {
        return hero.guid == removal.holder and hero.entity_id == removal.entity_id;
    }
};

const Pending = struct {
    entries: [8]?Removal = @splat(null),
    next: usize = 0,

    fn remember(queue: *Pending, removal: Removal) void {
        for (queue.entries) |entry| {
            if (entry != null and entry.?.unique == removal.unique) return;
        }
        for (&queue.entries) |*entry| {
            if (entry.* == null) {
                entry.* = removal;
                return;
            }
        }
        queue.entries[queue.next] = removal;
        queue.next = (queue.next + 1) % queue.entries.len;
    }

    fn take(queue: *Pending, unique: u64) ?Removal {
        for (&queue.entries) |*entry| {
            const removal = entry.* orelse continue;
            if (removal.unique != unique) continue;
            entry.* = null;
            return removal;
        }
        return null;
    }
};

const WorldScope = struct {
    pending: Pending = .{},
    epoch: usize = 0,

    fn observe(context: *WorldScope, command: u32) void {
        if (command != 5001 and command != 9100) return;
        context.pending = .{};
        context.epoch +%= 1;
    }
};

var module_base: usize = 0;
var original_reset: ?*anyopaque = null;
var original_send: ?*anyopaque = null;
threadlocal var scope: WorldScope = .{};

pub fn install(base: usize) !void {
    const guards = .{
        .{ reset_rva, "\x48\x89\x54\x24\x10\x57\x48\x83\xec\x50\x80\x3d\xb5\xec\xb6\x10\x00\x48\x8b\xf9\x75\x5b\x48\x8d\x0d\x23\xbd\x5c\x10" },
        .{ send_rva, "\x48\x89\x6c\x24\x10\x48\x89\x74\x24\x18\x48\x89\x7c\x24\x20\x41\x56\x48\x83\xec\x40\x80\x3d\xef\x27\x35\x0c\x00\x41\x0f" },
        .{ 0x4462580, "\x48\x89\x5c\x24\x08\x48\x89\x74\x24\x10\x57\x48\x83\xec\x30\x80\x3d\x0f\x1a\x22\x0e\x00\x41\x8b\xf0\x48\x8b\xda\x48" },
        .{ 0x549a1f0, "\x40\x53\x48\x83\xec\x20\x80\x3d\xc2\xce\x1f\x0d\x00\x48\x8b\xd9" },
        .{ 0x54a6580, "\x48\x83\xec\x28\x80\x3d\x37\x0b\x1f\x0d\x00\x75\x1f\x48\x8d\x0d\xfc\x3a\xb4" },
        .{ 0x80a7050, "\x40\x55\x57\x48\x83\xec\x28\x48\x83\x7a\x38\x00\x48\x8b\xfa\x48\x8b\xe9\x75\x27\x48\x8d" },
        .{ 0x6b29350, "\x48\x83\xec\x28\x80\x3d\x9f\xf6\xb7\x0b\x00\x75\x2b\x48\x8d\x0d\x34" },
        .{ 0x6b29560, "\x48\x89\x54\x24\x10\x57\x48\x83\xec\x40\x80\x3d\x98\xf4\xb7\x0b\x00\x48\x8b\xf9" },
        .{ 0x19a4200, "\x40\x53\x48\x83\xec\x20\x80\x3d\xe6\x2b\xcc\x10\x00\x48\x8b\xd9\x75\x13" },
        .{ 0x15cf0b0, "\x40\x53\x48\x83\xec\x20\x80\x3d\x89\x47\x09\x11\x00\x48\x8b\xd9\x75\x13" },
        .{ 0x19bef60, "\x48\x89\x74\x24\x10\x57\x48\x83\xec\x20\x80\x3d\xad\x80\xca\x10\x00\x8b\xf2\x48\x8b\xf9" },
        .{ 0x19bf0d0, "\x48\x89\x74\x24\x10\x57\x48\x83\xec\x20\x80\x3d\x38\x7f\xca\x10\x00\x8b\xf2\x48\x8b\xf9" },
        .{ 0x1a09ab0, "\x40\x53\x48\x83\xec\x20\x80\x3d\x4b\xda\xc5\x10\x00\x48\x8b\xd9" },
        .{ 0x181f550, "\x40\x53\x48\x83\xec\x20\x80\x3d\x2e\x61\xe4\x10\x00\x48\x8b\xd9\x75\x13" },
        .{ 0x1afb0f7, "\x33\xc9\xe8\x82\xb4\x9a\x03\x48\x85\xc0\x0f\x84\x98\x04\x00\x00\x48\x8b\x15\x2a\x47\x4e\x10\x48\x8b\xc8\xe8\x3a\xbf\x5a\x06" },
        .{ battle_send_return_rva - 5, "\xe8\x37\x92\xe9\x02" },
        .{ 0x731e2a1, "\x48\x8b\x43\x38" },
        .{ 0x731e2f1, "\x48\x8b\x43\x30" },
        .{ 0x731da91, "\x48\x8b\x43\x20" },
        .{ 0x72b71e9, "\x48\x8b\x43\x20\x84\xc0\x74\x0a\x48\xc1\xe8\x20" },
        .{ 0x72b731d, "\x48\x8b\x43\x50" },
        .{ 0x1a86d41, "\x48\x8b\x83\xb0\x00\x00\x00" },
        .{ 0x1a85781, "\x8b\x83\xe8\x00\x00\x00" },
        .{ 0x1afa19b, "\x48\x8b\x87\x60\x02\x00\x00\x48\x85\xc0\x0f\x84\x54\x0d\x00\x00\x4c\x8b\xa0\x38\x01\x00\x00" },
        .{ 0x1afa287, "\x8b\x9f\x50\x02\x00\x00" },
        .{ 0x4462692, "\x48\x8b\x92\xa0\x03\x00\x00\x45\x33\xc0\x48\x8b\xc8" },
        .{ 0x1039870, "\x48\x83\xec\x28\xe8\xf7\xa0\x00\x00\xf0\x83\x0c\x24\x00" },
    };
    inline for (guards) |guard| {
        const bytes: [*]const u8 = @ptrFromInt(base + guard[0]);
        if (!std.mem.eql(u8, bytes[0..guard[1].len], guard[1])) return error.UnexpectedShieldExpiryCode;
    }

    module_base = base;
    const reset_target: *anyopaque = @ptrFromInt(base + reset_rva);
    const send_target: *anyopaque = @ptrFromInt(base + send_rva);
    if (MH_CreateHook(reset_target, &reset, &original_reset) != 0) return error.ShieldExpiryHookFailed;
    errdefer _ = MH_RemoveHook(reset_target);
    if (MH_CreateHook(send_target, &send, &original_send) != 0) return error.ShieldExpiryHookFailed;
    errdefer _ = MH_RemoveHook(send_target);
    if (MH_QueueEnableHook(reset_target) != 0 or MH_QueueEnableHook(send_target) != 0 or MH_ApplyQueued() != 0)
        return error.ShieldExpiryHookFailed;
}

fn read(comptime T: type, pointer: *const anyopaque, offset: usize) T {
    return @as(*align(1) const T, @ptrFromInt(@intFromPtr(pointer) + offset)).*;
}

fn isSolo() bool {
    const get_world: Singleton = @ptrFromInt(module_base + 0x6b29350);
    const multiplayer: GetBool = @ptrFromInt(module_base + 0x6b29560);
    const world = get_world(null) orelse return false;
    return !multiplayer(world, null);
}

const Hero = struct {
    data: *anyopaque,
    guid: u64,
    entity_id: i32,
};

fn localHero(entity: *anyopaque) ?Hero {
    const data = read(?*anyopaque, entity, 0x138) orelse return null;
    const guid = read(u64, data, 0x3a0);
    const main_control: GetBool = @ptrFromInt(module_base + 0x19a4200);
    if (guid >> 56 != 1 or !main_control(data, null)) return null;
    const get_entity_id: GetInt = @ptrFromInt(module_base + 0x181f550);
    return .{ .data = data, .guid = guid, .entity_id = get_entity_id(data, null) };
}

fn getProperty(data: *anyopaque) ?*anyopaque {
    const get_property: GetObject = @ptrFromInt(module_base + 0x15cf0b0);
    return get_property(data, null);
}

fn findShield(property: *anyopaque, id: i32) ?*anyopaque {
    const damage: FindShield = @ptrFromInt(module_base + 0x19bef60);
    const hit: FindShield = @ptrFromInt(module_base + 0x19bf0d0);
    return damage(property, id, null) orelse hit(property, id, null);
}

fn capture(element: *anyopaque) ?Removal {
    const config = read(u32, element, hotfix.at(.element_config));
    if ((config != 108005151 and config != 108005160) or !isSolo()) return null;
    const unique = read(u64, element, 0xb0);
    const id = read(i32, element, hotfix.at(.shield_id));
    if (unique == 0 or id <= 0) return null;
    const entity = read(?*anyopaque, element, hotfix.at(.shield_entity)) orelse return null;
    const hero = localHero(entity) orelse return null;
    const property = getProperty(hero.data) orelse return null;
    const shield = findShield(property, id) orelse return null;
    const hp: GetInt = @ptrFromInt(module_base + 0x1a09ab0);
    if (hp(shield, null) <= 0) return null;
    return .{ .holder = hero.guid, .unique = unique, .entity_id = hero.entity_id, .shield_id = id };
}

fn reset(element: *anyopaque, method: Method) callconv(.winapi) void {
    const epoch = scope.epoch;
    const removal = capture(element);
    const original: Reset = @ptrCast(original_reset.?);
    original(element, method);
    if (epoch == scope.epoch) if (removal) |value| scope.pending.remember(value);
}

fn dictionaryValue(dictionary: []const u64, index: u64) ?u64 {
    if (index == 0 or index > dictionary.len) return null;
    return dictionary[@intCast(index - 1)];
}

fn takeRemovals(queue: *Pending, packet: *anyopaque, matched: *std.ArrayList(Removal)) void {
    const dictionary = read(?*anyopaque, packet, 0x30) orelse return;
    const dict_length = read(usize, dictionary, 0x18);
    if (dict_length > 4096) return;
    const values: [*]const u64 = @ptrFromInt(@intFromPtr(dictionary) + 0x20);
    const rows = read(?*anyopaque, packet, 0x38) orelse return;
    const array = read(?*anyopaque, rows, 0x10) orelse return;
    const count = read(i32, rows, 0x18);
    if (count <= 0 or count > 512 or @as(usize, @intCast(count)) > read(usize, array, 0x18)) return;
    for (0..@intCast(count)) |i| {
        const row = read(?*anyopaque, array, 0x20 + i * @sizeOf(usize)) orelse continue;
        const effect = read(?*anyopaque, row, 0x20) orelse continue;
        if (read(u8, effect, 0x20) == 0 or read(u32, effect, 0x24) != 2) continue;
        const unique = dictionaryValue(values[0..dict_length], read(u64, effect, 0x50)) orelse continue;
        if (queue.take(unique)) |removal| matched.appendAssumeCapacity(removal);
    }
}

fn emit(removal: Removal) void {
    const find_entity: FindEntity = @ptrFromInt(module_base + 0x549a1f0);
    const entity = find_entity(removal.holder, null) orelse return;
    const hero = localHero(entity) orelse return;
    if (!removal.matches(hero) or !isSolo()) return;
    const property = getProperty(hero.data) orelse return;
    if (findShield(property, removal.shield_id) != null) return;

    const get_proxy: Singleton = @ptrFromInt(module_base + 0x54a6580);
    const get_service: GetObject = @ptrFromInt(module_base + 0x80a7050);
    const proxy = get_proxy(null) orelse return;
    const service = get_service(proxy, hurt_queue.resolve(module_base, damage_service_method_slot)) orelse return;
    const remove: DeleteShield = @ptrFromInt(module_base + 0x4462580);
    remove(service, entity, removal.shield_id, null);
}

fn isBattleSend(command: u32, caller: usize, base: usize) bool {
    return command == 10705 and caller == base + battle_send_return_rva;
}

fn send(command: u32, packet: ?*anyopaque, callback: ?*anyopaque, masked: bool, channel: u32, method: Method) callconv(.winapi) void {
    const original: Send = @ptrCast(original_send.?);
    @import("jp_combat_clock.zig").beforeSend(command);
    if (command == 19901) @import("jp_map_teleport.zig").observeCommand(packet);
    scope.observe(command);
    if (!isBattleSend(command, @returnAddress(), module_base) and
        !(command == 10705 and @import("jp_hotfix.zig").calledFromClass(@returnAddress(), "BattleService")))
        return original(command, packet, callback, masked, channel, method);
    const epoch = scope.epoch;
    var buffer: [scope.pending.entries.len]Removal = undefined;
    var matched: std.ArrayList(Removal) = .initBuffer(&buffer);
    if (packet) |data| takeRemovals(&scope.pending, data, &matched);
    original(command, packet, callback, masked, channel, method);
    if (epoch == scope.epoch) {
        for (matched.items) |removal| emit(removal);
    }
}
