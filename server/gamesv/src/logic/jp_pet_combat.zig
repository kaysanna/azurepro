const std = @import("std");
const tables = @import("../tables.zig");
const big_world = @import("big_world.zig");
const source = @import("jp_pet_combat_data.zig");
const starsoul = @import("jp_pet_starsoul.zig");
const favor = @import("jp_pet_favor.zig");
const genes = @import("jp_pet_genes.zig");
const innates = @import("jp_pet_innates.zig");
const PlayerStore = @import("PlayerStore.zig");
const is_jp = @import("proto").is_jp;
const Property = big_world.EBattlePropertyType;
const Pet = PlayerStore.Pet;

pub const feature = source.feature;
pub const favor_level = source.favor_level;

pub fn maxHp(player: *const PlayerStore, id: Pet.ID, pet: Pet.Item) ?u32 {
    const values = attributes(player, id, pet) orelse return null;
    const base: f32 = @as(f32, @floatFromInt(values.get(.maxhp) orelse return null)) / 10_000;
    const extra: f32 = @floatFromInt(values.get(.extra_maxhp) orelse 0);
    const percent: f32 = @as(f32, @floatFromInt(values.get(.per_maxhp) orelse 0)) / 10_000;
    return @intFromFloat(@max(0, base * percent + (base + extra)));
}

pub fn attributes(player: *const PlayerStore, id: Pet.ID, pet: Pet.Item) ?big_world.Attributes {
    if (comptime !is_jp) return null;
    const species = tables.template_value.getById(id.config_id) orelse return null;
    const growth = tables.template_value.getById(5_001_000 + @as(u32, @intFromEnum(pet.lv))) orelse return null;

    var growth_factors: std.EnumMap(Property, f32) = .init(.{});
    for (growth.base_attribute) |entry| {
        const key = std.enums.fromInt(Property, entry.key) orelse continue;
        growth_factors.put(key, entry.value);
    }

    var out: big_world.Attributes = .init(.{});
    for (species.base_attribute) |entry| {
        const key = std.enums.fromInt(Property, entry.key) orelse continue;
        const growth_factor = growth_factors.get(key) orelse continue;
        const divisor: f64 = if (wireScaled(key) or key == .mdef) 10_000 else 1;
        const normal: f32 = @floatCast(@as(f64, entry.value) * @as(f64, growth_factor) / divisor);
        out.put(key, toWire(key, trainedBase(player, id, entry.key, normal)));
    }
    addOwnerInheritance(player, id, pet, &out);
    const progress = player.world_progress.petStarSoul(@bitCast(id));
    if (starsoul.row(id.config_id, progress)) |row| {
        for (row.attrs) |attr| {
            const key: Property = @enumFromInt(if (attr.id == 229) 2229 else attr.id);
            const scale: i64 = if (wireScaled(key)) 10_000 else 1;
            out.put(key, (out.get(key) orelse 0) + @as(i64, attr.value) * scale);
        }
    }
    addGenes(player, id, &out);
    @import("jp_pet_catalog.zig").appendCombatAttributes(player, id.config_id, &out);
    return out;
}

fn addGenes(player: *const PlayerStore, id: Pet.ID, out: *big_world.Attributes) void {
    for (player.world_progress.petGenes(@bitCast(id))) |gene_id| {
        const gene = genes.gene(gene_id) orelse continue;
        addGeneStats(gene.attributes, out);
    }
    if (player.world_progress.petInnate(@bitCast(id))) |innate| addGeneStats(innates.stats(innate), out);
}

fn addGeneStats(attributes_list: anytype, out: *big_world.Attributes) void {
    for (attributes_list) |attr| {
        const attr_id = switch (attr.id) {
            1, 3, 5, 229 => attr.id + 2000,
            else => attr.id,
        };
        const key = std.enums.fromInt(Property, attr_id) orelse continue;
        const scale: i64 = if (wireScaled(key)) 10_000 else 1;
        out.put(key, (out.get(key) orelse 0) + @as(i64, attr.value) * scale);
    }
}

