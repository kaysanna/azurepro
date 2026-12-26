const std = @import("std");
const Player = @import("logic.zig").PlayerStore;
const Pet = Player.Pet;
const tables = @import("tables.zig");
const combat = @import("logic/jp_pet_combat.zig");
const stars = @import("logic/jp_pet_starsoul.zig");
const genes = @import("logic/jp_pet_genes.zig");
const gene_data = @import("logic/jp_pet_genes_data.zig");
const aptitude = @import("logic/jp_pet_potential.zig");
const encoding = @import("encoding.zig");

pub const Changed = enum { pet, progress };

fn eq(left: []const u8, right: []const u8) bool {
    return std.mem.eql(u8, left, right);
}

fn number(comptime T: type, text: []const u8) !T {
    return std.fmt.parseInt(T, text, 10) catch error.InvalidNumber;
}

fn authoredConfig(id: u32) ?tables.pet.Entry {
    const config = tables.pet.getById(id) orelse return null;
    return if (tables.pet.supportsFormation(id) and tables.template_value.getById(id) != null) config else null;
}

pub fn addMissing(gpa: std.mem.Allocator, player: *Player, maxed: bool) !usize {
    return addMissingMode(gpa, player, maxed, false, 0);
}

pub fn addMissingMaxed(gpa: std.mem.Allocator, player: *Player, now: u32) !usize {
    return addMissingMode(gpa, player, true, true, now);
}

fn checkMaxLevel(player: *const Player) !void {
    const level = tables.pet_level.getById(@intFromEnum(Pet.Level.max)).?;
    if (level.condition.len != 2 or level.condition[0] != 2004 or
        @intFromEnum(player.basic_info.level) < level.condition[1]) return error.PetLevelLocked;
}

fn maximize(gpa: std.mem.Allocator, player: *Player, id: Pet.ID, pet: *Pet.Item, now: u32) !void {
    const config = authoredConfig(id.config_id) orelse return error.InvalidConfig;
    const guid: u64 = @bitCast(id);
    pet.lv = .max;
    pet.exp = 0;
    if (config.petrare != 0) {
        inline for (std.meta.tags(Pet.Grade)) |grade| {
            if (tables.pet_grade.getMaxScoreForConfig(grade, id.config_id) != null) pet.grade = grade;
        }
    }
    var bond = player.world_progress.petFavor(guid);
    bond.level = 10;
    bond.exp = 0;
    if (bond.daily_timestamp == 0) bond.daily_timestamp = now;
    try player.world_progress.setPetFavor(gpa, guid, bond);
    for (aptitude.definitions) |entry|
        try player.world_progress.setPetPotential(gpa, guid, entry.talent_id, aptitude.max_level);
    if (stars.row(id.config_id, 0) != null) {
        var index: u8 = 0;
        while (stars.row(id.config_id, index)) |node| {
            if (node.gold == 0 or node.minimum_level > @intFromEnum(pet.lv) or
                stars.row(id.config_id, index + 1) == null) break;
            index += 1;
        }
        try player.world_progress.setPetStarSoul(gpa, guid, @intFromEnum(pet.lv), index);
    }
}

pub fn maxAll(gpa: std.mem.Allocator, player: *Player, now: u32) !usize {
    try checkMaxLevel(player);
    var count: usize = 0;
    for (player.pet.item_map.keys(), player.pet.item_map.values()) |id, *pet| {
        if (authoredConfig(id.config_id) == null) continue;
        try maximize(gpa, player, id, pet, now);
        count += 1;
    }
    try player.world_progress.validate();
    return count;
}

const pet_box_limit = tables.game.pet_box_limit;
const FreeBoxes = std.StaticBitSet(tables.game.pet_box_num * pet_box_limit);

