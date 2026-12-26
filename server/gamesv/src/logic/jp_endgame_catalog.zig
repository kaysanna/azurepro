const endgame = @import("jp_endgame.zig");
const rewards = @import("jp_endgame_rewards.zig");

pub const rotation_id: u32 = 1001;
pub const end_time: u32 = 1798617600;

pub const buff_sets = [_]endgame.BuffSet{
    .{ .heroes = 17004000, .monsters = 17004004, .choices = .{ 110011, 110012, 110013 }, .elements = .{ 17004100, 17004200, 17004300 } },
    .{ .heroes = 17005000, .monsters = 17005004, .choices = .{ 110021, 110022, 110023 }, .elements = .{ 17005100, 17005200, 17005300 } },
    .{ .heroes = 17006000, .monsters = 17006004, .choices = .{ 110031, 110032, 110033 }, .elements = .{ 17006100, 17006200, 17006300 } },
};

pub const floor_buffs = [_]u8{ 0, 1, 2, 0, 1, 2, 0, 1, 2, 0, 1, 2, 0, 1, 2, 0, 1, 2, 0, 1, 2 };

pub const rows = [_]rewards.Row{
    .{ .level = 2000001, .star_requirement = 3, .pass_rewards = &.{ .{ .item_type = 10, .item_id = 2, .count = 5000 }, .{ .item_type = 10, .item_id = 417, .count = 80 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 60 } } },
    .{ .level = 2000002, .star_requirement = 6, .pass_rewards = &.{ .{ .item_type = 10, .item_id = 2, .count = 5000 }, .{ .item_type = 10, .item_id = 417, .count = 80 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 60 } } },
    .{ .level = 2000003, .star_requirement = 9, .pass_rewards = &.{ .{ .item_type = 10, .item_id = 2, .count = 5000 }, .{ .item_type = 10, .item_id = 417, .count = 80 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 60 } } },
    .{ .level = 2000004, .star_requirement = 12, .pass_rewards = &.{ .{ .item_type = 10, .item_id = 2, .count = 5000 }, .{ .item_type = 10, .item_id = 417, .count = 80 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 60 } } },
    .{ .level = 2000005, .star_requirement = 15, .pass_rewards = &.{ .{ .item_type = 10, .item_id = 2, .count = 5000 }, .{ .item_type = 10, .item_id = 417, .count = 80 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 60 } } },
    .{ .level = 2000006, .star_requirement = 18, .pass_rewards = &.{ .{ .item_type = 10, .item_id = 2, .count = 5000 }, .{ .item_type = 10, .item_id = 417, .count = 80 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 60 } } },
    .{ .level = 2000007, .star_requirement = 21, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 80 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 90 } } },
    .{ .level = 2000008, .star_requirement = 24, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 80 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 90 } } },
    .{ .level = 2000009, .star_requirement = 27, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 80 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 90 } } },
    .{ .level = 2000010, .star_requirement = 30, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 100 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 90 } } },
    .{ .level = 2000011, .star_requirement = 33, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 100 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 90 } } },
    .{ .level = 2000012, .star_requirement = 36, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 100 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 90 } } },
    .{ .level = 2000013, .star_requirement = 39, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 100 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 120 } } },
    .{ .level = 2000014, .star_requirement = 42, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 100 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 120 } } },
    .{ .level = 2000015, .star_requirement = 45, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 100 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 120 } } },
    .{ .level = 2000016, .star_requirement = 48, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 120 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 120 } } },
    .{ .level = 2000017, .star_requirement = 51, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 120 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 120 } } },
    .{ .level = 2000018, .star_requirement = 54, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 120 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 120 } } },
    .{ .level = 2000019, .star_requirement = 57, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 120 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 150 } } },
    .{ .level = 2000020, .star_requirement = 60, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 120 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 150 } } },
    .{ .level = 2000021, .star_requirement = 63, .pass_rewards = &.{ .{ .item_type = 3, .item_id = 400002, .count = 2 }, .{ .item_type = 10, .item_id = 417, .count = 120 } }, .star_rewards = &.{ .{ .item_type = 10, .item_id = 1, .count = 150 } } },
};