fn trainedBase(player: *const PlayerStore, id: Pet.ID, attr_id: u32, normal: f32) f32 {
    for (source.training) |training| {
        if (training.attr_id != attr_id) continue;
        const level = player.world_progress.petPotential(@bitCast(id), training.talent_id);
        const potential = if (tables.pet_learningtalent.getByEnumIdAndLevel(training.talent_id, level)) |entry| entry.range[0] else 100;
        const comprehension = @as(f64, @floatFromInt(potential)) / 100;
        const hobby = @as(f64, @floatFromInt(training.hobby_raw)) / 100;
        const base: f64 = normal;
        return @floatCast(if (training.is_ratio)
            (100 * hobby + base) + 100 * comprehension
        else
            (base * hobby) * comprehension);
    }
    return normal;
}

fn addOwnerInheritance(player: *const PlayerStore, id: Pet.ID, pet: Pet.Item, out: *big_world.Attributes) void {
    const hero_id = boundHero(player, id, pet) orelse return;
    var owner_attrs: big_world.Attributes = .init(.{});
    big_world.fullHeroAttributes(player, hero_id, &owner_attrs);
    const bond = player.world_progress.petFavor(@bitCast(id));
    const favor_factor = @as(f64, @floatFromInt(favor.inheritance(bond.level))) / 10_000;
    for (source.inheritance) |mapping| {
        const base = @as(f32, @floatFromInt(owner_attrs.get(@enumFromInt(mapping.base_id)) orelse 0)) / 10_000;
        const percent: f32 = @floatFromInt(owner_attrs.get(@enumFromInt(mapping.percent_id)) orelse 0);
        const extra: f32 = @floatFromInt(owner_attrs.get(@enumFromInt(mapping.extra_id)) orelse 0);
        const add = @floor(base * percent / 10_000 + extra);
        const inherited = @floor(@as(f64, base + add + @as(f32, @floatFromInt(mapping.adjustment))) * favor_factor);
        const key: Property = @enumFromInt(mapping.pet_id);
        out.put(key, (out.get(key) orelse 0) + @as(i64, @intFromFloat(inherited)));
    }
}

pub fn boundHero(player: *const PlayerStore, id: Pet.ID, pet: Pet.Item) ?tables.hero.Id {
    const owner = pet.hero_ref.toUuid() orelse return null;
    if (owner.player_id != player.id.toInt() or owner.object_type.toFightObjType() != .FO_Hero) return null;
    const hero_id = std.enums.fromInt(tables.hero.Id, owner.config_id) orelse return null;
    const hero = player.hero.item_map.get(hero_id) orelse return null;
    return if (hero.pet_id == @as(u64, @bitCast(id))) hero_id else null;
}

pub fn heroFavorAttributes(player: *const PlayerStore, hero_id: tables.hero.Id, out: *big_world.Attributes) void {
    if (comptime !is_jp) return;
    const hero = player.hero.item_map.get(hero_id) orelse return;
    if (hero.pet_id == 0) return;
    const id: Pet.ID = @bitCast(hero.pet_id);
    const pet = player.pet.item_map.get(id) orelse return;
    if (boundHero(player, id, pet) != hero_id) return;
    const bond = player.world_progress.petFavor(hero.pet_id);
    for (favor.heroAttributes(bond.level)) |effect| {
        const key: Property = @enumFromInt(effect.id);
        out.put(key, (out.get(key) orelse 0) + effect.value);
    }
}

fn wireScaled(attr: Property) bool {
    return switch (attr) {
        .atk, .def, .maxhp, .weakness_point_max, .mastery, .break_value => true,
        else => false,
    };
}

fn toWire(attr: Property, value: f32) i64 {
    const scale: f64 = if (wireScaled(attr)) 10_000 else 1;
    return @intFromFloat(@as(f64, value) * scale);
}
