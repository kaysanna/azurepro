const half_size = 8 << 20;
const save_every: Io.Duration = .fromMilliseconds(20);

var halves: [2][half_size]u8 = undefined;
var filling: u1 = 0;
var used: usize = 0;
var running = false;
var lines: Lock = .{};
var saving: Lock = .{};

var stopping: std.atomic.Value(bool) = .init(false);
var thread: ?std.Thread = null;
var output: *const fn ([]const u8) void = &writeStderr;

const Lock = struct {
    held: std.atomic.Value(bool) = .init(false),

    fn tryLock(l: *Lock) bool {
        return !l.held.swap(true, .acquire);
    }
    fn lock(l: *Lock) void {
        while (!l.tryLock()) std.Thread.yield() catch {};
    }
    fn unlock(l: *Lock) void {
        l.held.store(false, .release);
    }
};

pub fn start(io: Io) void {
    if (Io.File.stderr().isTty(io) catch true) return;
    begin(io);
}

fn begin(io: Io) void {
    stopping.store(false, .release);
    thread = std.Thread.spawn(.{}, saveUntilStopped, .{io}) catch return;
    lines.lock();
    defer lines.unlock();
    running = true;
}

pub fn stop() void {
    const t = thread orelse return;
    stopping.store(true, .release);
    t.join();
    thread = null;
    lines.lock();
    running = false;
    lines.unlock();
    save();
}

fn saveUntilStopped(io: Io) void {
    while (!stopping.load(.acquire)) {
        save();
        io.sleep(save_every, .awake) catch {};
    }
}

pub fn logFn(comptime level: std.log.Level, comptime scope: @EnumLiteral(), comptime format: []const u8, args: anytype) void {
    const prefix = comptime level.asText() ++ (if (scope == .default) "" else "(" ++ @tagName(scope) ++ ")") ++ ": ";
    for (0..2) |_| {
        switch (append(prefix ++ format ++ "\n", args)) {
            .kept => return if (level == .err) save(),
            .full => save(),
            .off => break,
        }
    }
    std.log.defaultLog(level, scope, format, args);
}

fn append(comptime format: []const u8, args: anytype) enum { kept, full, off } {
    lines.lock();
    defer lines.unlock();
    if (!running) return .off;
    var writer: Io.Writer = .fixed(halves[filling][used..]);
    writer.print(format, args) catch return .full;
    used += writer.end;
    return .kept;
}

fn save() void {
    saving.lock();
    defer saving.unlock();
    lines.lock();
    const batch = take();
    lines.unlock();
    if (batch.len > 0) output(batch);
}

fn take() []const u8 {
    const batch = halves[filling][0..used];
    filling ^= 1;
    used = 0;
    return batch;
}

fn writeStderr(bytes: []const u8) void {
    const io = std.Options.debug_io;
    const previous = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(previous);
    Io.File.stderr().writeStreamingAll(io, bytes) catch {};
}

pub fn panic(message: []const u8, first_trace_addr: ?usize) noreturn {
    if (saving.tryLock() and lines.tryLock()) {
        const batch = take();
        if (batch.len > 0) output(batch);
        running = false;
        lines.unlock();
        saving.unlock();
    }
    std.debug.defaultPanic(message, first_trace_addr);
}

const Io = std.Io;
const std = @import("std");
