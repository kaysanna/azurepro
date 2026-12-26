const std = @import("std");
const winapi = @import("winapi.zig");
const Ptr = ?*anyopaque;
const Method = ?*const anyopaque;
const Update = *const fn (Ptr, Method) callconv(.winapi) void;
const Request = *const fn (Ptr, i64, u64, Method) callconv(.winapi) void;
const IsPause = *const fn (Ptr, Method) callconv(.winapi) bool;
const Status = *const fn (Method) callconv(.winapi) i32;
const Now = *const fn (Method) callconv(.winapi) f64;
const ClassText = *const fn (*const anyopaque) callconv(.c) ?[*:0]const u8;
const Send = *const fn (u32, Ptr, Ptr, bool, u32, Method) callconv(.winapi) void;
const Create = *const fn (Method) callconv(.winapi) Ptr;
const Rent = *const fn (Ptr, i32, Method) callconv(.winapi) void;
const Resolve = *const fn (*usize) callconv(.winapi) void;
const GcNew = *const fn (Ptr, bool) callconv(.c) u32;
const GcFree = *const fn (u32) callconv(.c) void;
extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;
extern "kernel32" fn GetCurrentThreadId() callconv(.winapi) u32;
const MH_CreateHook = @import("jp_hotfix.zig").create;
extern fn MH_RemoveHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_QueueEnableHook(*anyopaque) callconv(.winapi) i32;
extern fn MH_ApplyQueued() callconv(.winapi) i32;

var original_update: Ptr = null;
var original_request: Ptr = null;
var original_start_cull: Ptr = null;
var original_end_cull: Ptr = null;
var is_pause: IsPause = undefined;
var is_multiplayer: IsPause = undefined;
var status: Status = undefined;
var now: Now = undefined;
var class_name: ClassText = undefined;
var class_namespace: ClassText = undefined;
var base_address: usize = 0;
var active = false;
var native_send: Send = undefined;
var create: Create = undefined;
var rent: Rent = undefined;
var resolve: Resolve = undefined;
var gc_new: GcNew = undefined;
var gc_free: GcFree = undefined;
var factory_slot_address: usize = 0;
threadlocal var in_update = false;
threadlocal var in_send = false;
var owner_thread = std.atomic.Value(u32).init(0);
var current_thread: *const fn () u32 = &currentThread;

const Snapshot = struct {
    world: usize,
    manager: usize,
    channel: usize,
    paused: bool,
    now_ms: i64,
    frame: i32,
    local_delta: f32,

    fn scope(self: Snapshot) Scope {
        return .{ .world = self.world, .manager = self.manager, .channel = self.channel };
    }
};

const Scope = struct { world: usize, manager: usize, channel: usize };
const UltimatePauses = struct {
    scope: ?Scope = null,
    behaviors: [32]usize = @splat(0),

    fn inScope(self: *UltimatePauses, scope: Scope) void {
        if (self.scope == null or !std.meta.eql(self.scope.?, scope)) self.* = .{ .scope = scope };
    }

    fn begin(self: *UltimatePauses, behavior: usize) void {
        if (std.mem.indexOfScalar(usize, &self.behaviors, behavior) != null) return;
        const free_slot = std.mem.indexOfScalar(usize, &self.behaviors, 0) orelse {
            std.log.warn("Too many overlapping Ultimate freeze behaviors", .{});
            return;
        };
        self.behaviors[free_slot] = behavior;
    }

    fn end(self: *UltimatePauses, behavior: usize) void {
        if (std.mem.indexOfScalar(usize, &self.behaviors, behavior)) |slot| self.behaviors[slot] = 0;
    }

    fn paused(self: *const UltimatePauses) bool {
        return !std.mem.allEqual(usize, &self.behaviors, 0);
    }
};

const Observation = union(enum) { disconnected, world_unavailable, multiplayer, ready: Snapshot };

