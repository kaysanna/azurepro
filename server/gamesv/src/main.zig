const log = std.log.scoped(.gamesv);

pub const std_options: std.Options = .{ .logFn = async_log.logFn };
pub const panic = std.debug.FullPanic(async_log.panic);

const config: @import("Config.zig") = @import("config");

const Args = struct {
    address: []const u8 = config.listen_address,
};

pub fn main(init: process.Init.Minimal) u8 {
    var debug_allocator: DebugAllocator(.{}) = .init;
    defer if (is_debug) debug.assert(.ok == debug_allocator.deinit());

    const gpa = if (is_debug)
        debug_allocator.allocator()
    else
        std.heap.smp_allocator;

    var args_arena: ArenaAllocator = .init(gpa);
    defer if (is_debug) args_arena.deinit();

    const args_slice = init.args.toSlice(args_arena.allocator()) catch
        fatal("unable to collect command line arguments", .{});

    var threaded: Io.Threaded = .init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var environment = init.environ.createMap(args_arena.allocator()) catch fatal("unable to read environment", .{});
    defer environment.deinit();
    const save_path = environment.get("AZUREPRO_SAVE_FILE");
    const account = environment.get("AZUREPRO_ACCOUNT");
    if (args_slice.len > 1 and std.mem.eql(u8, args_slice[1], "ctl")) {
        return @import("ctl.zig").run(gpa, io, args_slice[2..], save_path, account) catch |err| {
            log.err("ctl failed: {t}.", .{err});
            return 1;
        };
    }

    var cli_diag: cli.Diagnostic = undefined;
    const args = cli.parseArguments(Args, args_slice[1..], &cli_diag) orelse
        fatal("{f}\nusage: {s} {f}", .{ cli_diag, args_slice[0], cli.Usage(Args) });

    async_log.start(io);
    defer async_log.stop();

    const address = net.IpAddress.parseLiteral(args.address) catch |err|
        fatal("invalid address provided: {t}", .{err});

    store.open(gpa, io, save_path, account) catch |err| switch (err) {
        error.StoreInUse => fatal("save {s} is in use. Stop its other server or CTL process first.", .{save_path orelse "save.bin"}),
        else => fatal("cannot open save {s}: {t}", .{ save_path orelse "save.bin", err }),
    };
    defer store.close(io);

    var assets = Assets.load(io, gpa) catch |err|
        fatal("failed to load assets: {t}", .{err});

    defer assets.deinit();

    common.printStartupSplash();

    return runUntilShutdown(io, app.serve, .{ gpa, io, &assets, address, save_path }) catch |err| switch (err) {
        error.Canceled => return 0,
    };
}

fn fatal(comptime fmt: []const u8, args: anytype) noreturn {
    log.err(fmt, args);
    process.exit(1);
}

const Io = std.Io;
const ArenaAllocator = std.heap.ArenaAllocator;
const DebugAllocator = std.heap.DebugAllocator;

const is_debug = builtin.mode == .Debug;
const runUntilShutdown = common.io.runUntilShutdown;

const cli = common.cli;
const net = std.Io.net;
const debug = std.debug;
const process = std.process;

const app = @import("app.zig");
const async_log = @import("async_log.zig");
const Assets = @import("Assets.zig");
const store = @import("store/backend.zig");

const builtin = @import("builtin");
const common = @import("common");
const std = @import("std");
