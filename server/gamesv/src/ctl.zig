const std = @import("std");
const logic = @import("logic.zig");
const tables = @import("tables.zig");
const talents = @import("logic/jp_hero_talents.zig");
const hero_favor = @import("logic/jp_hero_favor.zig");
const grades = @import("logic/jp_hero_grade.zig");
const store = @import("store.zig");
const Player = logic.PlayerStore;
const Io = std.Io;
const kibo = @import("ctl_pet.zig");

const help =
    \\Usage: ctl.cmd [-Profile JP] PLAYER COMMAND ...
    \\       ctl.cmd catalog CATEGORY [CONFIG_ID]
    \\  catalog heroes|gear [ID]
    \\  loadout preview|apply CHUNK... (azur-loadout/1, URL-safe base64 chunks prefixed x)
    \\  world difficulty list
    \\  world difficulty set MAP_ID TIER
    \\  hero list
    \\  hero inspect ID
    \\  hero unlock ID
    \\  hero max ID
    \\  hero heal ID
    \\  hero set ID level N
    \\  hero set ID exp N
    \\  hero set ID talent N      (1..12; rank is an alias)
    \\  hero set ID rune SLOT 0|1 (authored current-rank slots 1..5)
    \\  hero set ID runes all|none
    \\  hero set ID grade N       (Star Blessing 0..6; blessing is an alias)
    \\  hero rarity-preset        (owned 4-star C6, 5-star C0)
    \\  hero set ID favor LEVEL [EXP]  (0..10; bond is an alias)
    \\  hero set ID skill SLOT LEVEL
    \\  hero set ID skills LEVEL|max
    \\  gear list
    \\  gear inspect GUID
    \\  gear stats HERO_ID
    \\  gear create CONFIG_ID LEVEL
    \\  gear clone GUID
    \\  gear max GUID
    \\  gear lock GUID 0|1
    \\  gear remove GUID
    \\  gear equip GUID HERO_ID
    \\  gear unequip HERO_ID SLOT
    \\  gear unequip HERO_ID all
    \\  gear set GUID level N
    \\  gear set GUID grade N       (JP native star grade)
    \\  gear set GUID quality N     (JP quality ID 0..5)
    \\  catalog sets|souls [ID]
    \\  soul list
    \\  soul create ID
    \\  soul max ID
    \\  soul set ID level|rank|stars N
    \\  soul rarity-preset        (owned 4-star R5, 5-star R1)
    \\  soul equip ID HERO_ID
    \\  soul unequip HERO_ID
    \\  catalog pets [CONFIG_ID]
    \\  catalog genes [GENE_ID]
    \\  catalog innates [CONFIG_ID]
    \\  pet list
    \\  pet inspect GUID
    \\  pet add-missing [max|--max]   (max: Lv100 and SSS where graded; --max: full supported progression)
    \\  pet max-all                   (max supported owned Kibo; preserve genes and assignments)
    \\  pet set GUID level N          (1..100; account-level gates apply)
    \\  pet set GUID grade F|E|D|C|B|A|S|SS|SSS
    \\  pet set GUID bond N           (1..10)
    \\  pet set GUID aptitude ATTR_ID LEVEL   (1..9)
    \\  pet add CONFIG_ID [max|--max]   (another copy under the next serial; modes as add-missing)
    \\  pet remove GUID [HEIR_GUID]     (drops its records; a free heir takes its hero and roulette slot)
    \\  pet set GUID gene SLOT GENE_ID        (slots 1..7; 0 clears last occupied)
    \\  pet set GUID innate INNATE_ID|default  (one the species lists)
    \\  pet set GUID genes ID,ID,...|none     (whole loadout from slot 1)
    \\  pet set GUID starsoul STAGE NODE     (authored nodes and level gates)
    \\Gear commands are free administration, not crafting/material consumption.
    \\JP grade/quality edits use official tables. Material-based inheritance/smelting are not implemented.
    \\JP equipment has fixed attributes and no random substat pool. Kibo edits use owned GUIDs and official caps.
    \\Aptitude IDs: 1 ATK, 3 DEF, 5 HP, 7 CRIT, 229 Mastery, 230 Break.
    \\Kibo skills follow Star Soul; evolution rank follows species. No raw stat overrides.
    \\Use gear inspect/stats or pet inspect to see effective stats and skills.
    \\Changes apply live when the server is running; otherwise edit the active save directly.
    \\
;
fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn number(comptime T: type, text: []const u8) !T {
    return std.fmt.parseInt(T, text, 10) catch error.InvalidNumber;
}
fn heroId(text: []const u8) !Player.Hero.ID {
    const id = try number(u32, text);
    return std.enums.fromInt(Player.Hero.ID, id) orelse error.UnknownHero;
}
fn exact(args: []const [:0]const u8, len: usize) !void {
    if (args.len != len) return error.InvalidArguments;
}

