const std = @import("std");
const logic = @import("logic.zig");
const tables = @import("tables.zig");
const Player = logic.PlayerStore;
fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn number(text: []const u8) !u32 {
    return std.fmt.parseInt(u32, text, 10) catch error.InvalidNumber;
}
fn heroId(text: []const u8) !Player.Hero.ID {
    return std.enums.fromInt(Player.Hero.ID, try number(text)) orelse error.UnknownHero;
}

fn checkLevel(cfg: tables.soulessence.Entry, rank: tables.soulessence_rank.Entry, level: u32) !void {
    if (level < 1 or level > rank.rank_level_limit or
        tables.soulessence_value.getById(cfg.attribute * 1000 + level) == null)
        return error.InvalidLevel;
}

fn checkStars(cfg: tables.soulessence.Entry, stars: u32) !void {
    if (stars < 1 or stars > std.math.maxInt(u8) or
        tables.skill_level.getByIdAndLevel(cfg.reishi_skill, stars) == null)
        return error.InvalidStars;
}

pub fn change(gpa: std.mem.Allocator, player: *Player, args: []const [:0]const u8) !void {
    if (args.len == 2 and eq(args[1], "rarity-preset")) {
        var four: usize = 0;
        var five: usize = 0;
        var it = player.soul_essence.item_map.iterator();
        while (it.next()) |entry| {
            const cfg = tables.soulessence.getById(tables.soulessence.configId(entry.key_ptr.*)) orelse return error.InvalidConfig;
            const value: u32 = switch (cfg.rarity) {
                3 => 5,
                4 => 1,
                else => continue,
            };
            try checkStars(cfg, value);
            entry.value_ptr.stars = @enumFromInt(value);
            if (cfg.rarity == 3) four += 1 else five += 1;
        }
        @import("ctl_output.zig").print("Set {d} owned 4-star Anima to R5 and {d} owned 5-star Anima to R1.\n", .{ four, five });
        return;
    }
    if (args.len < 3) return error.InvalidArguments;
    if (eq(args[1], "unequip")) {
        if (args.len != 3) return error.InvalidArguments;
        const hero = player.hero.item_map.getPtr(try heroId(args[2])) orelse return error.HeroNotOwned;
        if (hero.soul_essence_id != 0) {
            const item = player.soul_essence.item_map.getPtr(hero.soul_essence_id) orelse return error.InvalidSoulLink;
            item.hero_id = 0;
            hero.soul_essence_id = 0;
        }
        return;
    }
    const id = try number(args[2]);
    if (eq(args[1], "create")) {
        if (args.len != 3) return error.InvalidArguments;
        const cfg = tables.soulessence.getById(id) orelse return error.InvalidConfig;
        const rank = tables.soulessence_rank.getByIdAndRank(id, 1) orelse return error.InvalidRank;
        try checkLevel(cfg, rank, 1);
        try checkStars(cfg, 1);
        const guid = try player.soul_essence.create(gpa, id);
        @import("ctl_output.zig").print("Created Anima {d}, config {d}.\n", .{ guid, id });
        return;
    }
    const item = player.soul_essence.item_map.getPtr(id) orelse return error.SoulNotOwned;
    const config_id = tables.soulessence.configId(id);
    const cfg = tables.soulessence.getById(config_id) orelse return error.InvalidConfig;
    if (eq(args[1], "max")) {
        if (args.len != 3) return error.InvalidArguments;
        const max_rank = tables.soulessence_rank.getMaxRank(config_id) orelse return error.InvalidRank;
        const rank = tables.soulessence_rank.getByIdAndRank(config_id, max_rank) orelse return error.InvalidRank;
        const stars = tables.skill_level.getMaxLevel(cfg.reishi_skill);
        try checkLevel(cfg, rank, rank.rank_level_limit);
        try checkStars(cfg, stars);
        item.* = .{
            .hero_id = item.hero_id,
            .lv = rank.rank_level_limit,
            .rank = @enumFromInt(max_rank),
            .stars = @enumFromInt(stars),
            .exp = 0,
        };
    } else if (eq(args[1], "set")) {
        if (args.len != 5) return error.InvalidArguments;
        const value = try number(args[4]);
        if (eq(args[3], "level")) {
            const rank = tables.soulessence_rank.getByIdAndRank(config_id, @intFromEnum(item.rank)) orelse return error.InvalidRank;
            try checkLevel(cfg, rank, value);
            item.lv = value;
            item.exp = 0;
        } else if (eq(args[3], "rank")) {
            const rank = tables.soulessence_rank.getByIdAndRank(config_id, value) orelse return error.InvalidRank;
            const level = @min(item.lv, rank.rank_level_limit);
            try checkLevel(cfg, rank, level);
            item.rank = @enumFromInt(value);
            item.lv = level;
            item.exp = 0;
        } else if (eq(args[3], "stars")) {
            try checkStars(cfg, value);
            item.stars = @enumFromInt(value);
        } else return error.UnknownField;
    } else if (eq(args[1], "equip")) {
        if (args.len != 4) return error.InvalidArguments;
        const hero_id = try heroId(args[3]);
        const hero = player.hero.item_map.getPtr(hero_id) orelse return error.HeroNotOwned;
        const hero_cfg = tables.hero.getById(@intFromEnum(hero_id)).?;
        if (std.mem.indexOfScalar(u32, cfg.valid_profession, 0) == null and
            std.mem.indexOfScalar(u32, cfg.valid_profession, hero_cfg.position) == null)
            return error.WrongProfession;
        const uuid = logic.Uuid.hero(player.id, hero_id).toInt();
        if (hero.soul_essence_id != 0 and !player.soul_essence.item_map.contains(hero.soul_essence_id)) return error.InvalidSoulLink;
        var old_hero: ?*Player.Hero.Item = null;
        if (item.hero_id != 0) {
            const owner: logic.Uuid = @bitCast(item.hero_id);
            if (owner.player_id != player.id.toInt() or owner.object_type.toFightObjType() != .FO_Hero) return error.InvalidSoulLink;
            const old_id = std.enums.fromInt(Player.Hero.ID, owner.config_id) orelse return error.InvalidSoulLink;
            old_hero = player.hero.item_map.getPtr(old_id) orelse return error.InvalidSoulLink;
            if (old_hero.?.soul_essence_id != id) return error.InvalidSoulLink;
        }
        if (hero.soul_essence_id != 0) player.soul_essence.item_map.getPtr(hero.soul_essence_id).?.hero_id = 0;
        if (old_hero) |previous| previous.soul_essence_id = 0;
        hero.soul_essence_id = id;
        item.hero_id = uuid;
    } else return error.UnknownCommand;
}
