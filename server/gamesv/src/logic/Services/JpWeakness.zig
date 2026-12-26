const JpWeakness = @This();

pub const Profile = struct {
    maximum: i32,
    joint_strike_threshold: u32,
    recovery_delay_ms: u64,
    recovery_rate: f64,
    break_ms: u64,
    ending_ms: u64,
};

pub const Gauge = struct {
    profile: Profile,
    points: f64,
    state: State = .normal,
    last_damage_ms: ?u64 = null,
    break_started_ms: u64 = 0,
    advanced_ms: u64,

    const State = enum(u32) { normal = 0, breaking = 1, ending = 2 };

    pub fn init(profile: Profile, now: u64) Gauge {
        return .{
            .profile = profile,
            .points = @floatFromInt(profile.maximum),
            .advanced_ms = now,
        };
    }

    pub fn canJointStrike(gauge: *const Gauge) bool {
        const points = gauge.wholePoints();
        return gauge.state == .normal and points > 0 and
            @as(i64, points) * 10_000 <= @as(i64, gauge.profile.maximum) * gauge.profile.joint_strike_threshold;
    }

    pub fn deplete(gauge: *Gauge, delta: i32, force: bool, now: u64) bool {
        if (gauge.state != .normal or gauge.points == 0 or delta >= 0) return false;
        if (force and !gauge.canJointStrike()) return false;
        gauge.points = if (force) 0 else @max(0, gauge.points + @as(f64, @floatFromInt(delta)));
        gauge.last_damage_ms = now;
        gauge.advanced_ms = now;
        gauge.enterBreakIfEmpty(now);
        return true;
    }

    pub fn adjust(gauge: *Gauge, delta: f32, now: u64) bool {
        const maximum: f64 = @floatFromInt(gauge.profile.maximum);
        const previous = gauge.points;
        gauge.points = std.math.clamp(gauge.points + @as(f64, delta), 0, maximum);
        gauge.enterBreakIfEmpty(now);
        return gauge.points != previous;
    }

    fn enterBreakIfEmpty(gauge: *Gauge, now: u64) void {
        if (gauge.state != .normal or gauge.points != 0) return;
        gauge.state = .breaking;
        gauge.break_started_ms = now;
    }

    pub fn advance(gauge: *Gauge, now: u64) bool {
        if (now <= gauge.advanced_ms) return false;
        const old_state = gauge.state;
        const old_points = gauge.wholePoints();
        const maximum: f64 = @floatFromInt(gauge.profile.maximum);
        if (gauge.state != .normal) {
            const elapsed = now -| gauge.break_started_ms;
            if (elapsed >= gauge.profile.break_ms) {
                gauge.points = maximum;
                gauge.state = if (elapsed - gauge.profile.break_ms < gauge.profile.ending_ms) .ending else .normal;
            } else {
                gauge.points = maximum * @as(f64, @floatFromInt(elapsed)) / @as(f64, @floatFromInt(gauge.profile.break_ms));
            }
        } else if (gauge.points < maximum) {
            const recovery_start = if (gauge.last_damage_ms) |last_damage| last_damage +| gauge.profile.recovery_delay_ms else gauge.advanced_ms;
            const active_ms = now -| @max(recovery_start, gauge.advanced_ms);
            const recovery = @as(f64, @floatFromInt(active_ms)) * gauge.profile.recovery_rate * maximum / 1000;
            gauge.points = @min(maximum, gauge.points + recovery);
        }
        gauge.advanced_ms = now;
        return gauge.state != old_state or gauge.wholePoints() != old_points;
    }

    pub fn snapshot(gauge: *const Gauge, target: u64, attacker: ?u64) pb.BreakInfo {
        return .{
            .tarId = target,
            .attackerId = attacker,
            .val = .{
                .val = gauge.wholePoints(),
                .max_val = gauge.profile.maximum,
                .weak_state = @intFromEnum(gauge.state),
            },
        };
    }

    fn wholePoints(gauge: *const Gauge) i32 {
        return @intFromFloat(gauge.points);
    }
};