pub fn run(gpa: std.mem.Allocator, io: Io, args: []const [:0]const u8, path: ?[]const u8, account: ?[]const u8) !u8 {
    if (args.len == 0 or eq(args[0], "help") or eq(args[0], "--help")) {
        @import("ctl_output.zig").print("{s}", .{help});
        return 0;
    }
    if (eq(args[0], "catalog")) {
        if (args.len < 2 or args.len > 3) return error.InvalidArguments;
        if (eq(args[1], "pets") or eq(args[1], "genes") or eq(args[1], "innates")) {
            try kibo.catalog(args);
            return 0;
        }
        if (eq(args[1], "heroes")) {
            const selected = if (args.len == 3) @intFromEnum(try heroId(args[2])) else 0;
            for (tables.hero.list) |h| if (h.is_usable != 0 and (selected == 0 or selected == h.id)) {
                @import("ctl_output.zig").print("{d}\t{s}\trarity {d}\n", .{ h.id, h.english_name, h.rarity });
                if (selected != 0) {
                    for (1..talents.max_rank + 1) |rank| if (talents.get(selected, @intCast(rank))) |r| {
                        @import("ctl_output.zig").print("  Talent rank {d}: requires character level {d}, live world tier {d}; rune IDs {any}\n", .{ r.rank, r.level_required, r.world_tier_required, r.runes });
                        for (r.attributes) |attr| printAttribute("    advancement attribute", attr.key, attr.value);
                        for (r.runes, 1..) |rune_id, slot| {
                            const rune = talents.rune(rune_id).?;
                            @import("ctl_output.zig").print("    rune slot {d}, ID {d}\n", .{ slot, rune_id });
                            for (rune.attributes) |attr| printAttribute("      attribute", attr.key, attr.value);
                            if (rune.skill) |skill| @import("ctl_output.zig").print("      system skill slot {d}: +{d} effective levels\n", .{ skill.system_slot + 1, skill.level_add });
                        }
                    };
                    @import("ctl_output.zig").print("  Star Blessing 0..{d}; character level 1..{d}; bond {s}\n", .{ grades.maximum(selected).toInt(), @intFromEnum(Player.Hero.Level.max), if (hero_favor.supports(selected)) "0..10" else "unavailable" });
                    for (h.skill_system, 0..) |skill, i| @import("ctl_output.zig").print("  skill slot {d}: ID {d}, max level {d}\n", .{ i + 1, skill, tables.skill_level.getMaxLevel(skill) });
                }
            };
        } else if (eq(args[1], "gear")) {
            const selected = if (args.len == 3) try number(u32, args[2]) else 0;
            if (selected != 0 and tables.accessory.getById(selected) == null) return error.InvalidConfig;
            for (tables.accessory.list) |e| if (selected == 0 or selected == e.id) {
                @import("ctl_output.zig").print("{d}\tslot {d}\trarity {d}\tmax level {d}\tfixed main groups {any}\n", .{ e.id, e.slot, e.rarity, e.max_level, e.main_groups });
                if (selected != 0) {
                    if (@import("proto").is_jp) @import("ctl_output.zig").print("  native star grade 0..{d}; quality ID 0..{d} (0 = base)\n", .{ tables.accessory.maxGrade(e.rarity), tables.accessory.maxQuality() });
                    for (e.main_groups) |group| for (tables.accessory.main_values) |main| {
                        if (main.group == group and main.level == e.max_level) @import("ctl_output.zig").print("  main group {d}: attr {d}, value {d} at level {d}\n", .{ group, main.attribute, main.value, e.max_level });
                    };
                    if (@import("proto").is_jp) @import("ctl_output.zig").print("  Main/element attributes and star entries are fixed by config; no random substat pool.\n", .{});
                    for (tables.accessory.sub_values) |sub| {
                        if (sub.group != e.sub_group) continue;
                        const attr = std.enums.fromInt(logic.big_world.EBattlePropertyType, sub.attribute);
                        @import("ctl_output.zig").print("  sub slot {d}: attr {d} ({s}): {d}..{d}\n", .{ sub.slot, sub.attribute, if (attr) |a| @tagName(a) else "unknown", sub.min, sub.max });
                    }
                    if (@import("proto").is_jp) {
                        for (tables.accessory.star_entries) |entry| if (entry.group == e.skill_group) {
                            @import("ctl_output.zig").print("  star slot {d}: grade {d}, entry {d} level {d}, graph skill {d}\n", .{ entry.slot, entry.star, entry.entry, entry.level, entry.skill });
                            for (entry.attrs) |attr| printAttribute("    star attribute", attr.key, attr.value);
                        };
                        if (e.element_group != 0) for (tables.accessory.main_values) |value| {
                            if (value.kind == 2 and value.group == e.element_group and value.level == e.max_level) printAttribute("  element", value.attribute, value.value);
                        };
                    }
                }
            };
        } else if (eq(args[1], "sets")) {
            const selected = if (args.len == 3) try number(u32, args[2]) else 0;
            var found = false;
            for (tables.accessory.set_bonuses) |s| if (selected == 0 or s.set_id == selected) {
                found = true;
                @import("ctl_output.zig").print("set {d}: {d} pieces -> skill {d}\n", .{ s.set_id, s.pieces, s.skill });
            };
            if (!found) return error.InvalidConfig;
        } else if (eq(args[1], "souls")) {
            const selected = if (args.len == 3) try number(u32, args[2]) else 0;
            var found = false;
            for (tables.soulessence.list) |s| if (selected == 0 or s.id == selected) {
                found = true;
                @import("ctl_output.zig").print("{d}\trarity {d}\tprofessions {any}\tmax rank {d}\tmax stars {d}\n", .{ s.id, s.rarity, s.valid_profession, tables.soulessence_rank.getMaxRank(s.id) orelse 0, tables.skill_level.getMaxLevel(s.reishi_skill) });
                if (selected != 0) if (tables.soulessence_rank.getChildren(s.id)) |rows| {
                    for (rows) |r| @import("ctl_output.zig").print("  rank {d}: level limit {d}\n", .{ r.rank, r.rank_level_limit });
                };
            };
            if (!found) return error.InvalidConfig;
        } else return error.UnknownCatalog;
        return 0;
    }
    if (args.len < 3) return error.InvalidArguments;
    const player_id = try number(u32, args[0]);
    if (player_id == 0) return error.InvalidPlayer;
    try store.backend.open(gpa, io, path, account);
    defer store.backend.close(io);
    if (!try store.player.isInitialized(io, @enumFromInt(player_id))) return error.PlayerNotFound;
    var player: Player = .init;
    player.id = @enumFromInt(player_id);
    defer player.deinit(gpa);
    try store.player.loadAll(gpa, io, &player);
    return execute(gpa, io, args, &player);
}

