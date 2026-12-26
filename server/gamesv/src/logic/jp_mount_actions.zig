const tables = @import("../tables.zig");

const units_per_point = 100;
pub const max_balance: u32 = tables.game.pet_satiety_max_value * units_per_point;

pub const Action = enum(u32) {
    jump = 1,
    dash = 2,
    skill = 3,
};

fn authoredCost(row: tables.mount.Entry, action: Action) f32 {
    return switch (action) {
        .jump => row.jump_cost,
        .dash => row.dash_cost,
        .skill => row.skill_cost,
    };
}

pub fn cost(config_id: u32, action: Action) ?u32 {
    const row = tables.mount.getById(config_id) orelse return null;
    const raw = @as(f64, authoredCost(row, action)) * units_per_point;
    if (!(raw >= 0 and raw <= @as(f64, @floatFromInt(max_balance)))) return null;
    const hundredths = @round(raw);
    if (@abs(raw - hundredths) > 0.0001) return null;
    return @intFromFloat(hundredths);
}

pub fn published(balance: u32) u32 {
    return balance / units_per_point + @as(u32, @intFromBool(balance % units_per_point != 0));
}

pub fn isFresh(last: ?u32, next: u32) bool {
    const previous = last orelse return true;
    return @as(i32, @bitCast(next -% previous)) > 0;
}