gauges: std.AutoArrayHashMapUnmanaged(u64, Gauge) = .empty,
last_sequence: ?u32 = null,

pub fn clear(weakness: *JpWeakness) void {
    weakness.gauges.clearRetainingCapacity();
}

pub fn deinit(weakness: *JpWeakness, gpa: std.mem.Allocator) void {
    weakness.gauges.deinit(gpa);
}

pub fn clearGroup(weakness: *JpWeakness, group: Uuid) void {
    var index: usize = 0;
    while (index < weakness.gauges.count()) {
        if (Uuid.fromInt(weakness.gauges.keys()[index]).sameEnemyGroup(group)) {
            weakness.gauges.swapRemoveAt(index);
        } else {
            index += 1;
        }
    }
}

pub fn acceptSequence(weakness: *JpWeakness, sequence: u32) bool {
    if (weakness.last_sequence) |previous| {
        const distance = sequence -% previous;
        if (distance == 0 or distance >= 0x80000000) return false;
    }
    weakness.last_sequence = sequence;
    return true;
}

pub fn isReport(hurt: pb.HurtInfo) bool {
    return hurt.change_break_val != null and hurt.is_break != null and
        hurt.skill_id == null and hurt.hp_change == null and hurt.cur_hp == null and hurt.real_damage == null and
        hurt.dmg_inc_id == null and hurt.from_sp == null and hurt.tar_sp == null and hurt.delta_sp == null and
        hurt.shield_chg.items.len == 0 and hurt.shield_cur.items.len == 0;
}

pub fn isAuthoredShape(hurt: pb.HurtInfo) bool {
    return isReport(hurt) and hurt.is_break == false and hurt.element_uniqueId != null and
        hurt.hpLocked == null and hurt.element_tempId == null and hurt.cur_phase == null and
        hurt.from_hp == null and hurt.verify_info == null and hurt.dps_debug_info == null;
}

const Adjustment = struct { coefficient: f64, formula: enum { literal, maximum, none } };

pub fn authoredDelta(config: u64, encoded: i32, maximum: i32) ?f32 {
    const row: Adjustment = switch (config) {
        310010028 => .{ .coefficient = 10, .formula = .literal },
        310010039 => .{ .coefficient = -10, .formula = .literal },
        310951408 => .{ .coefficient = -3350, .formula = .maximum },
        400011154 => .{ .coefficient = -9500, .formula = .maximum },
        400064441, 400065993, 400070531, 400072120, 400093080 => .{ .coefficient = -10000, .formula = .maximum },
        400065069, 41000053, 600040 => .{ .coefficient = 10000, .formula = .maximum },
        400086027 => .{ .coefficient = -5000000, .formula = .literal },
        400093107, 400093108 => .{ .coefficient = -800, .formula = .maximum },
        533002 => .{ .coefficient = 0, .formula = .none },
        else => return null,
    };
    const delta: f32 = @bitCast(encoded);
    if (!std.math.isFinite(delta) or delta == 0) return null;
    switch (row.formula) {
        .none => return null,
        .literal => if (@as(f64, delta) != row.coefficient) return null,
        .maximum => {
            const ratio = row.coefficient / 10000;
            const expected = @as(f64, @floatFromInt(maximum)) * ratio;
            const tolerance = @abs(ratio) + 2 * std.math.floatEps(f32) * @abs(expected);
            if (@abs(@as(f64, delta) - expected) > tolerance) return null;
        },
    }
    return delta;
}

pub fn isOnlyReport(message: *const pb.BattleInfoReduce) bool {
    if (message.battle_info.items.len == 0) return false;
    for (message.battle_info.items) |entry| {
        if (entry.element_info != null or entry.attr_change != null or
            !isReport(entry.hurt_info orelse return false)) return false;
    }
    return true;
}

const std = @import("std");
const pb = @import("proto").pb;
const Uuid = @import("../../logic.zig").Uuid;