fn freeBoxes(player: *const Player) FreeBoxes {
    var free_boxes = FreeBoxes.initFull();
    for (player.pet.item_map.values()) |pet| {
        const index = @intFromEnum(pet.box.index);
        const slot = @intFromEnum(pet.box.slot);
        if (index == 0 or index > tables.game.pet_box_num or slot == 0 or slot > pet_box_limit) continue;
        free_boxes.unset((@as(usize, index) - 1) * pet_box_limit + slot - 1);
    }
    return free_boxes;
}

fn boxAt(box_slot: usize) Pet.Box {
    return .{
        .index = @enumFromInt(box_slot / pet_box_limit + 1),
        .slot = @enumFromInt(box_slot % pet_box_limit + 1),
    };
}

pub const AddMode = enum { base, level_grade, full };

pub fn add(gpa: std.mem.Allocator, player: *Player, config_id: u32, mode: AddMode, now: u32) !Pet.ID {
    const config = authoredConfig(config_id) orelse return error.InvalidConfig;
    var serial: u32 = 0;
    for (player.pet.item_map.keys()) |owned| {
        if (owned.config_id == config_id) serial = @max(serial, std.math.add(u32, owned.serial, 1) catch return error.InvalidConfig);
    }
    const id: Pet.ID = .{ .config_id = config_id, .serial = serial };
    var free_boxes = freeBoxes(player);
    const box_slot = free_boxes.findFirstSet() orelse return error.PetBoxFull;
    if (mode == .full) try checkMaxLevel(player);
    var pet = if (mode == .base) Pet.Item.init(config.id) else Pet.Item.initMax(config.id);
    if (config.petrare == 0) pet.grade = .F;
    player.world_progress.forgetPet(@bitCast(id));
    if (mode == .full) try maximize(gpa, player, id, &pet, now);
    pet.box = boxAt(box_slot);
    try player.pet.item_map.putNoClobber(gpa, id, pet);
    return id;
}

pub fn remove(player: *Player, id: Pet.ID, heir: ?Pet.ID) !void {
    const guid: u64 = @bitCast(id);
    const pet = player.pet.item_map.get(id) orelse return error.PetNotOwned;
    const heir_pet = if (heir) |heir_id| blk: {
        if (@as(u64, @bitCast(heir_id)) == guid) return error.InvalidHeir;
        const entry = player.pet.availablePtr(heir_id) orelse return error.PetNotOwned;
        if (entry.hero_ref != .none or player.pet.getPetRouletteIndex(heir_id) != null) return error.HeirAssigned;
        var heroes = player.hero.item_map.iterator();
        while (heroes.next()) |hero| if (hero.value.pet_id == @as(u64, @bitCast(heir_id))) return error.HeirAssigned;
        break :blk entry;
    } else null;
    var heroes = player.hero.item_map.iterator();
    while (heroes.next()) |hero| {
        if (hero.value.pet_id != guid) continue;
        hero.value.pet_id = if (heir) |heir_id| @bitCast(heir_id) else 0;
    }
    if (heir_pet) |entry| entry.hero_ref = pet.hero_ref;
    if (player.pet.getPetRouletteIndex(id)) |slot| {
        if (heir) |heir_id| player.pet.roulette_map.put(slot, heir_id) else player.pet.roulette_map.remove(slot);
    }
    for (&player.kibo_arena.data.slots) |*slot| for (&slot.pets) |*member| {
        if (member.* == guid) member.* = 0;
    };
    Player.FormationPets.replace(player, guid, if (heir) |heir_id| @bitCast(heir_id) else 0);
    if (player.world.mount == guid) {
        player.world.mount = 0;
        player.world.mount_status = 0;
    }
    player.world_progress.forgetPet(guid);
    _ = player.pet.item_map.orderedRemove(id);
}

