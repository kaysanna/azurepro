pub const feature: u32 = 1;
pub const favor_level: u32 = 1;
pub const favor_factor_raw: u32 = 900;
pub const daily_reset_hour: u32 = 4;
pub const favor_daily_max: u16 = 500;
pub const favor_caress_daily_max: u16 = 50;
pub const favor_caress_gain: u16 = 50;
pub const favor_potential_fruit_gain: u16 = 5;
pub const FavorAttribute = struct { id: u16, value: u16 };
pub const Favor = struct { level: u8, upgrade_exp: u16, inheritance_raw: u16, hero: [4]FavorAttribute };
pub const favor = [_]Favor{
    .{ .level = 1, .upgrade_exp = 50, .inheritance_raw = 900, .hero = .{ .{ .id = 2001, .value = 10 }, .{ .id = 2003, .value = 2 }, .{ .id = 2005, .value = 40 }, .{ .id = 2229, .value = 5 } } },
    .{ .level = 2, .upgrade_exp = 100, .inheritance_raw = 1000, .hero = .{ .{ .id = 2001, .value = 20 }, .{ .id = 2003, .value = 4 }, .{ .id = 2005, .value = 80 }, .{ .id = 2229, .value = 10 } } },
    .{ .level = 3, .upgrade_exp = 200, .inheritance_raw = 1100, .hero = .{ .{ .id = 2001, .value = 30 }, .{ .id = 2003, .value = 6 }, .{ .id = 2005, .value = 120 }, .{ .id = 2229, .value = 15 } } },
    .{ .level = 4, .upgrade_exp = 400, .inheritance_raw = 1200, .hero = .{ .{ .id = 2001, .value = 40 }, .{ .id = 2003, .value = 8 }, .{ .id = 2005, .value = 160 }, .{ .id = 2229, .value = 20 } } },
    .{ .level = 5, .upgrade_exp = 600, .inheritance_raw = 1300, .hero = .{ .{ .id = 2001, .value = 50 }, .{ .id = 2003, .value = 10 }, .{ .id = 2005, .value = 200 }, .{ .id = 2229, .value = 25 } } },
    .{ .level = 6, .upgrade_exp = 800, .inheritance_raw = 1400, .hero = .{ .{ .id = 2001, .value = 60 }, .{ .id = 2003, .value = 12 }, .{ .id = 2005, .value = 240 }, .{ .id = 2229, .value = 30 } } },
    .{ .level = 7, .upgrade_exp = 1000, .inheritance_raw = 1500, .hero = .{ .{ .id = 2001, .value = 70 }, .{ .id = 2003, .value = 14 }, .{ .id = 2005, .value = 280 }, .{ .id = 2229, .value = 35 } } },
    .{ .level = 8, .upgrade_exp = 2000, .inheritance_raw = 1600, .hero = .{ .{ .id = 2001, .value = 80 }, .{ .id = 2003, .value = 16 }, .{ .id = 2005, .value = 320 }, .{ .id = 2229, .value = 40 } } },
    .{ .level = 9, .upgrade_exp = 3000, .inheritance_raw = 1700, .hero = .{ .{ .id = 2001, .value = 90 }, .{ .id = 2003, .value = 18 }, .{ .id = 2005, .value = 360 }, .{ .id = 2229, .value = 45 } } },
    .{ .level = 10, .upgrade_exp = 0, .inheritance_raw = 1800, .hero = .{ .{ .id = 2001, .value = 100 }, .{ .id = 2003, .value = 20 }, .{ .id = 2005, .value = 400 }, .{ .id = 2229, .value = 50 } } },
};
pub const Training = struct { attr_id: u32, talent_id: u8, fruit_id: u32, hobby_raw: i32, is_ratio: bool };
pub const training = [_]Training{
    .{ .attr_id = 1, .talent_id = 1, .fruit_id = 1700001, .hobby_raw = 100, .is_ratio = false },
    .{ .attr_id = 5, .talent_id = 2, .fruit_id = 1700002, .hobby_raw = 100, .is_ratio = false },
    .{ .attr_id = 3, .talent_id = 3, .fruit_id = 1700003, .hobby_raw = 100, .is_ratio = false },
    .{ .attr_id = 7, .talent_id = 4, .fruit_id = 1700005, .hobby_raw = 0, .is_ratio = true },
    .{ .attr_id = 230, .talent_id = 5, .fruit_id = 1700004, .hobby_raw = 100, .is_ratio = false },
    .{ .attr_id = 229, .talent_id = 6, .fruit_id = 1700006, .hobby_raw = 100, .is_ratio = false },
};
pub const Inheritance = struct { base_id: u32, percent_id: u32, extra_id: u32, pet_id: u32, adjustment: i32 };
pub const inheritance = [_]Inheritance{
    .{ .base_id = 1, .percent_id = 1001, .extra_id = 2001, .pet_id = 2001, .adjustment = 0 },
    .{ .base_id = 3, .percent_id = 1003, .extra_id = 2003, .pet_id = 2003, .adjustment = 0 },
    .{ .base_id = 5, .percent_id = 1005, .extra_id = 2005, .pet_id = 2005, .adjustment = 0 },
};
