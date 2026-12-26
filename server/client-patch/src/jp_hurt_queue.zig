const std = @import("std");

const resolve_slot_rva = 0x1039870;
const factory_slot_rva = 0x12136668;
const factory_rva = 0x807f620;
const set_source_rva = 0x72db500;
const set_target_rva = 0x72db920;
const queue_rva = 0x34b4b50;

const Method = ?*const anyopaque;
const ResolveSlot = *const fn (*usize) callconv(.winapi) void;
const Create = *const fn (Method) callconv(.winapi) ?*anyopaque;
const SetUuid = *const fn (*anyopaque, u64, Method) callconv(.winapi) void;
const Queue = *const fn (*anyopaque, Method) callconv(.winapi) void;

pub fn verify(base: usize) !void {
    const guards = .{
        .{ resolve_slot_rva, "\x48\x83\xec\x28\xe8\xf7\xa0\x00\x00\xf0\x83\x0c\x24\x00\x48\x83" },
        .{ 0x44607ea, "\x48\x8b\x0d\x77\x5e\xcd\x0d\xe8\x2a\xee\xc1\x03" },
        .{ factory_rva, "\x40\x57\x48\x83\xec\x30\x48\x83\x79\x38\x00\x48\x8b\xf9\x75\x3f" },
        .{ set_source_rva, "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x30\x80\x3d\x46\x5a\x3d\x0b" },
        .{ set_target_rva, "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x30\x80\x3d\x2b\x56\x3d\x0b" },
        .{ queue_rva, "\x48\x89\x5c\x24\x08\x48\x89\x74\x24\x18\x48\x89\x54\x24\x10\x57" },
    };
    inline for (guards) |guard| {
        const actual: [*]const u8 = @ptrFromInt(base + guard[0]);
        if (!std.mem.eql(u8, actual[0..guard[1].len], guard[1])) return error.UnexpectedJpHurtQueueCode;
    }
}

pub fn resolve(base: usize, rva: usize) *const anyopaque {
    const slot: *usize = @ptrFromInt(base + rva);
    const initializer: ResolveSlot = @ptrFromInt(base + resolve_slot_rva);
    initializer(slot);
    return @ptrFromInt(slot.*);
}

pub fn begin(base: usize, source: u64, target: u64) ?*anyopaque {
    const create: Create = @ptrFromInt(base + factory_rva);
    const hurt = create(resolve(base, factory_slot_rva)) orelse return null;
    const set_source: SetUuid = @ptrFromInt(base + set_source_rva);
    const set_target: SetUuid = @ptrFromInt(base + set_target_rva);
    set_source(hurt, source, null);
    set_target(hurt, target, null);
    return hurt;
}

pub fn enqueue(base: usize, hurt: *anyopaque) void {
    const queue: Queue = @ptrFromInt(base + queue_rva);
    queue(hurt, null);
}