fn addMissingMode(gpa: std.mem.Allocator, player: *Player, maxed: bool, full: bool, now: u32) !usize {
    var free_boxes = freeBoxes(player);
    const pets = &player.pet.item_map;

    var missing: [tables.pet.list.len]struct { id: u24, graded: bool } = undefined;
    var count: usize = 0;
    for (tables.pet.list) |config| {
        const supported = authoredConfig(config.id) orelse continue;
        for (pets.keys()) |id| {
            if (id.config_id == config.id) break;
        } else {
            missing[count] = .{ .id = supported.id, .graded = supported.petrare != 0 };
            count += 1;
        }
    }
    if (count > free_boxes.count()) return error.PetBoxFull;
    if (full and count != 0) try checkMaxLevel(player);
    try pets.ensureUnusedCapacity(gpa, count);
    for (missing[0..count]) |config| {
        const box_slot = free_boxes.findFirstSet().?;
        free_boxes.unset(box_slot);
        var pet = if (maxed) Pet.Item.initMax(config.id) else Pet.Item.init(config.id);
        if (!config.graded) pet.grade = .F;
        if (full) try maximize(gpa, player, .{ .config_id = config.id }, &pet, now);
        pet.box = boxAt(box_slot);
        pets.putAssumeCapacityNoClobber(.{ .config_id = config.id }, pet);
    }
    return count;
}

pub fn catalog(args: []const [:0]const u8) !void {
    if (args.len < 2 or args.len > 3) return error.InvalidArguments;
    const selected = if (args.len == 3) try number(u32, args[2]) else null;
    if (eq(args[1], "genes")) {
        if (selected) |id| _ = genes.gene(id) orelse return error.InvalidGene;
        for (gene_data.fruits) |row| {
            if (selected) |id| if (row.gene_id != id) continue;
            @import("ctl_output.zig").print("{d}\tfruit {d}", .{ row.gene_id, row.item_id });
            for (row.attributes) |attr| @import("ctl_output.zig").print("\tattribute {d} {d}", .{ attr.id, attr.value });
            @import("ctl_output.zig").print("\n", .{});
        }
        return;
    }
    if (eq(args[1], "innates")) {
        const innates = @import("logic/jp_pet_innates.zig");
        if (selected) |id| if (innates.default(id) == null) return error.InvalidConfig;
        for (tables.pet.list) |row| {
            if (selected) |id| if (row.id != id) continue;
            const default = innates.default(row.id) orelse continue;
            @import("ctl_output.zig").print("{d}\tdefault {d}\tlisted", .{ row.id, default });
            for (innates.listed(row.id)) |innate| @import("ctl_output.zig").print(" {d}", .{innate});
            @import("ctl_output.zig").print("\n", .{});
        }
        return;
    }
    if (!eq(args[1], "pets")) return error.InvalidArguments;
    if (selected) |id| _ = authoredConfig(id) orelse return error.InvalidConfig;
    for (tables.pet.list) |row| {
        if (selected) |id| if (row.id != id) continue;
        const config = authoredConfig(row.id) orelse continue;
        @import("ctl_output.zig").print("{d}\tstage {d}\trarity {d}\trank {d}\n", .{ config.id, config.pet_stage, config.petrare, tables.pet_rank.getRankIndex(config.id) orelse 1 });
        if (selected == null) continue;
        if (tables.pet_rank.getNextRank(config.id)) |next|
            @import("ctl_output.zig").print("  next evolution configuration {d}\n", .{next.pet_id});
        for (config.signature_skill_list) |entry| @import("ctl_output.zig").print("  authored signature {d}\n", .{entry[1]});
        for (config.skill_list) |entry| @import("ctl_output.zig").print("  authored ordinary attack {d}\n", .{entry[1]});
        for (config.break_skill_list) |entry| @import("ctl_output.zig").print("  authored breakthrough {d}\n", .{entry.value});
        var index: u8 = 0;
        while (stars.row(config.id, index)) |node| : (index += 1)
            @import("ctl_output.zig").print("  Star Soul {d}/{d}\n", .{ node.stage, node.node });
    }
}

