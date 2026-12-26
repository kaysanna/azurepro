const Phases = @This();
const pb = @import("proto").pb;

weights: []const u32,
full_hp: f32,
weight_sum: f32,
index: usize = 0,
pending: ?struct { source: ?u64 } = null,
history: DamageHistory = .{},
completed_id: ?u32 = null,

pub fn init(weights: []const u32, full_hp: f32) ?Phases {
    if (weights.len < 2 or !(full_hp >= 1 and full_hp < 0x1p31)) return null;
    var sum: u32 = 0;
    for (weights) |weight| sum += weight;
    const phases: Phases = .{ .weights = weights, .full_hp = full_hp, .weight_sum = @floatFromInt(sum) };
    for (0..weights.len) |index| {
        if (phases.maximumAt(index) == 0) return null;
    }
    return phases;
}

fn pool(phases: Phases, weight: u32) u32 {
    const ratio = @as(f32, @floatFromInt(weight)) / phases.weight_sum;
    return @intFromFloat(phases.full_hp * ratio);
}

fn maximumAt(phases: Phases, index: usize) u32 {
    if (index + 1 < phases.weights.len) return phases.pool(phases.weights[index]);
    var remaining: u32 = @intFromFloat(phases.full_hp);
    for (phases.weights[0..index]) |weight| remaining -|= phases.pool(weight);
    return remaining;
}

pub fn maximum(phases: Phases) u32 {
    return phases.maximumAt(phases.index);
}

pub fn hasNext(phases: *const Phases) bool {
    return phases.index + 1 < phases.weights.len;
}

pub fn queueAdvance(phases: *Phases, source: ?u64) void {
    phases.pending = .{ .source = source };
}

pub fn advance(phases: *Phases, guid: u64) ?pb.ObjBattlePhaseInfo {
    const pending = phases.pending orelse return null;
    phases.index += 1;
    phases.pending = null;
    phases.completed_id = phases.history.latest;
    var info = phases.snapshot(guid);
    info.from_id = pending.source;
    return info;
}

pub fn snapshot(phases: Phases, guid: u64) pb.ObjBattlePhaseInfo {
    return .{ .uuid = guid, .phase = @intCast(phases.index), .max_hp = phases.maximum() };
}

pub fn acceptDamage(phases: *Phases, damage_id: ?u32) bool {
    const id = damage_id orelse return true;
    if (id == 0 or id > DamageHistory.limit) return true;
    if (phases.completed_id) |boundary| {
        const offset = DamageHistory.distance(boundary, id);
        if (offset == 0 or offset > DamageHistory.limit / 2) return false;
    }
    return phases.history.record(id);
}

pub const DamageHistory = struct {
    const limit = 0x7fff_ffff;
    latest: ?u32 = null,
    seen: u64 = 0,

    fn distance(from: u32, to: u32) u32 {
        return if (to >= from) to - from else limit - from + to;
    }

    pub fn accept(history: *DamageHistory, damage_id: ?u32) bool {
        const id = damage_id orelse return true;
        return id == 0 or id > limit or history.record(id);
    }

    fn record(history: *DamageHistory, id: u32) bool {
        const latest = history.latest orelse {
            history.latest = id;
            history.seen = 1;
            return true;
        };
        const forward = distance(latest, id);
        if (forward == 0) return false;
        if (forward <= limit / 2) {
            history.latest = id;
            history.seen = if (forward >= 64) 1 else (history.seen << @as(u6, @intCast(forward))) | 1;
            return true;
        }
        const behind = limit - forward;
        if (behind >= 64) return false;
        const mask = @as(u64, 1) << @as(u6, @intCast(behind));
        if (history.seen & mask != 0) return false;
        history.seen |= mask;
        return true;
    }
};
