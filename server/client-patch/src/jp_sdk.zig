const std = @import("std");
const winapi = @import("winapi.zig");
const interceptor = @import("interceptor.zig");

const Object = opaque {};
const Class = opaque {};
const Field = opaque {};
const Method = opaque {};
const Domain = opaque {};
const Assembly = opaque {};
const Image = opaque {};
const Api = struct {
    domain_get: *const fn () callconv(.c) ?*Domain,
    domain_assembly_open: *const fn (*Domain, [*:0]const u8) callconv(.c) ?*Assembly,
    assembly_get_image: *const fn (*Assembly) callconv(.c) ?*Image,
    class_from_name: *const fn (*Image, [*:0]const u8, [*:0]const u8) callconv(.c) ?*Class,
    class_get_parent: *const fn (*Class) callconv(.c) ?*Class,
    class_get_field_from_name: *const fn (*Class, [*:0]const u8) callconv(.c) ?*Field,
    field_set_value: *const fn (*Object, *Field, *const anyopaque) callconv(.c) void,
    field_set_value_object: *const fn (*Object, *Field, ?*Object) callconv(.c) void,
    object_new: *const fn (*Class) callconv(.c) ?*Object,
    object_get_class: *const fn (*Object) callconv(.c) *Class,
    string_new: *const fn ([*:0]const u8) callconv(.c) ?*Object,
    class_get_method_from_name: *const fn (*Class, [*:0]const u8, i32) callconv(.c) ?*const Method,
    gchandle_new: *const fn (*Object, bool) callconv(.c) u32,
    runtime_invoke: *const fn (*const Method, ?*Object, ?[*]?*anyopaque, *?*Object) callconv(.c) ?*Object,
};

const SetManagerUser = *const fn (*Object, ?*const Method) callconv(.c) void;
const SetLoginFlow = *const fn (bool, ?*const Method) callconv(.c) void;
var api: Api = undefined;
var get_app_version: *const fn (?*const Method) callconv(.c) ?*Object = undefined;
var platform = std.atomic.Value(?*Object).init(null);
var set_manager_user: SetManagerUser = undefined;
var set_login_flow: SetLoginFlow = undefined;
var set_platform: *const fn (i32, ?*const Method) callconv(.c) void = undefined;
var account: [128:0]u8 = @splat(0);
var cdn_url: [*:0]const u8 = undefined;
var set_cdn_url: *const fn (*Object, ?*const Method) callconv(.c) void = undefined;

extern "kernel32" fn GetEnvironmentVariableA([*:0]const u8, [*]u8, u32) callconv(.winapi) u32;

fn symbol(comptime T: type, module: *winapi.HMODULE, name: [*:0]const u8) !T {
    return @ptrCast(winapi.GetProcAddress(module, name) orelse return error.MissingIl2CppExport);
}

fn readAccount() void {
    const length = GetEnvironmentVariableA("AZUREPRO_ACCOUNT", &account, account.len);
    if (length > 0 and length < account.len) {
        var valid = true;
        for (account[0..length]) |char| {
            if (!std.ascii.isAlphanumeric(char)) valid = false;
        }
        if (valid) return;
    }
    account = @splat(0);
    @memcpy(account[0..5], "azure");
}

fn sdkClass(name: [*:0]const u8) !*Class {
    return classIn("AzurShell.dll", name);
}

fn classIn(library: [*:0]const u8, name: [*:0]const u8) !*Class {
    const domain = api.domain_get() orelse return error.DomainUnavailable;
    const assembly = api.domain_assembly_open(domain, library) orelse return error.SDKAssemblyUnavailable;
    const image = api.assembly_get_image(assembly) orelse return error.SDKImageUnavailable;
    return api.class_from_name(image, "MJUnionSDK", name) orelse return error.SDKClassUnavailable;
}

fn make(name: [*:0]const u8) !*Object {
    return api.object_new(try sdkClass(name)) orelse return error.ManagedAllocationFailed;
}

fn field(object: *Object, name: [*:0]const u8) !*Field {
    var current: ?*Class = api.object_get_class(object);
    while (current) |klass| {
        if (api.class_get_field_from_name(klass, name)) |found| return found;
        current = api.class_get_parent(klass);
    }
    return error.SDKFieldUnavailable;
}

fn setReference(object: *Object, name: [*:0]const u8, value: ?*Object) !void {
    api.field_set_value_object(object, try field(object, name), value);
}

fn setInt(object: *Object, name: [*:0]const u8, value: i32) !void {
    var scalar = value;
    api.field_set_value(object, try field(object, name), &scalar);
}

fn text(value: [*:0]const u8) !*Object {
    return api.string_new(value) orelse return error.ManagedAllocationFailed;
}

fn initializeResult(name: [*:0]const u8) !*Object {
    const result = try make(name);
    try setInt(result, "code", 0);
    try setReference(result, "msg", try text("OK"));
    try setReference(result, "data", try text("{}"));
    return result;
}