pub fn execute(gpa: std.mem.Allocator, io: Io, args: []const [:0]const u8, player: *Player) !u8 {
    if (args.len < 3) return error.InvalidArguments;
    if (try number(u32, args[0]) != @intFromEnum(player.id)) return error.InvalidPlayer;
    var candidate = player.*;
    candidate.gear.item_map = try player.gear.item_map.clone(gpa);
    defer candidate.gear.item_map.deinit(gpa);
    candidate.pet.item_map = try player.pet.item_map.clone(gpa);
    defer candidate.pet.item_map.deinit(gpa);
    candidate.soul_essence.item_map = try player.soul_essence.item_map.clone(gpa);
    defer candidate.soul_essence.item_map.deinit(gpa);
    candidate.world_progress.entries = try player.world_progress.entries.clone(gpa);
    defer candidate.world_progress.entries.deinit(gpa);
    candidate.world.difficulties = try player.world.difficulties.clone(gpa);
    defer candidate.world.difficulties.deinit(gpa);
    const result = try executeCandidate(gpa, io, args, &candidate);
    if (args.len >= 3 and eq(args[1], "loadout") and eq(args[2], "preview")) return result;
    std.mem.swap(Player.Hero, &player.hero, &candidate.hero);
    std.mem.swap(Player.Gear, &player.gear, &candidate.gear);
    std.mem.swap(Player.Pet, &player.pet, &candidate.pet);
    std.mem.swap(Player.SoulEssence, &player.soul_essence, &candidate.soul_essence);
    std.mem.swap(Player.WorldProgress, &player.world_progress, &candidate.world_progress);
    std.mem.swap(Player.World.Difficulties, &player.world.difficulties, &candidate.world.difficulties);
    player.kibo_arena.data = candidate.kibo_arena.data;
    player.formation_pets = candidate.formation_pets;
    player.world.mount = candidate.world.mount;
    player.world.mount_status = candidate.world.mount_status;
    return result;
}

pub fn isReadOnly(args: []const [:0]const u8) bool {
    if (args.len < 3) return true;
    if (eq(args[1], "loadout")) return eq(args[2], "preview");
    return eq(args[2], "list") or eq(args[2], "inspect") or eq(args[2], "stats") or
        (eq(args[1], "world") and args.len >= 4 and eq(args[3], "list"));
}

