const std = @import("std");
const logic = @import("logic.zig");
const tables = @import("tables.zig");
const Player = logic.PlayerStore;
const ctl = @import("ctl.zig");
const pets = @import("ctl_pet.zig");
const souls = @import("ctl_soul.zig");
const stars = @import("logic/jp_pet_starsoul.zig");
const out = @import("ctl_output.zig");

pub const Document = struct {
    format: []const u8,
    battle_id: []const u8 = "",
    run_id: []const u8 = "",
    heroes: []const Loadout,
};
pub const Loadout = struct {
    hero: struct { id: u32, level: u32, talent: u32, blessing: u32 },
    anima: struct { id: u32, level: u32, rank: u32, stars: u32 },
    gear: []const struct { slot: u32, id: u32, level: u32, grade: u32, quality: u32 },
    kibo: struct { id: u32, level: u32, bond: u32, innate: u32, genes: []const u32 },
};

pub fn decodeAndApply(gpa: std.mem.Allocator, player: *Player, chunks: []const [:0]const u8, now: u32) !void {
    var encoded: std.Io.Writer.Allocating = .init(gpa);
    defer encoded.deinit();
    for (chunks) |chunk| {
        if (chunk.len < 2 or chunk.len > 801 or chunk[0] != 'x') return error.InvalidLoadoutEncoding;
        for (chunk[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return error.InvalidLoadoutEncoding;
        try encoded.writer.writeAll(chunk[1..]);
    }
    const decoder = std.base64.url_safe_no_pad.Decoder;
    const size = decoder.calcSizeForSlice(encoded.written()) catch return error.InvalidLoadoutEncoding;
    if (size == 0 or size > 6000) return error.LoadoutTooLarge;
    const json = try gpa.alloc(u8, size);
    defer gpa.free(json);
    decoder.decode(json, encoded.written()) catch return error.InvalidLoadoutEncoding;
    const parsed = std.json.parseFromSlice(Document, gpa, json, .{}) catch return error.InvalidLoadoutDocument;
    defer parsed.deinit();
    try apply(gpa, player, parsed.value, now);
}

fn setHero(gpa: std.mem.Allocator, player: *Player, id: [:0]const u8, field: [:0]const u8, value: u32) !void {
    var buffer: [24]u8 = undefined;
    try ctl.changeHeroProgress(gpa, player, &.{ "hero", "set", id, field, try std.fmt.bufPrintZ(&buffer, "{d}", .{value}) });
}
fn setSoul(gpa: std.mem.Allocator, player: *Player, id: [:0]const u8, field: [:0]const u8, value: u32) !void {
    var buffer: [24]u8 = undefined;
    try souls.change(gpa, player, &.{ "soul", "set", id, field, try std.fmt.bufPrintZ(&buffer, "{d}", .{value}) });
}
fn setPet(gpa: std.mem.Allocator, player: *Player, id: [:0]const u8, field: [:0]const u8, value: u32, now: u32) !void {
    var buffer: [24]u8 = undefined;
    _ = try pets.change(gpa, player, &.{ "pet", "set", id, field, try std.fmt.bufPrintZ(&buffer, "{d}", .{value}) }, now);
}

pub fn apply(gpa: std.mem.Allocator, player: *Player, doc: Document, now: u32) !void {
    if (!std.mem.eql(u8, doc.format, "azur-loadout/1")) return error.UnsupportedLoadoutFormat;
    if (doc.heroes.len == 0 or doc.heroes.len > 3 or doc.battle_id.len > 128 or doc.run_id.len > 128) return error.InvalidLoadoutDocument;
    for (doc.heroes, 0..) |loadout, index| {
        for (doc.heroes[0..index]) |previous| if (previous.hero.id == loadout.hero.id) return error.DuplicateLoadoutHero;
        if (loadout.gear.len != 5 or loadout.kibo.genes.len > 7) return error.InvalidLoadoutDocument;
        const id = std.enums.fromInt(Player.Hero.ID, loadout.hero.id) orelse return error.UnknownHero;
        const config = tables.hero.getById(loadout.hero.id) orelse return error.UnknownHero;
        if (config.is_usable == 0) return error.UnknownHero;
        const uuid = logic.Uuid.hero(player.id, id).toInt();
        var hero_buffer: [24]u8 = undefined;
        const hero_text = try std.fmt.bufPrintZ(&hero_buffer, "{d}", .{loadout.hero.id});
        try ctl.changeHeroProgress(gpa, player, &.{ "hero", "unlock", hero_text });
        if (loadout.hero.talent < player.hero.item_map.get(id).?.rank.toInt())
            try setHero(gpa, player, hero_text, "talent", loadout.hero.talent);
        try setHero(gpa, player, hero_text, "level", loadout.hero.level);
        if (loadout.hero.talent != player.hero.item_map.get(id).?.rank.toInt())
            try setHero(gpa, player, hero_text, "talent", loadout.hero.talent);
        try setHero(gpa, player, hero_text, "blessing", loadout.hero.blessing);
        if (@import("logic/jp_hero_grade.zig").maximum(loadout.hero.id) != .zero)
            try player.world_progress.setHeroGrade(gpa, loadout.hero.id, player.hero.item_map.get(id).?.grade);
        const hero = player.hero.item_map.getPtr(id).?;
        for (&hero.system_skill_levels, config.skill_system) |*level, skill| {
            var target: u32 = @intFromEnum(level.*);
            while (target > 0) : (target -= 1) {
                const row = tables.skill_level.getByIdAndLevel(skill, target) orelse continue;
                if (row.hero_level <= hero.lv.toInt() and row.hero_rank <= hero.rank.toInt()) break;
            }
            if (target == 0) return error.SkillProgressionLocked;
            level.* = @enumFromInt(@as(u8, @intCast(target)));
        }

        var used_slots: u8 = 0;
        for (loadout.gear) |gear| {
            const cfg = tables.accessory.getById(gear.id) orelse return error.InvalidConfig;
            if (gear.slot < 1 or gear.slot > 5 or cfg.slot != gear.slot) return error.InvalidGearSlot;
            const bit = @as(u8, 1) << @as(u3, @intCast(gear.slot - 1));
            if (used_slots & bit != 0) return error.InvalidGearSlot;
            used_slots |= bit;
            var selected: u32 = 0;
            const equipped = player.gear.equipped(uuid)[gear.slot - 1];
            if (player.gear.item_map.get(equipped)) |item| {
                if (item.config_id == gear.id) selected = equipped;
            }
            if (selected == 0) for (player.gear.item_map.keys(), player.gear.item_map.values()) |guid, item| {
                if (item.config_id == gear.id and item.hero_id == 0 and (selected == 0 or guid < selected)) selected = guid;
            };
            if (selected == 0) selected = try player.gear.create(gpa, gear.id, gear.level);
            try player.gear.setLevel(selected, gear.level);
            try player.gear.setGrade(selected, gear.grade);
            try player.gear.setQuality(selected, gear.quality);
            try player.gear.equip(player.id, &player.hero, id, selected);
        }
        var anima: u32 = 0;
        if (hero.soul_essence_id != 0 and tables.soulessence.configId(hero.soul_essence_id) == loadout.anima.id) anima = hero.soul_essence_id;
        if (anima == 0) for (player.soul_essence.item_map.keys(), player.soul_essence.item_map.values()) |guid, item| {
            if (tables.soulessence.configId(guid) == loadout.anima.id and item.hero_id == 0 and (anima == 0 or guid < anima)) anima = guid;
        };
        if (anima == 0) anima = try player.soul_essence.create(gpa, loadout.anima.id);
        var anima_buffer: [24]u8 = undefined;
        const anima_text = try std.fmt.bufPrintZ(&anima_buffer, "{d}", .{anima});
        try setSoul(gpa, player, anima_text, "rank", loadout.anima.rank);
        try setSoul(gpa, player, anima_text, "level", loadout.anima.level);
        try setSoul(gpa, player, anima_text, "stars", loadout.anima.stars);
        try souls.change(gpa, player, &.{ "soul", "equip", anima_text, hero_text });

        var pet_guid: u64 = 0;
        if (hero.pet_id != 0 and @as(Player.Pet.ID, @bitCast(hero.pet_id)).config_id == loadout.kibo.id) pet_guid = hero.pet_id;
        if (pet_guid == 0) for (player.pet.item_map.keys(), player.pet.item_map.values()) |guid, pet| {
            const raw: u64 = @bitCast(guid);
            if (guid.config_id == loadout.kibo.id and pet.hero_ref == .none and (pet_guid == 0 or raw < pet_guid)) pet_guid = raw;
        };
        if (pet_guid == 0) pet_guid = @bitCast(try pets.add(gpa, player, loadout.kibo.id, .base, now));
        var pet_buffer: [24]u8 = undefined;
        const pet_text = try std.fmt.bufPrintZ(&pet_buffer, "{d}", .{pet_guid});
        try player.world_progress.setPetStarSoul(gpa, pet_guid, 100, 0);
        try setPet(gpa, player, pet_text, "level", loadout.kibo.level, now);
        try setPet(gpa, player, pet_text, "bond", loadout.kibo.bond, now);
        try setPet(gpa, player, pet_text, "innate", loadout.kibo.innate, now);
        var gene_buffer: [100]u8 = undefined;
        var gene_writer = std.Io.Writer.fixed(&gene_buffer);
        for (loadout.kibo.genes, 0..) |gene, n| {
            if (gene == 0) return error.InvalidGene;
            try gene_writer.print("{s}{d}", .{ if (n == 0) "" else ",", gene });
        }
        const gene_text = try gpa.dupeZ(u8, if (loadout.kibo.genes.len == 0) "none" else gene_writer.buffered());
        defer gpa.free(gene_text);
        _ = try pets.change(gpa, player, &.{ "pet", "set", pet_text, "genes", gene_text }, now);
        for (@import("logic/jp_pet_potential.zig").definitions) |entry|
            try player.world_progress.setPetPotential(gpa, pet_guid, entry.talent_id, 7);
        var star_index: u8 = 0;
        while (stars.row(loadout.kibo.id, star_index)) |row| {
            if (row.gold == 0 or row.minimum_level > loadout.kibo.level or stars.row(loadout.kibo.id, star_index + 1) == null) break;
            star_index += 1;
        }
        try player.world_progress.setPetStarSoul(gpa, pet_guid, loadout.kibo.level, star_index);
        const pet = player.pet.item_map.getPtr(@bitCast(pet_guid)) orelse return error.PetNotOwned;
        if (hero.pet_id != 0 and hero.pet_id != pet_guid) {
            const old = player.pet.item_map.getPtr(@bitCast(hero.pet_id)) orelse return error.InvalidPetLink;
            if (@intFromEnum(old.hero_ref) != uuid) return error.InvalidPetLink;
            old.hero_ref = .none;
        }
        if (pet.hero_ref != .none and @intFromEnum(pet.hero_ref) != uuid) return error.InvalidPetLink;
        pet.hero_ref = @enumFromInt(uuid);
        hero.pet_id = pet_guid;
        Player.FormationPets.assign(player, id, pet_guid);
        hero.hp = @enumFromInt(logic.big_world.getHeroMaxHp(player, id));
        out.print("{s} ({d}): level {d}, Talent {d}, blessing {d}; five gear pieces; Anima {d}; Kibo {d}, Potential S, Star Soul index {d}.\n", .{ config.english_name, loadout.hero.id, loadout.hero.level, loadout.hero.talent, loadout.hero.blessing, anima, pet_guid, star_index });
    }
    out.print("Party order and other characters remain unchanged. Existing Kibo overall grades are preserved; newly created Kibos start at their normal grade.\n", .{});
}