pub fn runRead(player: *const Player, args: []const [:0]const u8) !bool {
    if (args.len < 2) return false;
    if (eq(args[1], "list")) {
        if (args.len != 2) return error.InvalidArguments;
        for (player.pet.item_map.keys(), player.pet.item_map.values()) |id, pet| {
            if (!tables.pet.supportsFormation(id.config_id)) continue;
            @import("ctl_output.zig").print("{d}\tconfig {d}\tlevel {d}\tgrade {s}\tbond {d}\n", .{ @as(u64, @bitCast(id)), id.config_id, @intFromEnum(pet.lv), @tagName(pet.grade), player.world_progress.petFavor(@bitCast(id)).level });
        }
        return true;
    }
    if (!eq(args[1], "inspect")) return false;
    if (args.len != 3) return error.InvalidArguments;
    const guid = try number(u64, args[2]);
    const id: Pet.ID = @bitCast(guid);
    const pet = player.pet.item_map.get(id) orelse return error.PetNotOwned;
    const cfg = authoredConfig(id.config_id) orelse return error.InvalidConfig;
    const progress = &player.world_progress;
    const bond = progress.petFavor(guid);
    @import("ctl_output.zig").print("Kibo {d}, config {d}, level {d}, evolution rank {d}, bond {d}\n", .{ guid, cfg.id, @intFromEnum(pet.lv), @intFromEnum(pet.rank), bond.level });
    if (cfg.petrare == 0) {
        @import("ctl_output.zig").print("  ungraded species\n", .{});
    } else @import("ctl_output.zig").print("  grade {s}\n", .{@tagName(pet.grade)});
    if (stars.row(cfg.id, progress.petStarSoul(guid))) |row|
        @import("ctl_output.zig").print("  Star Soul {d}/{d}, skill level {d} where authored\n", .{ row.stage, row.node, row.skill_level });
    for (aptitude.definitions) |entry| {
        const level = progress.petPotential(guid, entry.talent_id);
        const row = tables.pet_learningtalent.getByEnumIdAndLevel(entry.talent_id, level) orelse return error.InvalidPotential;
        @import("ctl_output.zig").print("  aptitude {d}: level {d}, value {d}\n", .{ entry.attr_id, level, row.range[0] });
    }
    if (progress.petInnate(guid)) |innate| @import("ctl_output.zig").print("  innate {d}\n", .{innate});
    const loadout = progress.petGenes(guid);
    for (loadout[0..genes.fruit_slots], 1..) |gene, slot| {
        @import("ctl_output.zig").print("  gene slot {d}: {d}\n", .{ slot, gene });
    }
    if (combat.maxHp(player, id, pet)) |hp| @import("ctl_output.zig").print("  normal-world maximum HP {d}\n", .{hp});
    if (combat.attributes(player, id, pet)) |values| {
        var attrs = values;
        var it = attrs.iterator();
        @import("ctl_output.zig").print("  normal-world attributes (raw 10006 units)\n", .{});
        while (it.next()) |entry|
            @import("ctl_output.zig").print("    {s} ({d}): {d}\n", .{ @tagName(entry.key), @intFromEnum(entry.key), entry.value.* });
    }
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const packet = try encoding.packOwnedPetInfo(arena.allocator(), id, pet, player.pet.getPetRouletteIndex(id), progress);
    for (packet.inherent_skills.items) |skill|
        @import("ctl_output.zig").print("  skill slot {d}: {d} level {d}\n", .{ skill.skill_slot.?, skill.skill_id.?, skill.skill_lv.? });
    return true;
}