fn executeCandidate(gpa: std.mem.Allocator, io: Io, args: []const [:0]const u8, player: *Player) !u8 {
    const player_id = @intFromEnum(player.id);
    const command = args[1..];
    const now_time = Io.Timestamp.now(io, .real).nanoseconds;
    if (eq(command[0], "loadout")) {
        if (comptime !@import("proto").is_jp) return error.InvalidConfig;
        if (command.len < 3 or (!eq(command[1], "preview") and !eq(command[1], "apply"))) return error.InvalidArguments;
        try @import("ctl_loadout.zig").decodeAndApply(gpa, player, command[2..], @intCast(@divTrunc(now_time, std.time.ns_per_s)));
        try player.world_progress.validate();
        if (eq(command[1], "preview")) {
            @import("ctl_output.zig").print("Validated complete loadout. Preview only; nothing saved.\n", .{});
            return 0;
        }
        try store.player.saveParts(io, player, &.{ .heroes, .gear, .anima, .pets, .world_progress, .formation_pets });
    } else if (eq(command[0], "world")) {
        if (comptime !@import("proto").is_jp) return error.InvalidConfig;
        if (command.len < 3 or !eq(command[1], "difficulty")) return error.InvalidArguments;
        if (eq(command[2], "list")) {
            try exact(command, 3);
            for (logic.world_difficulty.entries) |entry| {
                if (entry.difficult_lv != logic.world_difficulty.defaultForMap(entry.mapid)) continue;
                @import("ctl_output.zig").print("map {d}: tier {d}\n", .{ entry.mapid, player.world.difficultyForMap(entry.mapid) });
            }
            return 0;
        }
        try exact(command, 5);
        if (!eq(command[2], "set")) return error.UnknownCommand;
        const map_id = try number(u32, command[3]);
        const tier = try number(u32, command[4]);
        if (!logic.world_difficulty.supports(map_id, tier)) return error.InvalidConfig;
        try player.world.difficulties.put(gpa, map_id, .{ .tier = tier });

        try store.player.saveWorldDifficultyTable(io, player);
    } else if (eq(command[0], "hero")) {
        if (eq(command[1], "inspect")) {
            try exact(command, 3);
            try inspectHero(player, try heroId(command[2]));
            return 0;
        }
        if (eq(command[1], "list")) {
            try exact(command, 2);
            var it = player.hero.item_map.iterator();
            while (it.next()) |e| {
                @import("ctl_output.zig").print("{d}\t{s}\tlevel {d}\trank {d}", .{ @intFromEnum(e.key), @tagName(e.key), e.value.lv.toInt(), e.value.rank.toInt() });
                if (@import("proto").is_jp) @import("ctl_output.zig").print("\tgrade {d}", .{e.value.grade.toInt()});
                @import("ctl_output.zig").print("\tskills", .{});
                for (e.value.system_skill_levels) |level| @import("ctl_output.zig").print(" {d}", .{@intFromEnum(level)});
                @import("ctl_output.zig").print("\n", .{});
            }
            return 0;
        }
        if (eq(command[1], "rarity-preset")) {
            try exact(command, 2);
            try heroRarityPreset(gpa, player);
        } else {
            if (command.len < 3) return error.InvalidArguments;
            const id = try heroId(command[2]);
            const old_grade = if (player.hero.item_map.get(id)) |hero| hero.grade else .zero;
            try changeHeroProgress(gpa, player, command);
            const grade = player.hero.item_map.get(id).?.grade;
            if (grade != old_grade) try player.world_progress.setHeroGrade(gpa, @intFromEnum(id), grade);
        }
        try player.world_progress.validate();

        try store.player.saveParts(io, player, &.{ .world_progress, .heroes });
    } else if (eq(command[0], "pet")) {
        if (try kibo.runRead(player, command)) return 0;
        if (eq(command[1], "add-missing")) {
            const maxed = command.len == 3 and eq(command[2], "--max");
            const level_grade = command.len == 3 and eq(command[2], "max");
            if (!maxed and !level_grade) try exact(command, 2);
            const added = if (maxed) try kibo.addMissingMaxed(gpa, player, @intCast(@divTrunc(now_time, std.time.ns_per_s))) else try kibo.addMissing(gpa, player, level_grade);
            if (added != 0) {
                try player.world_progress.validate();
                try store.player.saveParts(io, player, &.{ .pets, .world_progress });
            }
            @import("ctl_output.zig").print("Added {d} Kibo.\n", .{added});
            return 0;
        }
        if (eq(command[1], "max-all")) {
            try exact(command, 2);
            const count = try kibo.maxAll(gpa, player, @intCast(@divTrunc(now_time, std.time.ns_per_s)));
            try store.player.saveParts(io, player, &.{ .pets, .world_progress });
            @import("ctl_output.zig").print("Maxed {d} Kibo; genes and assignments preserved.\n", .{count});
            return 0;
        }
        const now: u32 = @intCast(@divTrunc(now_time, std.time.ns_per_s));
        if (eq(command[1], "add")) {
            const mode: kibo.AddMode = if (command.len == 3) .base else if (command.len == 4 and eq(command[3], "max"))
                .level_grade
            else if (command.len == 4 and eq(command[3], "--max")) .full else return error.InvalidArguments;
            const id = try kibo.add(gpa, player, try number(u32, command[2]), mode, now);
            try player.world_progress.validate();
            try store.player.saveParts(io, player, &.{ .pets, .world_progress });
            @import("ctl_output.zig").print("Added Kibo {d}.\n", .{@as(u64, @bitCast(id))});
            return 0;
        }
        if (eq(command[1], "remove")) {
            if (command.len != 3 and command.len != 4) return error.InvalidArguments;
            const heir: ?Player.Pet.ID = if (command.len == 4) @bitCast(try number(u64, command[3])) else null;
            try kibo.remove(player, @bitCast(try number(u64, command[2])), heir);
            try player.world_progress.validate();
            try store.player.saveParts(io, player, &.{ .pets, .pet_roulette, .heroes, .world_progress, .kibo_arena, .formation_pets });
            @import("ctl_output.zig").print("Removed Kibo {s}.\n", .{command[2]});
            return 0;
        }
        const changed = try kibo.change(gpa, player, command, now);
        switch (changed) {
            .pet => {
                try store.player.savePetTable(io, player);
            },
            .progress => {
                try player.world_progress.validate();

                try store.player.saveWorldProgressTable(io, player);
            },
        }
    } else if (eq(command[0], "gear") or eq(command[0], "soul")) {
        const is_soul = eq(command[0], "soul");
        if (is_soul and eq(command[1], "list")) {
            try exact(command, 2);
            var it = player.soul_essence.item_map.iterator();
            while (it.next()) |e| @import("ctl_output.zig").print("{d}\tconfig {d}\tlevel {d}\trank {d}\tstars {d}\thero {d}\n", .{ e.key_ptr.*, tables.soulessence.configId(e.key_ptr.*), e.value_ptr.lv, @intFromEnum(e.value_ptr.rank), @intFromEnum(e.value_ptr.stars), e.value_ptr.hero_id });
            return 0;
        }
        if (!is_soul and eq(command[1], "inspect")) {
            try exact(command, 3);
            const guid = try number(u32, command[2]);
            const item = player.gear.item_map.get(guid) orelse return error.GearNotFound;
            const cfg = tables.accessory.getById(item.config_id).?;
            @import("ctl_output.zig").print("gear {d}: config {d}, slot {d}, rarity {d}, set {d}, level {d}/{d}, locked {d}, owner {d}\n", .{ guid, cfg.id, cfg.slot, cfg.rarity, cfg.set_id, item.level, cfg.max_level, item.locked, item.hero_id });
            if (@import("proto").is_jp) @import("ctl_output.zig").print("native star grade {d}/{d}, quality ID {d}, main/element bonus {d}/10000\n", .{ item.grade, tables.accessory.maxGrade(cfg.rarity), item.quality, tables.accessory.qualityBonus(item.quality).? });
            for (tables.accessory.main_values) |v| {
                if (v.level != item.level) continue;
                if (@import("proto").is_jp) {
                    if (!((v.kind == 1 and v.group == cfg.main_groups[0]) or (v.kind == 2 and cfg.element_group != 0 and v.group == cfg.element_group))) continue;
                    const scaled = @as(i64, v.value) * (10_000 + @as(i64, tables.accessory.qualityBonus(item.quality).?));
                    printAttribute(if (v.kind == 1) "main after quality" else "element after quality", v.attribute, @divTrunc(scaled, 10_000));
                    if (@mod(scaled, 10_000) != 0) @import("ctl_output.zig").print("    fractional remainder {d}/10000 retained until equipped totals\n", .{@mod(scaled, 10_000)});
                } else if (v.group == item.main_group) printAttribute("main", v.attribute, v.value);
            }
            if (@import("proto").is_jp) for (tables.accessory.star_entries) |entry| {
                if (entry.group != cfg.skill_group or !tables.accessory.starEntryActive(entry, item.grade)) continue;
                @import("ctl_output.zig").print("  active star slot {d}: grade {d}, entry {d}, level {d}, graph skill {d}\n", .{ entry.slot, entry.star, entry.entry, entry.level, entry.skill });
                for (entry.attrs) |attr| printAttribute("    star attribute", attr.key, attr.value);
            };
            for (item.sub_keys, item.sub_values, 0..) |key, value, slot| if (key != 0) {
                @import("ctl_output.zig").print("  sub slot {d}: ", .{slot + 1});
                printAttribute("roll", key, value);
            };
            return 0;
        }
        if (!is_soul and eq(command[1], "stats")) {
            try exact(command, 3);
            const id = try heroId(command[2]);
            if (!player.hero.item_map.contains(id)) return error.HeroNotOwned;
            const uuid = logic.Uuid.hero(player.id, id).toInt();
            @import("ctl_output.zig").print("equipped slots: {any}\n", .{player.gear.equipped(uuid)});
            var attrs: logic.big_world.Attributes = .init(.{});
            player.gear.appendAttributes(uuid, &attrs);
            var it = attrs.iterator();
            while (it.next()) |v| printAttribute("gear total", @intCast(@intFromEnum(v.key)), v.value.*);
            for (tables.accessory.set_bonuses) |s| if (player.gear.setPieces(uuid, s.set_id) >= s.pieces) @import("ctl_output.zig").print("active set {d}: {d} pieces, skill {d}\n", .{ s.set_id, s.pieces, s.skill });
            @import("ctl_output.zig").print("full character max HP (fixed-point): {d}\n", .{logic.big_world.getHeroMaxHp(player, id)});
            return 0;
        }
        if (eq(command[1], "list")) {
            try exact(command, 2);
            var it = player.gear.item_map.iterator();
            while (it.next()) |e| {
                @import("ctl_output.zig").print("{d}\tconfig {d}\tlevel {d}\thero {d}\tmain {d}\tsub keys {any}\tsub values {any}", .{ e.key_ptr.*, e.value_ptr.config_id, e.value_ptr.level, e.value_ptr.hero_id, e.value_ptr.main_group, e.value_ptr.sub_keys, e.value_ptr.sub_values });
                if (@import("proto").is_jp) @import("ctl_output.zig").print("\tgrade {d}\tquality {d}", .{ e.value_ptr.grade, e.value_ptr.quality });
                @import("ctl_output.zig").print("\n", .{});
            }
            return 0;
        }
        var old_max: std.enums.EnumMap(Player.Hero.ID, u32) = .init(.{});
        var hero_it = player.hero.item_map.iterator();
        while (hero_it.next()) |e| old_max.put(e.key, logic.big_world.getHeroMaxHp(player, e.key));
        if (is_soul) try @import("ctl_soul.zig").change(gpa, player, command) else try changeGear(gpa, player, command);
        hero_it = player.hero.item_map.iterator();
        while (hero_it.next()) |e| {
            const before = old_max.get(e.key) orelse 0;
            const after = logic.big_world.getHeroMaxHp(player, e.key);
            if (before != after) e.value.hp = @enumFromInt(if (before == 0) after else @as(u32, @intCast(@min(after, @as(u64, e.value.hp.toInt()) * after / before))));
        }

        try store.player.saveParts(io, player, &.{ .heroes, if (is_soul) .anima else .gear });
    } else return error.UnknownCommand;
    @import("ctl_output.zig").print("Updated player {d} in the active save.\n", .{player_id});
    return 0;
}

