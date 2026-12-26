const std = @import("std");
const source = @import("jp_pet_combat_data.zig");

pub const caress_source: u32 = 164;
pub const fruit_source: u32 = 162;

pub const State = struct {
    level: u8 = 1,
    exp: u16 = 0,
    daily_count: u16 = 0,
    daily_timestamp: u32 = 0,
    caressed: bool = false,
    fruit_favor: u16 = 0,

    fn daily(self: State, now: u32) State {
        if (self.daily_timestamp != 0 and resetDay(now) == resetDay(self.daily_timestamp)) return self;
        return .{ .level = self.level, .exp = self.exp, .daily_timestamp = now };
    }

    pub fn recordCaress(self: State, now: u32) State {
        var next = self.daily(now);
        next.daily_count = @min(next.daily_count + 1, source.favor_daily_max);
        return next;
    }

    pub fn grantCaress(self: State, now: u32) error{DailyLimit}!State {
        var next = self.daily(now);
        const current = row(next.level) orelse return error.DailyLimit;
        if (current.upgrade_exp == 0 or next.caressed or next.daily_count >= source.favor_daily_max)
            return error.DailyLimit;
        next.caressed = true;
        next.addExp(caressGain());
        return next;
    }

    pub fn grantPotentialFruit(self: State, now: u32, count: u16) ?State {
        var next = self.daily(now);
        if (next.level == source.favor.len or next.daily_count >= source.favor_daily_max) return null;
        const room = source.favor_daily_max - next.fruit_favor;
        const granted = @min(room, count *| source.favor_potential_fruit_gain);
        if (granted == 0) return null;
        next.fruit_favor += granted;
        next.addExp(granted);
        return next;
    }

    fn addExp(self: *State, amount: u16) void {
        self.exp += amount;
        while (row(self.level)) |level| {
            if (level.upgrade_exp == 0) {
                self.exp = 0;
                return;
            }
            if (self.exp < level.upgrade_exp) return;
            self.exp -= level.upgrade_exp;
            self.level += 1;
        }
    }

    pub fn valid(self: State) bool {
        const current = row(self.level) orelse return false;
        return self.daily_timestamp != 0 and self.daily_count <= source.favor_daily_max and self.fruit_favor <= source.favor_daily_max and
            (if (current.upgrade_exp == 0) self.exp == 0 else self.exp < current.upgrade_exp);
    }
};

fn row(level: u8) ?source.Favor {
    if (level == 0 or level > source.favor.len) return null;
    return source.favor[level - 1];
}

pub fn inheritance(level: u8) u16 {
    return (row(level) orelse source.favor[0]).inheritance_raw;
}

pub fn heroAttributes(level: u8) [4]source.FavorAttribute {
    return (row(level) orelse source.favor[0]).hero;
}

pub fn caressGain() u16 {
    return @min(source.favor_caress_gain, source.favor_caress_daily_max);
}

pub fn resetDay(timestamp: u32) u64 {
    const jp_utc_offset = 9;
    return (@as(u64, timestamp) + (jp_utc_offset - source.daily_reset_hour) * std.time.s_per_hour) / std.time.s_per_day;
}