const State = struct {
    world: usize = 0,
    manager: usize = 0,
    channel: usize = 0,
    reported: ?bool = null,
    ultimate_pauses: UltimatePauses = .{},
    epoch: u64 = 1,
    local_us: f64 = 0,
    last_frame: ?i32 = null,
    was_connected: bool = false,
    clock_valid: bool = true,
    pause_floor: i64 = 0,

    fn nextPauseStamp(self: *State, milliseconds: i64, native_counter: i64) ?i64 {
        const stamp = @max(milliseconds, native_counter, self.pause_floor);
        if (stamp < 0 or stamp == std.math.maxInt(i64)) return null;
        self.pause_floor = stamp + 1;
        return stamp;
    }

    fn disconnected(self: *State) void {
        if (self.was_connected) {
            std.log.info("Native combat clock session suspended (epoch {d})", .{self.epoch});
            self.epoch +|= 1;
            self.local_us = 0;
            self.clock_valid = true;
        }
        self.was_connected = false;
        self.world = 0;
        self.manager = 0;
        self.channel = 0;
        self.reported = null;
        self.ultimate_pauses = .{};
        self.last_frame = null;
    }

    fn sample(self: *State, s: Snapshot) ?bool {
        if (self.channel != 0 and self.channel != s.channel) self.disconnected();
        if (!self.was_connected) std.log.info("Native combat clock session ready (epoch {d})", .{self.epoch});
        if (self.world != s.world or self.manager != s.manager) self.reported = null;
        self.world = s.world;
        self.manager = s.manager;
        self.channel = s.channel;
        self.was_connected = true;
        if (self.last_frame == null or self.last_frame.? != s.frame) {
            self.last_frame = s.frame;
            const next = self.local_us + @as(f64, s.local_delta) * 1_000_000;
            if (std.math.isFinite(s.local_delta) and s.local_delta >= 0 and next < 18_446_744_073_709_551_616.0) {
                self.local_us = next;
            } else if (self.clock_valid) {
                self.clock_valid = false;
                std.log.warn("Combat local clock invalid native delta or accumulator; feed disabled until reconnect", .{});
            }
        }
        self.ultimate_pauses.inScope(s.scope());
        const paused = s.paused or self.ultimate_pauses.paused();
        if (self.reported != null and self.reported.? == paused) return null;
        self.reported = paused;
        return paused;
    }
};
var state: State = .{};
const private_clock_command = 19990;
const Feed = struct {
    epoch: u64 = 0,
    sequence: u64 = 0,
    total: u64 = 0,
    sent_at: u64 = 0,
};
var feed: Feed = .{};
var send_payload: *const fn ([4]u64) bool = &sendPayload;
var monotonic_ms: *const fn () u64 = &monotonicMs;
var read_snapshot: *const fn () Observation = &readSnapshot;
var read_pause_counter: *const fn (usize) i64 = &readPauseCounter;

fn readPauseCounter(manager: usize) i64 {
    return field(i64, manager, 0xa0);
}

fn monotonicMs() u64 {
    return GetTickCount64();
}

fn currentThread() u32 {
    return GetCurrentThreadId();
}

fn ownsThread() bool {
    const owner = owner_thread.load(.monotonic);
    return owner != 0 and owner == current_thread();
}

fn isUltimate(skill: i32) bool {
    if (std.mem.indexOfScalar(i32, @import("jp_skill_slots").ultimates, skill) != null) return true;
    for (@import("jp_outfit_skills").entries) |outfit| {
        if (outfit.variant == skill) return true;
    }
    return false;
}

fn beginUltimateCull(behavior: usize, skill: i32) void {
    if (!active or !ownsThread() or !isUltimate(skill)) return;
    const snapshot = switch (read_snapshot()) {
        .ready => |s| s,
        else => return,
    };
    if (state.channel != 0 and state.channel != snapshot.channel) state.disconnected();
    state.ultimate_pauses.inScope(snapshot.scope());
    state.ultimate_pauses.begin(behavior);
}

fn endUltimateCull(behavior: usize) void {
    if (active and ownsThread()) state.ultimate_pauses.end(behavior);
}