fn heroRarityPreset(gpa: std.mem.Allocator, player: *Player) !void {
    var four: usize = 0;
    var five: usize = 0;
    var it = player.hero.item_map.iterator();
    while (it.next()) |entry| {
        const id = @intFromEnum(entry.key);
        const cfg = tables.hero.getById(id) orelse return error.UnknownHero;
        const value: u32 = switch (cfg.rarity) {
            3 => 6,
            4 => 0,
            else => continue,
        };
        const grade = grades.parse(id, value) orelse return error.InvalidGrade;
        entry.value.grade = grade;
        if (grades.maximum(id) != .zero) try player.world_progress.setHeroGrade(gpa, id, grade);
        entry.value.hp = @enumFromInt(@min(entry.value.hp.toInt(), logic.big_world.getHeroMaxHp(player, entry.key)));
        if (cfg.rarity == 3) four += 1 else five += 1;
    }
    @import("ctl_output.zig").print("Set {d} owned 4-star characters to C6 and {d} owned 5-star characters to C0.\n", .{ four, five });
}

pub fn changeHeroProgress(gpa: std.mem.Allocator, player: *Player, args: []const [:0]const u8) !void {
    if (args.len < 3) return error.InvalidArguments;
    const id = try heroId(args[2]);
    if (eq(args[1], "unlock")) {
        try changeHero(player, args);
        return;
    }
    const hero = player.hero.item_map.getPtr(id) orelse return error.HeroNotOwned;
    const before_rank = hero.rank.toInt();
    const before_mask = player.world_progress.heroRuneMask(@intFromEnum(id), before_rank);
    const before_bonus = talentBonuses(@intFromEnum(id), before_rank, before_mask);
    if (eq(args[1], "set") and args.len >= 4 and (eq(args[3], "favor") or eq(args[3], "bond"))) {
        if (args.len != 5 and args.len != 6) return error.InvalidArguments;
        const state: hero_favor.State = .{ .level = try number(u8, args[4]), .exp = if (args.len == 6) try number(u32, args[5]) else 0 };
        try player.world_progress.setHeroFavor(gpa, logic.Uuid.hero(player.id, id), state);
    } else if (eq(args[1], "set") and args.len >= 4 and (eq(args[3], "rune") or eq(args[3], "runes"))) {
        var mask = before_mask;
        if (eq(args[3], "runes")) {
            try exact(args, 5);
            mask = if (eq(args[4], "all")) 31 else if (eq(args[4], "none")) 0 else return error.InvalidRuneSelection;
        } else {
            try exact(args, 6);
            const slot = try number(u8, args[4]);
            const enabled = try number(u8, args[5]);
            if (slot < 1 or slot > talents.slot_count or enabled > 1) return error.InvalidRuneSelection;
            const bit = @as(talents.RuneMask, 1) << @as(u3, @intCast(slot - 1));
            mask = if (enabled == 1) mask | bit else mask & ~bit;
        }
        try player.world_progress.setHeroRuneMask(gpa, @intFromEnum(id), before_rank, mask);
        adjustTalentSkills(hero, id, before_bonus, talentBonuses(@intFromEnum(id), before_rank, mask));
    } else {
        try changeHero(player, args);
        if (hero.rank.toInt() != before_rank or eq(args[1], "max")) {
            const mask: talents.RuneMask = if (eq(args[1], "max")) 31 else 0;
            try player.world_progress.setHeroRuneMask(gpa, @intFromEnum(id), hero.rank.toInt(), mask);
            adjustTalentSkills(hero, id, before_bonus, talentBonuses(@intFromEnum(id), hero.rank.toInt(), mask));
        }
        if (eq(args[1], "max") and hero_favor.supports(@intFromEnum(id)))
            try player.world_progress.setHeroFavor(gpa, logic.Uuid.hero(player.id, id), .{ .level = hero_favor.max_level });
    }
    hero.hp = @enumFromInt(logic.big_world.getHeroMaxHp(player, id));
    hero.sp = .full;
}