fn invoke(callback: ?*Object, data: *Object) !void {
    const target = callback orelse return;
    const method = api.class_get_method_from_name(api.object_get_class(target), "Invoke", 1) orelse return error.CallbackInvokeUnavailable;
    var parameters = [_]?*anyopaque{@ptrCast(data)};
    var exception: ?*Object = null;
    _ = api.runtime_invoke(method, target, &parameters, &exception);
    if (exception != null) return error.ManagedCallbackException;
}

fn localInit(_: *Object, callback: ?*Object, _: ?*const Method) callconv(.c) void {
    localInitImpl(callback) catch |err| std.process.fatal("Local JP SDK initialization failed: {t}", .{err});
}

fn localInitImpl(callback: ?*Object) !void {
    const result = try initializeResult("MJSDKInitData");
    try invoke(callback, result);
}

fn localLogin(_: *Object, _: ?*Object, callback: ?*Object, _: ?*const Method) callconv(.c) void {
    localLoginImpl(callback) catch |err| std.process.fatal("Local JP SDK login failed: {t}", .{err});
}

fn localPlatform(_: ?*const Method) callconv(.c) *Object {
    if (platform.load(.acquire)) |ready| return ready;
    return createPlatform() catch |err| std.process.fatal("Local SDK platform failed: {t}", .{err});
}

fn createPlatform() !*Object {
    const created = api.object_new(try classIn("MJUnionSDK.dll", "MJEditor")) orelse return error.ManagedAllocationFailed;
    _ = api.gchandle_new(created, true);
    if (platform.cmpxchgStrong(null, created, .acq_rel, .acquire)) |earlier| return earlier.?;
    return created;
}

fn localData(_: *Object, _: usize, key: ?*Object, _: ?*Object, callback: ?*Object, _: ?*const Method) callconv(.c) ?*Object {
    return localDataImpl(key, callback) catch |err| std.process.fatal("Local SDK data request failed: {t}", .{err});
}

fn localDataImpl(key: ?*Object, callback: ?*Object) !*Object {
    var buffer: [512]u8 = undefined;
    const value: *Object = if (isKey(key, "getAppVersion"))
        get_app_version(null) orelse try text("")
    else if (isKey(key, "getUserInfo"))
        try text(try userDetail(&buffer, std.mem.sliceTo(&account, 0)))
    else if (isKey(key, "isAcceptAgreement"))
        try text("true")
    else
        try text("");
    try invoke(callback, value);
    return value;
}

fn userDetail(buffer: []u8, id: []const u8) ![:0]const u8 {
    return std.fmt.bufPrintZ(buffer, "{{\"phone\":\"\",\"openId\":\"{s}\",\"uid\":\"{s}\",\"newUser\":0,\"adult\":1,\"accountType\":1,\"token\":\"local\"}}", .{ id, id });
}

fn isKey(key: ?*Object, comptime name: []const u8) bool {
    const address = @intFromPtr(key orelse return false);
    const length: *const i32 = @ptrFromInt(address + 16);
    if (length.* != name.len) return false;
    const chars: [*]const u16 = @ptrFromInt(address + 20);
    return std.mem.eql(u16, chars[0..name.len], std.unicode.utf8ToUtf16LeStringLiteral(name));
}

fn localLoginImpl(callback: ?*Object) !void {
    set_platform(1, null);
    const user = try make("MJSDKUserInfo");
    try setReference(user, "openId", try text(&account));
    try setReference(user, "token", try text("local"));
    set_manager_user(user, null);
    set_login_flow(false, null);
    set_cdn_url(try text(cdn_url), null);

    const result = try initializeResult("MJSDKLoginData");
    try setReference(result, "userInfo", user);
    try invoke(callback, result);
}

pub fn init(base: usize, resource_url: [*:0]const u8) !void {
    try verify(base);
    const module: *winapi.HMODULE = @ptrFromInt(base);
    inline for (@typeInfo(Api).@"struct".fields) |description| {
        @field(api, description.name) = try symbol(description.type, module, "il2cpp_" ++ description.name);
    }
    get_app_version = @ptrFromInt(base + 0x7549bf0);
    set_manager_user = @ptrFromInt(base + 0x74f0ab0);
    set_login_flow = @ptrFromInt(base + 0x74ef1b0);
    set_platform = @ptrFromInt(base + 0x7543400);
    set_cdn_url = @ptrFromInt(base + 0x7548600);
    cdn_url = resource_url;
    readAccount();
    try interceptor.replace(base + 0x74f3c70, localInit);
    try interceptor.replace(base + 0x74f3770, localLogin);
    try interceptor.replace(base + 0xc7ab8c0, localPlatform);
    try interceptor.replace(base + 0xc7ab800, localData);
}