fn startCull(behavior: Ptr, method: Method) callconv(.winapi) void {
    const stock: Update = @ptrCast(original_start_cull.?);
    const address = @intFromPtr(behavior orelse return stock(behavior, method));
    const skill = field(i32, address, 0x20);
    const before = field(i32, address, 0x88);
    stock(behavior, method);
    const after = field(i32, address, 0x88);
    if (after >= 0 and after != before) beginUltimateCull(address, skill);
}

fn endCull(behavior: Ptr, method: Method) callconv(.winapi) void {
    const stock: Update = @ptrCast(original_end_cull.?);
    stock(behavior, method);
    if (behavior) |object| endUltimateCull(@intFromPtr(object));
}

fn classMatches(object: usize, name: []const u8, namespace: []const u8) bool {
    const class = field(usize, object, 0);
    if (!plausible(class)) return false;
    const n = class_name(@ptrFromInt(class)) orelse return false;
    const ns = class_namespace(@ptrFromInt(class)) orelse return false;
    return std.mem.eql(u8, std.mem.span(n), name) and std.mem.eql(u8, std.mem.span(ns), namespace);
}

fn sendPayload(values: [4]u64) bool {
    const slot: *usize = @ptrFromInt(factory_slot_address);
    resolve(slot);
    if (!plausible(slot.*)) return false;
    const dto = create(@ptrFromInt(slot.*)) orelse return false;
    const handle = gc_new(dto, false);
    if (handle == 0) return false;
    defer gc_free(handle);
    if (!classMatches(@intFromPtr(dto), "CSRepeatedUint64", "Protocal.Cs")) return false;
    rent(dto, 4, null);
    const array = field(usize, @intFromPtr(dto), 0x20);
    if (!plausible(array) or field(usize, array, 0x18) != 4) return false;
    const data: *align(1) [4]u64 = @ptrFromInt(array + 0x20);
    data.* = values;
    native_send(private_clock_command, dto, null, false, 0, null);
    return true;
}

fn flush(force: bool) void {
    if (!active or in_send or !state.was_connected or !state.clock_valid or state.manager == 0) return;
    const tick = monotonic_ms();
    const total: u64 = @intFromFloat(state.local_us);
    const new_epoch = feed.epoch != state.epoch;
    if (force) {
        if (!new_epoch and total == feed.total) return;
    } else if (!new_epoch and tick -| feed.sent_at < 50) return;
    const sequence = if (new_epoch) 1 else std.math.add(u64, feed.sequence, 1) catch {
        state.clock_valid = false;
        return;
    };
    in_send = true;
    defer in_send = false;
    if (!send_payload(.{ 1, state.epoch, sequence, total })) {
        std.log.err("Combat clock DTO validation failed; private clock feed disabled until reconnect", .{});
        state.clock_valid = false;
        return;
    }
    feed = .{ .epoch = state.epoch, .sequence = sequence, .total = total, .sent_at = tick };
}

pub fn beforeSend(command: u32) void {
    if (!active or in_send or !ownsThread()) return;
    if (command == 5001) {
        state.disconnected();
        return;
    }
    if (command == 9100) {
        state.ultimate_pauses = .{};
        state.reported = null;
        return;
    }
    if (command != 10705 and command != 11216) return;
    switch (read_snapshot()) {
        .ready => |s| {
            if (s.world == state.world and s.manager == state.manager and s.channel == state.channel) flush(true);
        },
        .disconnected, .multiplayer => state.disconnected(),
        .world_unavailable => {},
    }
}

fn field(comptime T: type, address: usize, offset: usize) T {
    return @as(*align(1) const T, @ptrFromInt(address + offset)).*;
}

fn plausible(address: usize) bool {
    return address > std.math.maxInt(u32) and address & 7 == 0;
}

fn statics(slot: usize, name: []const u8, namespace: []const u8) ?usize {
    const class = field(usize, slot, 0);
    if (!plausible(class)) return null;
    const n = class_name(@ptrFromInt(class)) orelse return null;
    const ns = class_namespace(@ptrFromInt(class)) orelse return null;
    if (!std.mem.eql(u8, std.mem.span(n), name) or !std.mem.eql(u8, std.mem.span(ns), namespace)) return null;
    const value = field(usize, class, 0xb8);
    return if (plausible(value)) value else null;
}