fn talentBonuses(id: u32, rank: u32, mask: talents.RuneMask) talents.Bonuses {
    const row = talents.get(id, rank) orelse return .{};
    var buffer: [talents.slot_count]u32 = undefined;
    return talents.bonuses(id, rank, talents.selectRunes(row, mask, &buffer));
}

fn adjustTalentSkills(hero: *Player.Hero.Item, id: Player.Hero.ID, before: talents.Bonuses, after: talents.Bonuses) void {
    const config = tables.hero.getById(@intFromEnum(id)).?;
    for (before.skill_levels, after.skill_levels, 0..) |previous, next, slot| {
        const value = @as(i64, @intFromEnum(hero.system_skill_levels[slot])) + @as(i64, next) - @as(i64, previous);
        const bounded: u32 = @intCast(std.math.clamp(value, 1, tables.skill_level.getMaxLevel(config.skill_system[slot])));
        hero.system_skill_levels[slot] = @enumFromInt(@as(u8, @intCast(bounded)));
    }
}

fn changeHero(player: *Player, args: []const [:0]const u8) !void {
    if (args.len < 3) return error.InvalidArguments;
    const id = try heroId(args[2]);
    if (eq(args[1], "unlock")) {
        try exact(args, 3);
        player.hero.unlockById(id);
        return;
    }
    const hero = player.hero.item_map.getPtr(id) orelse return error.HeroNotOwned;
    const cfg = tables.hero.getById(@intFromEnum(id)).?;
    if (eq(args[1], "max")) {
        try exact(args, 3);
        const level_row = tables.hero_level.getById(@intFromEnum(Player.Hero.Level.max)).?;
        try checkHeroLevelGate(player, level_row);
        hero.lv = .max;
        hero.rank = @enumFromInt((talents.max(@intFromEnum(id)) orelse return error.InvalidRank).rank);
        if (@import("proto").is_jp) hero.grade = grades.maximum(@intFromEnum(id));
        for (&hero.system_skill_levels, 0..) |*lv, i| {
            if (i < cfg.skill_system.len) lv.* = @enumFromInt(tables.skill_level.getMaxLevel(cfg.skill_system[i]));
        }
        hero.exp = 0;
    } else if (eq(args[1], "heal")) {
        try exact(args, 3);
    } else if (eq(args[1], "set")) {
        if (args.len < 5) return error.InvalidArguments;
        if (eq(args[3], "skills")) {
            try exact(args, 5);
            var levels = hero.system_skill_levels;
            const desired = if (eq(args[4], "max")) null else try number(u32, args[4]);
            if (desired == 0) return error.InvalidSkillLevel;
            for (&levels, cfg.skill_system) |*level, skill| {
                const target = @min(desired orelse tables.skill_level.getMaxLevel(skill), tables.skill_level.getMaxLevel(skill));
                const skill_row = tables.skill_level.getByIdAndLevel(skill, target) orelse return error.InvalidSkillLevel;
                if (desired != null and tables.skill_level.getMaxLevel(skill) > 1 and desired.? != target) return error.InvalidSkillLevel;
                if (hero.lv.toInt() < skill_row.hero_level or hero.rank.toInt() < skill_row.hero_rank) return error.SkillProgressionLocked;
                level.* = @enumFromInt(@as(u8, @intCast(target)));
            }
            hero.system_skill_levels = levels;
            hero.hp = @enumFromInt(logic.big_world.getHeroMaxHp(player, id));
            hero.sp = .full;
            return;
        }
        const value = try number(u32, args[4]);
        if (eq(args[3], "level")) {
            try exact(args, 5);
            const level_row = tables.hero_level.getById(value) orelse return error.InvalidLevel;
            try checkHeroLevelGate(player, level_row);
            if (talents.get(@intFromEnum(id), hero.rank.toInt())) |r| if (value < r.level_required) return error.LevelBelowTalent;
            hero.lv = @enumFromInt(@as(u8, @intCast(value)));
            hero.exp = 0;
        } else if (eq(args[3], "exp")) {
            try exact(args, 5);
            const level_row = tables.hero_level.getById(hero.lv.toInt()) orelse return error.InvalidLevel;
            if (if (hero.lv == .max or level_row.exp == 0) value != 0 else value >= level_row.exp) return error.InvalidExperience;
            hero.exp = value;
        } else if (eq(args[3], "rank") or eq(args[3], "talent")) {
            try exact(args, 5);
            const r = talents.get(@intFromEnum(id), value) orelse return error.InvalidRank;
            if (hero.lv.toInt() < r.level_required) return error.TalentLevelLocked;
            hero.rank = @enumFromInt(r.rank);
        } else if (eq(args[3], "grade") or eq(args[3], "blessing")) {
            try exact(args, 5);
            if (comptime !@import("proto").is_jp) return error.InvalidGrade;
            hero.grade = grades.parse(@intFromEnum(id), value) orelse return error.InvalidGrade;
        } else if (eq(args[3], "skill")) {
            try exact(args, 6);
            const level = try number(u8, args[5]);
            if (value < 1 or value > hero.system_skill_levels.len or value > cfg.skill_system.len) return error.InvalidSkillSlot;
            const skill_row = tables.skill_level.getByIdAndLevel(cfg.skill_system[value - 1], level) orelse return error.InvalidSkillLevel;
            if (hero.lv.toInt() < skill_row.hero_level or hero.rank.toInt() < skill_row.hero_rank) return error.SkillProgressionLocked;
            hero.system_skill_levels[value - 1] = @enumFromInt(level);
        } else return error.UnknownField;
    } else return error.UnknownCommand;
    hero.hp = @enumFromInt(logic.big_world.getHeroMaxHp(player, id));
    hero.sp = .full;
}