pub fn change(gpa: std.mem.Allocator, player: *Player, args: []const [:0]const u8, now: u32) !Changed {
    if (args.len < 5 or !eq(args[1], "set")) return error.InvalidArguments;
    const guid = try number(u64, args[2]);
    const id: Pet.ID = @bitCast(guid);
    const pet = player.pet.item_map.getPtr(id) orelse return error.PetNotOwned;
    const config = authoredConfig(id.config_id) orelse return error.InvalidConfig;
    if (!tables.pet.supportsFormation(id.config_id)) return error.UnsupportedPetPresentation;
    const progress = &player.world_progress;
    const property = args[3];
    if (eq(property, "level")) {
        if (args.len != 5) return error.InvalidArguments;
        const level = try number(u8, args[4]);
        const row = tables.pet_level.getById(level) orelse return error.InvalidLevel;
        if (row.condition.len != 2 or row.condition[0] != 2004 or
            @intFromEnum(player.basic_info.level) < row.condition[1]) return error.PetLevelLocked;
        const star_progress = progress.petStarSoul(guid);
        if (star_progress != 0) try Player.WorldProgress.validatePetStarSoulAtLevel(id.config_id, level, star_progress);
        pet.lv = @enumFromInt(level);
        pet.exp = 0;
        return .pet;
    }
    if (eq(property, "grade")) {
        if (args.len != 5) return error.InvalidArguments;
        const grade = std.meta.stringToEnum(Pet.Grade, args[4]) orelse return error.InvalidGrade;
        if (config.petrare == 0 or tables.pet_grade.getMaxScoreForConfig(grade, id.config_id) == null)
            return error.InvalidGrade;
        pet.grade = grade;
        return .pet;
    }
    if (eq(property, "bond")) {
        if (args.len != 5) return error.InvalidArguments;
        var state = progress.petFavor(guid);
        state.level = try number(u8, args[4]);
        state.exp = 0;
        if (state.daily_timestamp == 0) state.daily_timestamp = now;
        if (!state.valid()) return error.InvalidBond;
        try progress.setPetFavor(gpa, guid, state);
    } else if (eq(property, "aptitude")) {
        if (args.len != 6) return error.InvalidArguments;
        const attr_id = try number(u32, args[4]);
        const level = try number(u8, args[5]);
        for (aptitude.definitions) |entry| {
            if (entry.attr_id != attr_id) continue;
            try progress.setPetPotential(gpa, guid, entry.talent_id, level);
            return .progress;
        }
        return error.InvalidPotential;
    } else if (eq(property, "gene")) {
        if (args.len != 6) return error.InvalidArguments;
        try progress.setPetGene(gpa, guid, try number(u32, args[4]), try number(u32, args[5]));
    } else if (eq(property, "genes")) {
        if (args.len != 5) return error.InvalidArguments;
        var loadout: genes.Loadout = @splat(0);
        if (!eq(args[4], "none")) {
            var it = std.mem.splitScalar(u8, args[4], ',');
            var count: usize = 0;
            while (it.next()) |text| : (count += 1) {
                if (count == genes.fruit_slots) return error.InvalidGeneSlot;
                loadout[count] = try number(u32, text);
                if (loadout[count] == 0) return error.InvalidGene;
            }
        }
        const current = progress.petGenes(guid);
        var slot: u32 = genes.fruit_slots;
        while (slot > 0) : (slot -= 1) {
            if (current[slot - 1] != 0) try progress.setPetGene(gpa, guid, slot, 0);
        }
        for (loadout, 1..) |gene, index| {
            if (gene == 0) break;
            try progress.setPetGene(gpa, guid, @intCast(index), gene);
        }
    } else if (eq(property, "innate")) {
        if (args.len != 5) return error.InvalidArguments;
        try progress.setPetInnate(gpa, guid, if (eq(args[4], "default")) 0 else try number(u32, args[4]));
    } else if (eq(property, "starsoul")) {
        if (args.len != 6) return error.InvalidArguments;
        const stage = try number(u8, args[4]);
        const node = try number(u8, args[5]);
        var index: u8 = 0;
        while (stars.row(id.config_id, index)) |row| : (index += 1) {
            if (row.stage != stage or row.node != node) continue;
            try progress.setPetStarSoul(gpa, guid, @intFromEnum(pet.lv), index);
            return .progress;
        }
        return error.InvalidStarSoulNode;
    } else return error.UnknownField;
    return .progress;
}
