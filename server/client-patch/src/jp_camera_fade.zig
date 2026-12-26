const std = @import("std");

const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_EnableHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;

const ApplyEntityFade = *const fn (*anyopaque, *anyopaque, f32, ?*const anyopaque) callconv(.c) void;
const entity_fade_rva = 0x268d510;
const camera_call_prefix_rva = 0x268d461;
const camera_return_rva = 0x268d473;
const layer_call_rva = 0x268d5b8;
const apply_fade_rva = 0x4488700;

const entity_fade_code = "\x48\x89\x5c\x24\x08\x57\x48\x83\xec\x30\x80\x3d\x88\x30\xfe\x0f\x00\x48\x8b\xda\x0f\x29\x74\x24\x20\x48\x8b\xf9\x0f\x28\xf2\x75\x1f";
const camera_call_code = "\x48\x8b\x53\x50\x45\x33\xc9\x0f\x28\xd6\x48\x8b\xcb\xe8\x9d\x00\x00\x00\x48\x8b\x0d\x3e\x84\x83\x0f\x48\x8b\x7b\x58\x83\xb9\xe0\x00\x00\x00\x00";
const layer_call_code = "\x45\x33\xc9\x41\xb8\x09\x00\x00\x00\x0f\x28\xce\x48\x8b\xc8\xe8\x34\xb1\xdf\x01";
const apply_fade_code = "\x48\x8b\xc4\x4c\x89\x48\x20\x44\x89\x40\x18\xf3\x0f\x11\x48\x10\x48\x89\x48\x08\x53\x56\x57\x41\x56\x48\x81\xec\xc8\x00\x00\x00";

var module_base: usize = undefined;
var original_entity_fade: ?*anyopaque = null;

fn fadeValue(caller_rva: usize, value: f32) f32 {
    return if (caller_rva == camera_return_rva) 1.0 else value;
}

fn applyEntityFade(camera: *anyopaque, avatar: *anyopaque, value: f32, method: ?*const anyopaque) callconv(.c) void {
    const caller = @returnAddress() -% module_base;
    const original: ApplyEntityFade = @ptrCast(original_entity_fade.?);
    original(camera, avatar, fadeValue(caller, value), method);
}

fn codeAt(base: usize, rva: usize, length: usize) []const u8 {
    const code: [*]const u8 = @ptrFromInt(base + rva);
    return code[0..length];
}

fn verifyCode(fade: []const u8, camera: []const u8, entity: []const u8, layer: []const u8) !void {
    if (!std.mem.eql(u8, fade, apply_fade_code) or !std.mem.eql(u8, camera, camera_call_code) or
        !std.mem.eql(u8, entity, entity_fade_code) or !std.mem.eql(u8, layer, layer_call_code))
        return error.UnsupportedJpCameraFadeCode;
}

pub fn install(base: usize) !void {
    try verifyCode(
        codeAt(base, apply_fade_rva, apply_fade_code.len),
        codeAt(base, camera_call_prefix_rva, camera_call_code.len),
        codeAt(base, entity_fade_rva, entity_fade_code.len),
        codeAt(base, layer_call_rva, layer_call_code.len),
    );
    module_base = base;
    const target: *anyopaque = @ptrFromInt(base + entity_fade_rva);
    if (MH_CreateHook(target, &applyEntityFade, &original_entity_fade) != 0)
        return error.JpCameraFadeHookFailed;
    errdefer {
        _ = MH_RemoveHook(target);
        original_entity_fade = null;
    }
    if (MH_EnableHook(target) != 0) return error.JpCameraFadeHookFailed;
}