fn changeGear(gpa: std.mem.Allocator, player: *Player, args: []const [:0]const u8) !void {
    if (args.len < 3) return error.InvalidArguments;
    if (eq(args[1], "create")) {
        try exact(args, 4);
        const guid = try player.gear.create(gpa, try number(u32, args[2]), try number(u32, args[3]));
        @import("ctl_output.zig").print("Prepared gear ID {d}; saving next.\n", .{guid});
    } else if (eq(args[1], "clone")) {
        try exact(args, 3);
        const guid = try player.gear.clone(gpa, try number(u32, args[2]));
        @import("ctl_output.zig").print("Prepared gear ID {d}; saving next.\n", .{guid});
    } else if (eq(args[1], "max")) {
        try exact(args, 3);
        try player.gear.maximize(try number(u32, args[2]));
    } else if (eq(args[1], "lock")) {
        try exact(args, 4);
        const value = try number(u32, args[3]);
        if (value > 1) return error.InvalidLock;
        try player.gear.setLock(try number(u32, args[2]), value != 0);
    } else if (eq(args[1], "remove")) {
        try exact(args, 3);
        try player.gear.remove(try number(u32, args[2]));
    } else if (eq(args[1], "equip")) {
        try exact(args, 4);
        try player.gear.equip(player.id, &player.hero, try heroId(args[3]), try number(u32, args[2]));
    } else if (eq(args[1], "unequip")) {
        try exact(args, 4);
        const id = try heroId(args[2]);
        if (!player.hero.item_map.contains(id)) return error.HeroNotOwned;
        if (eq(args[3], "all")) {
            for (1..6) |slot| try player.gear.unequip(player.id, id, @intCast(slot));
        } else try player.gear.unequip(player.id, id, try number(u32, args[3]));
    } else if (eq(args[1], "set")) {
        if (args.len < 5) return error.InvalidArguments;
        const guid = try number(u32, args[2]);
        if (eq(args[3], "level")) {
            try exact(args, 5);
            try player.gear.setLevel(guid, try number(u32, args[4]));
        } else if (eq(args[3], "grade")) {
            try exact(args, 5);
            try player.gear.setGrade(guid, try number(u32, args[4]));
        } else if (eq(args[3], "quality")) {
            try exact(args, 5);
            try player.gear.setQuality(guid, try number(u32, args[4]));
        } else if (eq(args[3], "main")) {
            try exact(args, 5);
            if (@import("proto").is_jp) return error.FixedMainStat;
            try player.gear.setMain(guid, try number(u32, args[4]));
        } else if (eq(args[3], "sub")) {
            try exact(args, 7);
            if (@import("proto").is_jp) return error.NoOfficialSubstatPool;
            try player.gear.setSub(guid, try number(u32, args[4]), try number(u32, args[5]), try number(i32, args[6]));
        } else return error.UnknownField;
    } else return error.UnknownCommand;
}

