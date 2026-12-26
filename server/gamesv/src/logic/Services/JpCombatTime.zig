const JpCombatTime = @This();

campaign: PauseClock = .{},
legacy_weakness: PauseClock = .{},
local: LocalClock = .{},

pub fn weaknessNow(time: *JpCombatTime, receipt_ms: u64) u64 {
    return time.local.now() orelse time.legacy_weakness.now(receipt_ms);
}

pub fn reportLocal(time: *JpCombatTime, values: []const u64, receipt_ms: u64) bool {
    const sample = LocalClock.Sample.parse(values) orelse return false;
    return time.local.accept(sample, time.weaknessNow(receipt_ms));
}

pub const LocalClock = struct {
    epoch: u64 = 0,
    sequence: u64 = 0,
    last_total_us: u64 = 0,
    elapsed_us: u64 = 0,
    anchor_ms: u64 = 0,

    pub const Sample = struct {
        epoch: u64,
        sequence: u64,
        total_us: u64,

        pub fn parse(values: []const u64) ?Sample {
            if (values.len != 4 or values[0] != 1 or values[1] == 0 or values[2] == 0) return null;
            return .{ .epoch = values[1], .sequence = values[2], .total_us = values[3] };
        }
    };

    pub fn now(clock: *const LocalClock) ?u64 {
        if (clock.epoch == 0) return null;
        return clock.anchor_ms +| clock.elapsed_us / 1000;
    }

    pub fn accept(clock: *LocalClock, sample: Sample, fallback_ms: u64) bool {
        if (sample.epoch < clock.epoch or sample.epoch == 0 or sample.sequence == 0) return false;
        if (sample.epoch == clock.epoch) {
            if (sample.sequence <= clock.sequence or sample.total_us < clock.last_total_us) return false;
            clock.elapsed_us +|= sample.total_us - clock.last_total_us;
        } else if (clock.epoch == 0) {
            clock.anchor_ms = fallback_ms;
        }
        clock.epoch = sample.epoch;
        clock.sequence = sample.sequence;
        clock.last_total_us = sample.total_us;
        return true;
    }
};

pub const PauseClock = struct {
    last_event: ?u64 = null,
    pause_started_ms: ?u64 = null,
    paused_ms: u64 = 0,
    last_receipt_ms: u64 = 0,

    pub fn now(clock: *PauseClock, receipt_ms: u64) u64 {
        const receipt = clock.observeReceipt(receipt_ms);
        return (clock.pause_started_ms orelse receipt) -| clock.paused_ms;
    }

    pub fn totalPaused(clock: *PauseClock, receipt_ms: u64) u64 {
        const receipt = clock.observeReceipt(receipt_ms);
        return clock.paused_ms +| if (clock.pause_started_ms) |start| receipt -| start else 0;
    }

    pub fn setPaused(clock: *PauseClock, event: u64, pause: bool, receipt_ms: u64) bool {
        if (clock.last_event) |previous| {
            if (event <= previous) return false;
        }
        const receipt = clock.observeReceipt(receipt_ms);
        clock.last_event = event;
        if (pause == (clock.pause_started_ms != null)) return false;
        if (pause) {
            clock.pause_started_ms = receipt;
        } else {
            clock.paused_ms +|= receipt -| clock.pause_started_ms.?;
            clock.pause_started_ms = null;
        }
        return true;
    }

    fn observeReceipt(clock: *PauseClock, receipt_ms: u64) u64 {
        clock.last_receipt_ms = @max(clock.last_receipt_ms, receipt_ms);
        return clock.last_receipt_ms;
    }
};