pub const stages = [_]endgame.Stage{
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63005, .scene_id = 62091, .map_id = 62091, .entry_point_id = 6209101, .expected_enemy_level = 75, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15612, .pack_ids = &.{ 20000201, 20000201, 20000121, 20000121, 20000121, 20000121 }, .attack_scale = 15000, .hp_scale = 44000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15613, .pack_ids = &.{ 20000202, 20000202, 20000121, 20000121, 20000121, 20000121 }, .attack_scale = 15000, .hp_scale = 44000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63006, .scene_id = 62092, .map_id = 62092, .entry_point_id = 6209201, .expected_enemy_level = 75, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15614, .pack_ids = &.{ 20000193, 20000193, 20000271, 20000271, 20000271, 20000271 }, .attack_scale = 15000, .hp_scale = 44000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15615, .pack_ids = &.{ 20000193, 20000193, 20001186 }, .attack_scale = 15000, .hp_scale = 33000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63020, .scene_id = 62106, .map_id = 62106, .entry_point_id = 6210601, .expected_enemy_level = 75, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15634, .pack_ids = &.{ 20000138, 20000138, 20000250, 20000250, 20000250, 20000250 }, .attack_scale = 15000, .hp_scale = 44000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15635, .pack_ids = &.{ 20000139, 20000139, 20000240, 20000240 }, .attack_scale = 15000, .hp_scale = 66000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63021, .scene_id = 62107, .map_id = 62107, .entry_point_id = 6210701, .expected_enemy_level = 75, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15636, .pack_ids = &.{ 20000107, 20000107, 20000102, 20000102, 20000102, 20000102 }, .attack_scale = 15000, .hp_scale = 35000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15637, .pack_ids = &.{ 20001052, 20000220, 20000220 }, .attack_scale = 15000, .hp_scale = 39000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63035, .scene_id = 62121, .map_id = 62121, .entry_point_id = 6212101, .expected_enemy_level = 75, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15658, .pack_ids = &.{ 20000020, 20000020, 20000020, 20000020, 20000259, 20000259 }, .attack_scale = 15000, .hp_scale = 44000, .weakness_scale = 12000 },
        .{ .point_id = 6, .group_id = 15659, .pack_ids = &.{ 20000021, 20000021, 20000021, 20000021, 20000259, 20000259 }, .attack_scale = 15000, .hp_scale = 44000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63036, .scene_id = 62122, .map_id = 62122, .entry_point_id = 6212201, .expected_enemy_level = 75, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15660, .pack_ids = &.{ 20000231, 20000232 }, .attack_scale = 15000, .hp_scale = 141000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63007, .scene_id = 62093, .map_id = 62093, .entry_point_id = 6209301, .expected_enemy_level = 80, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15616, .pack_ids = &.{ 20000183, 20000183, 20000183, 20000183, 20000016, 20000016, 20000016, 20000016 }, .attack_scale = 15000, .hp_scale = 33000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15617, .pack_ids = &.{ 20000184, 20000184, 20000184, 20000065, 20000065, 20000065 }, .attack_scale = 15000, .hp_scale = 44000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63008, .scene_id = 62094, .map_id = 62094, .entry_point_id = 6209401, .expected_enemy_level = 80, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15618, .pack_ids = &.{ 20000231, 20000232 }, .attack_scale = 15000, .hp_scale = 177000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63022, .scene_id = 62108, .map_id = 62108, .entry_point_id = 6210801, .expected_enemy_level = 80, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15638, .pack_ids = &.{ 20000273, 20000273, 20000169, 20000169, 20000169, 20000169 }, .attack_scale = 15000, .hp_scale = 44000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15639, .pack_ids = &.{ 20000254, 20000254, 20000169, 20000169, 20000169, 20000169 }, .attack_scale = 15000, .hp_scale = 44000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63023, .scene_id = 62109, .map_id = 62109, .entry_point_id = 6210901, .expected_enemy_level = 80, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15640, .pack_ids = &.{ 20000257, 20000257, 20000257, 20000257, 20000105, 20000105, 20000105, 20000105 }, .attack_scale = 15000, .hp_scale = 33000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15641, .pack_ids = &.{ 20001161, 20000007, 20000007 }, .attack_scale = 15000, .hp_scale = 34000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63037, .scene_id = 62123, .map_id = 62123, .entry_point_id = 6212301, .expected_enemy_level = 80, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15661, .pack_ids = &.{ 20000274, 20000274, 20000274, 20000274, 20000210, 20000210, 20000210, 20000210 }, .attack_scale = 15000, .hp_scale = 33000, .weakness_scale = 12000 },
        .{ .point_id = 6, .group_id = 15662, .pack_ids = &.{ 20000252, 20000252, 20000210, 20000210, 20000210, 20000210 }, .attack_scale = 15000, .hp_scale = 44000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63038, .scene_id = 62124, .map_id = 62124, .entry_point_id = 6212401, .expected_enemy_level = 80, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15663, .pack_ids = &.{ 20000256, 20000256, 20000256, 20000256, 20000147, 20000147 }, .attack_scale = 15000, .hp_scale = 35000, .weakness_scale = 12000 },
        .{ .point_id = 6, .group_id = 15664, .pack_ids = &.{ 20001159, 20000148, 20000148 }, .attack_scale = 15000, .hp_scale = 41000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63009, .scene_id = 62095, .map_id = 62095, .entry_point_id = 6209501, .expected_enemy_level = 85, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15619, .pack_ids = &.{20002037}, .attack_scale = 15000, .hp_scale = 34000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63010, .scene_id = 62096, .map_id = 62096, .entry_point_id = 6209601, .expected_enemy_level = 85, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15620, .pack_ids = &.{ 20000128, 20000128, 20000128, 20000128, 20000127, 20000127 }, .attack_scale = 15000, .hp_scale = 34000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15621, .pack_ids = &.{ 20000272, 20000128, 20000128, 20000128, 20000128 }, .attack_scale = 15000, .hp_scale = 26000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63024, .scene_id = 62110, .map_id = 62110, .entry_point_id = 6211002, .expected_enemy_level = 85, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15642, .pack_ids = &.{20002038}, .attack_scale = 15000, .hp_scale = 34000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63025, .scene_id = 62111, .map_id = 62111, .entry_point_id = 6211101, .expected_enemy_level = 85, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15643, .pack_ids = &.{ 20000125, 20000125, 20000125, 20000125, 20000113, 20000113 }, .attack_scale = 15000, .hp_scale = 34000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15644, .pack_ids = &.{ 20001056, 20000113, 20000113 }, .attack_scale = 15000, .hp_scale = 41000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63039, .scene_id = 62125, .map_id = 62125, .entry_point_id = 6212501, .expected_enemy_level = 85, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15665, .pack_ids = &.{ 20001057, 20000128, 20000128 }, .attack_scale = 15000, .hp_scale = 34000, .weakness_scale = 12000 },
        .{ .point_id = 6, .group_id = 15666, .pack_ids = &.{ 20000272, 20000139, 20000139 }, .attack_scale = 15000, .hp_scale = 34000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63040, .scene_id = 62126, .map_id = 62126, .entry_point_id = 6212601, .expected_enemy_level = 85, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15667, .pack_ids = &.{ 20000132, 20000132, 20000132, 20000132, 20000132, 20000132 }, .attack_scale = 15000, .hp_scale = 34000, .weakness_scale = 12000 },
        .{ .point_id = 6, .group_id = 15668, .pack_ids = &.{ 20000053, 20000265, 20000265 }, .attack_scale = 15000, .hp_scale = 41000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63011, .scene_id = 62097, .map_id = 62097, .entry_point_id = 6209701, .expected_enemy_level = 90, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15622, .pack_ids = &.{ 20000265, 20000265, 20000265, 20000265, 20000106, 20000106 }, .attack_scale = 15000, .hp_scale = 41000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15623, .pack_ids = &.{ 20001172, 20000106, 20000106 }, .attack_scale = 15000, .hp_scale = 50000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63012, .scene_id = 62098, .map_id = 62098, .entry_point_id = 6209801, .expected_enemy_level = 90, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15624, .pack_ids = &.{20002005}, .attack_scale = 15000, .hp_scale = 42000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63026, .scene_id = 62112, .map_id = 62112, .entry_point_id = 6211201, .expected_enemy_level = 90, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15645, .pack_ids = &.{20002039}, .attack_scale = 15000, .hp_scale = 42000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63027, .scene_id = 62113, .map_id = 62113, .entry_point_id = 6211301, .expected_enemy_level = 90, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15646, .pack_ids = &.{ 20000140, 20000140, 20000239, 20000239, 20000239, 20000239 }, .attack_scale = 15000, .hp_scale = 41000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15647, .pack_ids = &.{ 20001062, 20000239, 20000239 }, .attack_scale = 15000, .hp_scale = 50000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63041, .scene_id = 62127, .map_id = 62127, .entry_point_id = 6212701, .expected_enemy_level = 90, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15669, .pack_ids = &.{ 20000210, 20000210, 20000257, 20000257 }, .attack_scale = 15000, .hp_scale = 46000, .weakness_scale = 12000 },
        .{ .point_id = 6, .group_id = 15670, .pack_ids = &.{20002043}, .attack_scale = 15000, .hp_scale = 29000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63042, .scene_id = 62128, .map_id = 62128, .entry_point_id = 6212801, .expected_enemy_level = 90, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15671, .pack_ids = &.{20002031}, .attack_scale = 15000, .hp_scale = 42000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63013, .scene_id = 62099, .map_id = 62099, .entry_point_id = 6209901, .expected_enemy_level = 95, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15625, .pack_ids = &.{ 20000252, 20000252, 20000241, 20000241, 20000241, 20000241 }, .attack_scale = 15000, .hp_scale = 30000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15626, .pack_ids = &.{20002041}, .attack_scale = 15000, .hp_scale = 28000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63014, .scene_id = 62100, .map_id = 62100, .entry_point_id = 6210002, .expected_enemy_level = 95, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15627, .pack_ids = &.{ 20001172, 20001056 }, .attack_scale = 15000, .hp_scale = 28000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15628, .pack_ids = &.{20002030}, .attack_scale = 15000, .hp_scale = 28000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63028, .scene_id = 62114, .map_id = 62114, .entry_point_id = 6211401, .expected_enemy_level = 95, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15648, .pack_ids = &.{ 20000247, 20000247, 20000247, 20000247, 20000208, 20000208 }, .attack_scale = 15000, .hp_scale = 26000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15649, .pack_ids = &.{20002067}, .attack_scale = 15000, .hp_scale = 24000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63029, .scene_id = 62115, .map_id = 62115, .entry_point_id = 6211501, .expected_enemy_level = 95, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15650, .pack_ids = &.{20002068}, .attack_scale = 15000, .hp_scale = 34000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63043, .scene_id = 62129, .map_id = 62129, .entry_point_id = 6212901, .expected_enemy_level = 95, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15672, .pack_ids = &.{ 20000202, 20000202, 20000202, 20000202, 20000151, 20000151 }, .attack_scale = 15000, .hp_scale = 30000, .weakness_scale = 12000 },
        .{ .point_id = 6, .group_id = 15673, .pack_ids = &.{20002030}, .attack_scale = 15000, .hp_scale = 28000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63044, .scene_id = 62130, .map_id = 62130, .entry_point_id = 6213001, .expected_enemy_level = 95, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15674, .pack_ids = &.{20002021}, .attack_scale = 15000, .hp_scale = 40000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63015, .scene_id = 62101, .map_id = 62101, .entry_point_id = 6210101, .expected_enemy_level = 100, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15629, .pack_ids = &.{20002026}, .attack_scale = 15000, .hp_scale = 50000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63016, .scene_id = 62102, .map_id = 62102, .entry_point_id = 6210201, .expected_enemy_level = 100, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 7, .group_id = 15681, .pack_ids = &.{ 20000239, 20000239, 20000239, 20000239, 20000257, 20000257 }, .attack_scale = 15000, .hp_scale = 36000, .weakness_scale = 10000 },
        .{ .point_id = 5, .group_id = 15630, .pack_ids = &.{20002043}, .attack_scale = 15000, .hp_scale = 35000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63030, .scene_id = 62116, .map_id = 62116, .entry_point_id = 6211601, .expected_enemy_level = 100, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15651, .pack_ids = &.{ 20000252, 20000252, 20000257, 20000257, 20000257 }, .attack_scale = 15000, .hp_scale = 39000, .weakness_scale = 10000 },
        .{ .point_id = 7, .group_id = 15683, .pack_ids = &.{20002041}, .attack_scale = 15000, .hp_scale = 31000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63031, .scene_id = 62117, .map_id = 62117, .entry_point_id = 6211701, .expected_enemy_level = 100, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15652, .pack_ids = &.{ 20001062, 20001036 }, .attack_scale = 15000, .hp_scale = 33000, .weakness_scale = 10000 },
        .{ .point_id = 7, .group_id = 15686, .pack_ids = &.{20002033}, .attack_scale = 15000, .hp_scale = 33000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63045, .scene_id = 62131, .map_id = 62131, .entry_point_id = 6213101, .expected_enemy_level = 100, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15675, .pack_ids = &.{20002012}, .attack_scale = 15000, .hp_scale = 54000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63046, .scene_id = 62132, .map_id = 62132, .entry_point_id = 6213201, .expected_enemy_level = 100, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15677, .pack_ids = &.{ 20001166, 20001157 }, .attack_scale = 15000, .hp_scale = 38000, .weakness_scale = 12000 },
        .{ .point_id = 7, .group_id = 15678, .pack_ids = &.{20002026}, .attack_scale = 15000, .hp_scale = 38000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63017, .scene_id = 62103, .map_id = 62103, .entry_point_id = 6210301, .expected_enemy_level = 105, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15631, .pack_ids = &.{20002020}, .attack_scale = 15000, .hp_scale = 69000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63019, .scene_id = 62105, .map_id = 62105, .entry_point_id = 6210501, .expected_enemy_level = 105, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 13, .group_id = 15682, .pack_ids = &.{ 20000102, 20000102, 20000102, 20000220, 20000220 }, .attack_scale = 15000, .hp_scale = 60000, .weakness_scale = 10000 },
        .{ .point_id = 1, .group_id = 15633, .pack_ids = &.{20002061}, .attack_scale = 15000, .hp_scale = 48000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63032, .scene_id = 62118, .map_id = 62118, .entry_point_id = 6211801, .expected_enemy_level = 105, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15653, .pack_ids = &.{ 20000184, 20000184, 20000065, 20000065 }, .attack_scale = 15000, .hp_scale = 75000, .weakness_scale = 10000 },
        .{ .point_id = 6, .group_id = 15654, .pack_ids = &.{20002059}, .attack_scale = 15000, .hp_scale = 48000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63034, .scene_id = 62120, .map_id = 62120, .entry_point_id = 6212002, .expected_enemy_level = 105, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15657, .pack_ids = &.{20002042}, .attack_scale = 15000, .hp_scale = 69000, .weakness_scale = 10000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63047, .scene_id = 62133, .map_id = 62133, .entry_point_id = 6213301, .expected_enemy_level = 105, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 5, .group_id = 15676, .pack_ids = &.{20002018}, .attack_scale = 15000, .hp_scale = 73000, .weakness_scale = 12000 },
    } } },
    .{ .light_point_id = 3, .entry = .{ .mode = .abyss, .door_id = 0, .order = 0, .dungeon_id = 63048, .scene_id = 62134, .map_id = 62134, .entry_point_id = 6213401, .expected_enemy_level = 105, .time_limit_seconds = 600, .waves = &.{
        .{ .point_id = 7, .group_id = 15685, .pack_ids = &.{ 20000128, 20000128, 20000128, 20000065, 20000065 }, .attack_scale = 15000, .hp_scale = 64000, .weakness_scale = 12000 },
        .{ .point_id = 5, .group_id = 15679, .pack_ids = &.{20002017}, .attack_scale = 15000, .hp_scale = 51000, .weakness_scale = 12000 },
    } } },
};