fn readSnapshot() Observation {
    const net = statics(base_address + 0x12070308, "Singleton`1", "Lens.Framework.Core") orelse return .disconnected;
    const channel_set = field(usize, net, 0);
    if (!plausible(channel_set)) return .disconnected;
    const channel = field(usize, channel_set, 0x18);
    if (!plausible(channel) or status(null) != 4) return .disconnected;
    const azur = statics(base_address + 0x11ed2560, "AzurWorld", "Lens.Gameplay.Modules.Azur") orelse return .world_unavailable;
    const world = field(usize, azur, 0);
    const manager = field(usize, azur, 0x28);
    if (!plausible(world) or !plausible(manager)) return .world_unavailable;
    if (is_multiplayer(@ptrFromInt(world), null)) return .multiplayer;
    const time = statics(base_address + 0x121cd9b8, "TimeManager", "Lens.Gameplay.Modules.BigWorld") orelse return .world_unavailable;
    const ms = now(null);
    if (!std.math.isFinite(ms) or ms < 0 or ms >= 9_223_372_036_854_775_808.0) return .world_unavailable;
    return .{ .ready = .{
        .world = world,
        .manager = manager,
        .channel = channel,
        .paused = is_pause(@ptrFromInt(manager), null),
        .now_ms = @intFromFloat(ms),
        .frame = field(i32, time, 0x34),
        .local_delta = field(f32, time, 0x30),
    } };
}

fn update(manager: Ptr, method: Method) callconv(.winapi) void {
    const stock: Update = @ptrCast(original_update.?);
    const thread = current_thread();
    _ = owner_thread.cmpxchgStrong(0, thread, .monotonic, .monotonic);
    if (!ownsThread()) return stock(manager, method);
    if (in_update) return stock(manager, method);
    in_update = true;
    defer in_update = false;
    stock(manager, method);
    if (!active) return;
    const observed = read_snapshot();
    const s = switch (observed) {
        .disconnected => {
            state.disconnected();
            return;
        },
        .multiplayer => {
            state.disconnected();
            return;
        },
        .world_unavailable => {
            state.ultimate_pauses = .{};
            state.reported = null;
            return;
        },
        .ready => |s| s,
    };
    const edge = state.sample(s);
    flush(edge != null);
    if (edge) |pause| {
        const stamp = state.nextPauseStamp(s.now_ms, read_pause_counter(s.manager)) orelse {
            state.reported = null;
            std.log.err("Native dungeon pause counter exhausted; refusing wrapped timestamp", .{});
            return;
        };
        const send: Request = @ptrCast(original_request.?);
        in_send = true;
        defer in_send = false;
        send(@ptrFromInt(s.manager), stamp, @intFromBool(pause), null);
        state.pause_floor = @max(state.pause_floor, read_pause_counter(s.manager));
        std.log.info("Native dungeon pause report: paused={any} native_ms={d}", .{ pause, stamp });
    }
}

fn forwardRequest(manager: Ptr, milliseconds: i64, pause: u64, method: Method) void {
    const stock: Request = @ptrCast(original_request.?);
    stock(manager, milliseconds, pause, method);
    if (ownsThread() and manager != null)
        state.pause_floor = @max(state.pause_floor, read_pause_counter(@intFromPtr(manager)));
}

fn request(manager: Ptr, milliseconds: i64, pause: u64, method: Method) callconv(.winapi) void {
    if (!active or in_send or !ownsThread()) return forwardRequest(manager, milliseconds, pause, method);
    const s = switch (read_snapshot()) {
        .disconnected => {
            state.disconnected();
            return forwardRequest(manager, milliseconds, pause, method);
        },
        .multiplayer => {
            state.disconnected();
            return forwardRequest(manager, milliseconds, pause, method);
        },
        .world_unavailable => {
            if (@intFromPtr(manager) == state.manager and state.was_connected) return;
            return forwardRequest(manager, milliseconds, pause, method);
        },
        .ready => |s| s,
    };
    if (@intFromPtr(manager) != s.manager) return forwardRequest(manager, milliseconds, pause, method);
}