pub fn verify(base: usize) error{UnsupportedClient}!void {
    if (!std.mem.eql(u8, @as([*]const u8, @ptrFromInt(base + 0x7543400))[0..32], &.{ 0x48, 0x83, 0xec, 0x28, 0x80, 0x3d, 0x80, 0x1a, 0x17, 0x0b, 0x00, 0x75, 0x43, 0x48, 0x8d, 0x0d, 0x14, 0x86, 0x8e, 0x0a, 0xe8, 0x57, 0x64, 0xaf, 0xf9, 0x48, 0x8d, 0x0d, 0x98, 0x83, 0x8d, 0x0a })) return error.UnsupportedClient;
    if (!std.mem.eql(u8, @as([*]const u8, @ptrFromInt(base + 0x74f3770))[0..32], &.{ 0x48, 0x89, 0x5c, 0x24, 0x08, 0x48, 0x89, 0x6c, 0x24, 0x10, 0x48, 0x89, 0x74, 0x24, 0x18, 0x57, 0x48, 0x83, 0xec, 0x20, 0x80, 0x3d, 0x5c, 0x0f, 0x1c, 0x0b, 0x00, 0x49, 0x8b, 0xf0, 0x48, 0x8b })) return error.UnsupportedClient;
    if (!std.mem.eql(u8, @as([*]const u8, @ptrFromInt(base + 0x74f3c70))[0..32], &.{ 0x48, 0x89, 0x74, 0x24, 0x10, 0x57, 0x48, 0x83, 0xec, 0x20, 0x80, 0x3d, 0x5e, 0x0a, 0x1c, 0x0b, 0x00, 0x48, 0x8b, 0xfa, 0x48, 0x8b, 0xf1, 0x75, 0x13, 0x48, 0x8d, 0x0d, 0x08, 0x6f, 0xb7, 0x0a })) return error.UnsupportedClient;
    if (!std.mem.eql(u8, @as([*]const u8, @ptrFromInt(base + 0xc7ab8c0))[0..32], &.{ 0x40, 0x53, 0x48, 0x83, 0xec, 0x40, 0x80, 0x3d, 0x2b, 0x24, 0xf2, 0x05, 0x00, 0x75, 0x1f, 0x48, 0x8d, 0x0d, 0x2a, 0x48, 0x97, 0x05, 0xe8, 0x95, 0xdf, 0x88, 0xf4, 0x48, 0x8d, 0x0d, 0x5e, 0xcb })) return error.UnsupportedClient;
    if (!std.mem.eql(u8, @as([*]const u8, @ptrFromInt(base + 0xc7ab800))[0..32], &.{ 0x48, 0x83, 0xec, 0x28, 0x80, 0x3d, 0x1a, 0x25, 0xf2, 0x05, 0x00, 0x75, 0x13, 0x48, 0x8d, 0x0d, 0x84, 0xf3, 0x8b, 0x05, 0xe8, 0x57, 0xe0, 0x88, 0xf4, 0xc6, 0x05, 0x05, 0x25, 0xf2, 0x05, 0x01 })) return error.UnsupportedClient;
    if (!std.mem.eql(u8, @as([*]const u8, @ptrFromInt(base + 0x74f0ab0))[0..32], &.{ 0x40, 0x53, 0x48, 0x83, 0xec, 0x20, 0x80, 0x3d, 0x6b, 0x3c, 0x1c, 0x0b, 0x00, 0x48, 0x8b, 0xd9, 0x75, 0x13, 0x48, 0x8d, 0x0d, 0x37, 0x5a, 0xc3, 0x0a, 0xe8, 0xa2, 0x8d, 0xb4, 0xf9, 0xc6, 0x05 })) return error.UnsupportedClient;
    if (!std.mem.eql(u8, @as([*]const u8, @ptrFromInt(base + 0x74ef1b0))[0..32], &.{ 0x40, 0x53, 0x48, 0x83, 0xec, 0x20, 0x80, 0x3d, 0x3c, 0x55, 0x1c, 0x0b, 0x00, 0x0f, 0xb6, 0xd9, 0x75, 0x13, 0x48, 0x8d, 0x0d, 0x37, 0x73, 0xc3, 0x0a, 0xe8, 0xa2, 0xa6, 0xb4, 0xf9, 0xc6, 0x05 })) return error.UnsupportedClient;
    if (!std.mem.eql(u8, @as([*]const u8, @ptrFromInt(base + 0x7548600))[0..32], &.{0x40, 0x53, 0x48, 0x83, 0xec, 0x20, 0x80, 0x3d, 0xcb, 0xc8, 0x16, 0x0b, 0x00, 0x48, 0x8b, 0xd9, 0x75, 0x13, 0x48, 0x8d, 0x0d, 0x2f, 0x51, 0xb2, 0x0a, 0xe8, 0x52, 0x12, 0xaf, 0xf9, 0xc6, 0x05})) return error.UnsupportedClient;
}
