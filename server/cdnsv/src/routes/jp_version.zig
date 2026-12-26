pub fn @"/version/client/getcdn"(io: Io, options: Options, writer: *Io.Writer) !void {
    try respond(io, options, writer);
}

pub fn @"/version/client/patch"(io: Io, options: Options, writer: *Io.Writer) !void {
    try respond(io, options, writer);
}

pub fn @"/version/client/getaccount"(io: Io, options: Options, writer: *Io.Writer) !void {
    try respond(io, options, writer);
}

pub fn @"/version/client/predownloadconf"(io: Io, options: Options, writer: *Io.Writer) !void {
    try respond(io, options, writer);
}

pub fn @"/version/client/announce"(io: Io, options: Options, writer: *Io.Writer) !void {
    try @import("version.zig").@"/version/client/announceV1"(io, options, writer);
}

fn respond(io: Io, options: Options, writer: *Io.Writer) !void {
    const now = Io.Timestamp.now(io, .real).toSeconds();
    const bytes = options.gamesv_address.bytes;
    var address_buffer: [15]u8 = undefined;
    const address = std.fmt.bufPrint(&address_buffer, "{d}.{d}.{d}.{d}", .{ bytes[0], bytes[1], bytes[2], bytes[3] }) catch unreachable;
    const revision = "35166676.35166676.35166676.35166676.35166676";
    const slot = .{ .serverInfo = &.{.{
        .name = "Azurepro",
        .type = 4,
        .addr = address,
        .port = options.gamesv_address.port,
        .bakGate = "",
        .state = 0,
        .version = "1.0.100.26",
        .tag = "1337",
        .hotTag = 35166676,
        .jobTag = "OB1.1_xianqian-Client-AllPlatform-Release-V1.1.0",
        .tls = false,
        .desc = "Local JP server",
        .pay = "",
        .id = 1337,
        .zoneId = 88,
        .timestamp = now,
        .accountState = 0,
        .clientLog = "",
        .clientLogBurst = "",
    }}, .hotHistory = &.{} };
    var response: http.Response = .init(writer);
    try response.respondAny(.OK, .{
        .code = 0,
        .message = "OK",
        .timestamp = now,
        .extra = "",
        .data = .{
            .cdn = "https://l1-xq-patch-all-p3-cn.manjuu.com/project-3/",
            .cdnBak = &.{"https://l2-xq-patch-all-p3-cn.manjuu.com/project-3/"},
            .returnAll = 0,
            .status = 4,
            .isWhite = 1,
            .pkgUrl = "",
            .jobName = "OB1.1_xianqian-Client-AllPlatform-Release-V1.1.0",
            .version = "1.0.100.26",
            .latestVersion = "1.0.100.26",
            .isForceHot = false,
            .hotSlots = .{ .testHot = revision, .gbtestHot = revision, .reviewHot = revision, .releaseHot = revision },
            .serverSlots = .{ .testServer = slot, .gbtestServer = slot, .reviewServer = slot, .releaseServer = slot },
            .gray = .{ .resHotUpdateVersion = revision, .startTime = 0, .endTime = 0 },
            .formal = .{ .resHotUpdateVersion = revision, .startTime = 0, .endTime = 0 },
            .resHotUpdateVersion = revision,
            .isOld = false,
            .pid = 0,
            .waterMark = .{ .accessKeyId = "", .accessKeySecret = "", .url = "" },
        },
    });
}

const std = @import("std");
const Io = std.Io;
const Options = @import("../Options.zig");
const http = @import("../http.zig");