fn printAttribute(label: []const u8, key: u32, value: anytype) void {
    const attr = std.enums.fromInt(logic.big_world.EBattlePropertyType, key);
    @import("ctl_output.zig").print("{s}: {d} ({s}) = {d} [table units]\n", .{ label, key, if (attr) |a| @tagName(a) else "unknown", value });
}

fn inspectHero(player: *const Player, id: Player.Hero.ID) !void {
    const hero = player.hero.item_map.get(id) orelse return error.HeroNotOwned;
    const config = tables.hero.getById(@intFromEnum(id)).?;
    const row = tables.hero_level.getById(hero.lv.toInt()) orelse return error.InvalidLevel;
    @import("ctl_output.zig").print("{s} ({d}): level {d}, EXP {d}/{d}, Talent rank {d}, Star Blessing {d}\n", .{ config.english_name, @intFromEnum(id), hero.lv.toInt(), hero.exp, if (hero.lv == .max) 0 else row.exp, hero.rank.toInt(), hero.grade.toInt() });
    if (hero_favor.supports(@intFromEnum(id))) {
        const favor = player.world_progress.heroFavor(logic.Uuid.hero(player.id, id));
        @import("ctl_output.zig").print("  bond {d}, EXP {d}/{d}\n", .{ favor.level, favor.exp, if (favor.level == hero_favor.max_level) 0 else hero_favor.expToNext(favor.level).? });
    }
    if (talents.get(@intFromEnum(id), hero.rank.toInt())) |rank| {
        const mask = player.world_progress.heroRuneMask(@intFromEnum(id), hero.rank.toInt());
        for (rank.runes, 0..) |rune_id, index| @import("ctl_output.zig").print("  Talent rune slot {d}: ID {d}, filled {d}\n", .{ index + 1, rune_id, @intFromBool(mask & (@as(talents.RuneMask, 1) << @as(u3, @intCast(index))) != 0) });
    }
    @import("ctl_output.zig").print("  gear GUIDs {any}; Kibo GUID {d}; outfit {d}\n", .{ player.gear.equipped(logic.Uuid.hero(player.id, id).toInt()), hero.pet_id, player.hero.skinOf(id) });
    for (config.skill_system, hero.system_skill_levels, 1..) |skill, level, slot| {
        @import("ctl_output.zig").print("  skill slot {d}: ID {d}, level {d}/{d}{s}\n", .{ slot, skill, @intFromEnum(level), tables.skill_level.getMaxLevel(skill), if (tables.skill_level.getMaxLevel(skill) == 1) " (fixed passive entry)" else "" });
    }
    var attributes: logic.big_world.Attributes = .init(.{});
    logic.big_world.fullHeroAttributes(player, id, &attributes);
    var it = attributes.iterator();
    while (it.next()) |entry| printAttribute("  full stat", @intCast(@intFromEnum(entry.key)), entry.value.*);
    @import("ctl_output.zig").print("  attributes above exclude reciprocal Kibo gift; effective maximum HP {d} [saved fixed-point units]\n", .{logic.big_world.getHeroMaxHp(player, id)});
}

fn checkHeroLevelGate(player: *const Player, row: tables.hero_level.Entry) !void {
    if (row.condition.len != 2 or row.condition[0] != 2004) return error.UnsupportedLevelCondition;
    if (@intFromEnum(player.basic_info.level) < row.condition[1]) return error.CharacterLevelLocked;
}
