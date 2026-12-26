const log = std.log.scoped(.@"cdnsv::routes");

pub const Error = Io.Cancelable || Io.Writer.Error;
const RouteError = Io.Writer.Error;

const namespaces: []const type = &.{
    @import("routes/version.zig"),
    @import("routes/jp_version.zig"),
};

const manifest_hashes: std.StaticStringMap([]const u8) = .initComptime(@import("hashes"));
const core_tables = "qokea7r2gyo01bqmciwaqa.r";
const core_files: std.StaticStringMap([]const u8) = .initComptime(.{
    .{ core_tables, "236e0fbbd66e05c51ad73365ca37c79440f8079e5e84bbaed1af8ba282f0957b" },
    .{ "cx5nc50zzerbcr6kjie37w.r", "e4e99e9e271dbad75545b09429a05c9f5559dce62d50ac992ca5bf1a2b04f21b" },
    .{ "kpuurqm2yrb2j2getrxtq.r", "9f9f79ba3284200d35b3bf7ca78763b83690fcce8ef542f09fd0e664f4af202b" },
    .{ "oggdx4zt31l1xdz1jpe3ba.r", "188aa71fbd7e4188d3e3c1895ab1d2d5f11f586ad268ff8b9d0e419f98583bc6" },
    .{ "pzoyt82swdqbjjmm8i4pa.r", "7411457da7076794bc9890baed3029b43720967fd4753cf0573f3361882f458f" },
});
const resource_prefix = "/chs/windows/";

const revision = "35166676";

const Route = blk: {
    var field_names: []const [:0]const u8 = &.{};
    var tag_values: []const u8 = &.{};
    var i: u8 = 0;

    for (namespaces) |ns| for (@typeInfo(ns).@"struct".decls) |decl| {
        field_names = field_names ++ [1][:0]const u8{decl.name};
        tag_values = tag_values ++ [1]u8{i};
        i += 1;
    };

    break :blk @Enum(u8, .exhaustive, field_names, @ptrCast(tag_values));
};

pub fn dispatch(io: Io, options: Options, sink: *Io.Writer, request: *const http.RequestLine) Error!void {
    const path = request.path();
    if (try serveJpResource(io, options, sink, path)) return;
    if (std.meta.stringToEnum(Route, path)) |route| {
        switch (route) {
            inline else => |r| lookup: inline for (namespaces) |ns| {
                inline for (@typeInfo(ns).@"struct".decls) |decl| if (comptime std.mem.eql(u8, decl.name, @tagName(r))) {
                    @field(ns, decl.name)(io, options, sink) catch |err| switch (@as(RouteError, err)) {
                        error.WriteFailed => |e| return e,
                    };
                    break :lookup;
                };
            } else comptime unreachable,
        }
    } else if (parseTargetAsManifestPath(path)) |manifest_path| {
        const hash = manifest_hashes.get(manifest_path) orelse {
            log.warn("unknown manifest hash requested: '{s}'", .{manifest_path});
            var response: http.Response = .init(sink);
            try response.respond(.@"Not Found", .@"text/plain", "Manifest not found");
            return;
        };

        var response: http.Response = .init(sink);
        try response.respond(.OK, .@"text/plain", hash);
    } else {
        log.warn("unhandled route: {s}", .{path});
        var response: http.Response = .init(sink);
        try response.respond(.@"Not Found", .@"text/plain", "Route not found");
    }
}

fn serveJpResource(io: Io, options: Options, sink: *Io.Writer, target: []const u8) Error!bool {
    const root = options.resource_root orelse return false;
    if (!std.mem.startsWith(u8, target, resource_prefix)) return false;
    const filename = target[resource_prefix.len..];
    inline for (.{ "default_package", "raw_base_package", "raw_nostreaming_package", "raw_streaming_package", "static_package" }) |package| {
        const holds_core = if (std.mem.eql(u8, filename, core_tables))
            comptime std.mem.eql(u8, package, "raw_streaming_package")
        else
            comptime std.mem.eql(u8, package, "raw_base_package");
        if (std.mem.eql(u8, filename, "10_" ++ package ++ "_" ++ revision ++ ".bytes") or
            (holds_core and core_files.has(filename)))
        {
            const allocator = std.heap.smp_allocator;
            const path = std.fmt.allocPrint(allocator, "{s}/{s}/{s}", .{ root, package, filename }) catch return false;
            defer allocator.free(path);
            const cache_path = std.fmt.allocPrint(allocator, "{s}/../../.res/{s}/{s}/{s}", .{ root, package, if (std.mem.endsWith(u8, filename, ".bytes")) "ManifestFiles" else "BundleFiles", filename }) catch return false;
            defer allocator.free(cache_path);
            const manifest_hash = manifest_hashes.get("10_" ++ package ++ "_" ++ revision ++ ".hash").?;
            for ([_][]const u8{ path, cache_path }) |candidate| {
                const bytes = Io.Dir.readFileAlloc(.cwd(), io, candidate, allocator, .limited(64 * 1024 * 1024)) catch |err| switch (err) {
                    error.Canceled => return error.Canceled,
                    else => continue,
                };
                defer allocator.free(bytes);
                if (!validLocalResource(bytes, manifest_hash, core_files.get(filename))) {
                    log.warn("ignoring damaged local resource '{s}'", .{filename});
                    continue;
                }
                var response: http.Response = .init(sink);
                try response.respond(.OK, .@"application/octet-stream", bytes);
                return true;
            }
            return false;
        }
    }
    return false;
}

fn validLocalResource(bytes: []const u8, manifest_hash: []const u8, core_hash: ?[]const u8) bool {
    if (core_hash) |expected| {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
        const hex = std.fmt.bytesToHex(digest, .lower);
        return std.mem.eql(u8, &hex, expected);
    }
    var digest: [16]u8 = undefined;
    std.crypto.hash.Md5.hash(bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    return std.mem.eql(u8, &hex, manifest_hash);
}

fn parseTargetAsManifestPath(target: []const u8) ?[]const u8 {
    const files_prefix = resource_prefix;
    const files_suffix = ".hash";

    return if (std.mem.startsWith(u8, target, files_prefix) and
        std.mem.endsWith(u8, target, files_suffix))
        std.mem.trimStart(u8, target[files_prefix.len..], "/")
    else
        null;
}

const Io = std.Io;

const Options = @import("Options.zig");
const http = @import("http.zig");
const std = @import("std");