const Guard = struct { rva: usize, len: usize, digest: []const u8 };
const guards = [_]Guard{
    .{ .rva = 0x6350360, .len = 544, .digest = "ab100acb9c17330f517606903d7b5ae87ce4caf14d3bc28b5fbba97d03e86427" },
    .{ .rva = 0x6350580, .len = 304, .digest = "1aeb4bd2676920cf60caeb32f6c32891827393018d0ec52b35c3eaba438d217b" },
    .{ .rva = 0x156f930, .len = 256, .digest = "b6f58af3a637c2a9fb370b0d91876f37827accd3b504b287e2066cd920b4f8ef" },
    .{ .rva = 0x6349ff0, .len = 2384, .digest = "a5b1f1c71ccd34fc5231beb5b3a5c3a1e43f2457d44e2edd977fdfc13de1d8b6" },
    .{ .rva = 0x635ea60, .len = 320, .digest = "2ec85ea89e2316cebbffbf9a563e57acd17cae667adc07a426e425c44120852a" },
    .{ .rva = 0x635edf0, .len = 2112, .digest = "ce35fb359cb20086295770ff199e8e85e7337156bc334e8f32dcae46e79c06ad" },
    .{ .rva = 0x807f620, .len = 464, .digest = "96eb17828cf0952c0b9fff9f0e5d5d381c2ca0febc049f1def2d8f6b8edeacf0" },
    .{ .rva = 0x7039430, .len = 272, .digest = "f975fe9d4632eeae6125d1dd36d3262cdc6e178c5bee4c4dad64075e03b1a076" },
    .{ .rva = 0x444be60, .len = 112, .digest = "f695c53f8e60701af969d944c8778c8fdc86654b91a042f55b73b171184d9581" },
    .{ .rva = 0x7039310, .len = 288, .digest = "ac92c098739a67c0a8c9e25a2afecc5591e85802fa3fafd9a198d797a69f7b9a" },
    .{ .rva = 0x445725b, .len = 187, .digest = "26c113142e0b748d4fec496ef1c2ec8870fcba6ff7d5fe60b8a30d18ce634005" },
    .{ .rva = 0x44571f1, .len = 12, .digest = "6e51062d8ee59e18fdabd67c75ba1fc54a9be743b180acc233152d90e1fa32b5" },
    .{ .rva = 0x1039870, .len = 32, .digest = "91cc9e0e9eec3cab09bfc182beb9e637c0a128a28efbfe1ca8eb4b5c45fad47a" },
    .{ .rva = 0x70395f0, .len = 80, .digest = "9a91deb918fbb7044dfcb5109f5cfee131faa6c0335252e025249b2515d3bb22" },
    .{ .rva = 0x21e9030, .len = 0x940, .digest = "b9cb05ce3a690af975e443a5807e16ef59f642c15abfd5435a048e5c54f5c7ee" },
    .{ .rva = 0x546ec30, .len = 0x170, .digest = "703e90b5d4e804433bb51b84701f61325d594da6c2d7a26c65eb818f7c49acfa" },
    .{ .rva = 0x546d060, .len = 0xd0, .digest = "8988dc7b9368c7f8254312e655f03a083f9eba0cae07e3efe418d57abdfa469e" },
    .{ .rva = 0x1bc88e0, .len = 0x3b0, .digest = "a2d80886845b39584cfb4674264746c6de6068790ff27b05420864647f772650" },
    .{ .rva = 0x1bc8490, .len = 0x350, .digest = "82bfe7e960eb6cb520abe9ac9c257df7004fc2b7b51cf6bd4f41916583763101" },
    .{ .rva = 0x6351750, .len = 0xd0, .digest = "f84edd4467768e5a8e24b5a044a043f5c2e9765e6b87d657324446040c81129a" },
    .{ .rva = 0x6384cc0, .len = 0x70, .digest = "2a84d67b59fcfd6daa78da3b7af8ab8c601459941c5305e0dfced95e6ff764b5" },
    .{ .rva = 0x6b29350, .len = 0x90, .digest = "0a259cb429da5e3b4d6af7b7b3f772389f403b79bdead5710bc8cef6b6edb3ee" },
    .{ .rva = 0x1665510, .len = 0x60, .digest = "78066ec964a974b234b81321eea528c88e8d70a0cc682ec491d241b56877821e" },
    .{ .rva = 0x63490c0, .len = 0x1b0, .digest = "1004362f255644b104a7533293a9b64ba0b9735f2d10d0d383c0631d7267759a" },
    .{ .rva = 0x6b29560, .len = 0x200, .digest = "2c1f9c2f71540d24c14d73f129b4bdac6e8f9fef6ad315a326d2c80fe46932ce" },
};

fn matches(bytes: []const u8, expected: []const u8) bool {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    var expected_bytes: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&expected_bytes, expected) catch return false;
    return std.mem.eql(u8, &digest, &expected_bytes);
}

pub fn verify(base: usize) !void {
    for (guards) |guard| {
        const bytes: [*]const u8 = @ptrFromInt(base + guard.rva);
        if (!matches(bytes[0..guard.len], guard.digest)) {
            std.log.err("Combat clock unsupported native body at RVA 0x{x}", .{guard.rva});
            return error.UnsupportedCombatClock;
        }
    }
}

pub fn install(base: usize) !void {
    const module: *winapi.HMODULE = @ptrFromInt(base);
    class_name = @ptrCast(winapi.GetProcAddress(module, "il2cpp_class_get_name") orelse return error.MissingCombatClockClassName);
    class_namespace = @ptrCast(winapi.GetProcAddress(module, "il2cpp_class_get_namespace") orelse return error.MissingCombatClockClassNamespace);
    gc_new = @ptrCast(winapi.GetProcAddress(module, "il2cpp_gchandle_new") orelse return error.MissingCombatClockGcHandle);
    gc_free = @ptrCast(winapi.GetProcAddress(module, "il2cpp_gchandle_free") orelse return error.MissingCombatClockGcHandle);
    const hooks = [_]struct { rva: usize, replacement: *const anyopaque, original: *Ptr }{
        .{ .rva = 0x21e9030, .replacement = &update, .original = &original_update },
        .{ .rva = 0x546ec30, .replacement = &request, .original = &original_request },
        .{ .rva = 0x1bc88e0, .replacement = &startCull, .original = &original_start_cull },
        .{ .rva = 0x1bc8490, .replacement = &endCull, .original = &original_end_cull },
    };
    var created: usize = 0;
    errdefer for (hooks[0..created]) |hook| {
        _ = MH_RemoveHook(@ptrFromInt(base + hook.rva));
        hook.original.* = null;
    };
    for (hooks) |hook| {
        if (MH_CreateHook(@ptrFromInt(base + hook.rva), hook.replacement, hook.original) != 0) return error.CombatClockHookFailed;
        created += 1;
    }
    is_pause = @ptrFromInt(base + 0x546d060);
    is_multiplayer = @ptrFromInt(base + 0x6b29560);
    status = @ptrFromInt(base + 0x6351750);
    now = @ptrFromInt(base + 0x6384cc0);
    native_send = @ptrFromInt(base + 0x6350360);
    create = @ptrFromInt(base + 0x807f620);
    rent = @ptrFromInt(base + 0x7039430);
    resolve = @ptrFromInt(base + 0x1039870);
    factory_slot_address = base + 0x121039f0;
    base_address = base;
    for (hooks) |hook| {
        if (MH_QueueEnableHook(@ptrFromInt(base + hook.rva)) != 0) return error.CombatClockHookFailed;
    }
    if (MH_ApplyQueued() != 0) return error.CombatClockHookFailed;
    active = true;
    std.log.info("Native combat clock bridge installed (native pause state, Ultimate freezes and private local delta)", .{});
}
