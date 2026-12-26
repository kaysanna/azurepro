const std = @import("std");
const proto = @import("proto");
const pb = proto.pb;
const encoding = @import("../encoding.zig");
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const pet_combat = @import("../logic/jp_pet_combat.zig");
const genes = @import("../logic/jp_pet_genes.zig");
const starsoul = @import("../logic/jp_pet_starsoul.zig");
const AnyTransaction = @import("../messaging.zig").AnyTransaction;
const PlayerStore = logic.PlayerStore;

pub fn sync(txn: *AnyTransaction) !void {
    if (comptime proto.is_jp) {
        var active = try @import("jp_endgame_loadout.zig").activeSnapshot(txn);
        const player = if (active) |*view| view else txn.player_store;
        txn.services.battle.syncPets(player);
        const energy = try txn.services.battle.takePetEnergy(txn.arena);
        if (energy.infos.items.len != 0) try txn.send(.CSProtoObjBattleInfoSync, energy);
        const message = try pack(txn.arena, player);
        if (message.heros.items.len != 0) try txn.send(.CSProtoHeroAttrInfoSync, message);
        const hero_favor = try packHeroFavor(txn.arena, player);
        if (hero_favor.heros.items.len != 0) try txn.send(.CSProtoHeroAttrInfoSync, hero_favor);
    }
}

pub fn syncOwnedMount(txn: *AnyTransaction, id: PlayerStore.Pet.ID) !void {
    if (comptime !proto.is_jp) return;
    const mount = try packOwnedMount(txn.arena, txn.player_store, id) orelse return;
    var buffer: [1]pb.HeroAttrInfo = undefined;
    var rows: std.ArrayList(pb.HeroAttrInfo) = .initBuffer(&buffer);
    rows.appendAssumeCapacity(mount);
    try txn.send(.CSProtoHeroAttrInfoSync, .{ .heros = rows });
}

fn packOwnedMount(arena: std.mem.Allocator, player: *const PlayerStore, id: PlayerStore.Pet.ID) !?pb.HeroAttrInfo {
    const pet = player.pet.available(id) orelse return null;
    if (tables.mount.getById(id.config_id) == null) return null;
    if (pet_combat.boundHero(player, id, pet) != null) return null;
    return packPet(arena, player, id, pet);
}

fn packHeroFavor(arena: std.mem.Allocator, player: *PlayerStore) !pb.SCHeroAttrInfoSync {
    var heroes: std.ArrayList(pb.HeroAttrInfo) = .empty;
    const alternate_avatar: u32 = switch (player.basic_info.sex) {
        .female => tables.game.avatar_hero_id_male,
        .male => tables.game.avatar_hero_id_female,
    };
    var items = player.hero.item_map.iterator();
    while (items.next()) |item| {
        const id = item.key;
        if (@intFromEnum(id) == alternate_avatar) continue;
        var attrs: logic.big_world.Attributes = .init(.{});
        pet_combat.heroFavorAttributes(player, id, &attrs);
        var values: std.ArrayList(pb.FightAttrOne) = try .initCapacity(arena, attrs.count());
        encoding.packFightAttrs(&attrs, &values);

        var parts: std.ArrayList(pb.HeroAttrSubModuleInfo) = try .initCapacity(arena, 1);
        parts.appendAssumeCapacity(.{ .sub_module_id = 0, .attrs = .{ .attrs = values } });
        var modules: std.ArrayList(pb.HeroAttrModuleInfo) = try .initCapacity(arena, 1);
        modules.appendAssumeCapacity(.{
            .module_type = @intFromEnum(pb.HeroAttrModuleType.HeroAttrModuleType_HamtPetFavor),
            .sub_modules = parts,
        });
        try heroes.append(arena, .{
            .hero_guid = logic.Uuid.hero(player.id, id).toInt(),
            .hero_conf_id = @intFromEnum(id),
            .type = @intFromEnum(pb.FightObjType.FO_Hero),
            .modules = modules,
        });
    }
    return .{ .heros = heroes };
}

fn pack(arena: std.mem.Allocator, player: *const PlayerStore) !pb.SCHeroAttrInfoSync {
    var pets: std.ArrayList(pb.HeroAttrInfo) = .empty;
    for (player.pet.item_map.keys(), player.pet.item_map.values()) |id, pet| {
        if (!tables.pet.supportsFormation(id.config_id)) continue;
        _ = pet_combat.boundHero(player, id, pet) orelse continue;
        const row = try packPet(arena, player, id, pet) orelse continue;
        try pets.append(arena, row);
    }
    return .{ .heros = pets };
}

fn packPet(arena: std.mem.Allocator, player: *const PlayerStore, id: PlayerStore.Pet.ID, pet: PlayerStore.Pet.Item) !?pb.HeroAttrInfo {
    var attrs = pet_combat.attributes(player, id, pet) orelse return null;
    var values: std.ArrayList(pb.FightAttrOne) = try .initCapacity(arena, logic.big_world.Attributes.len);
    encoding.packFightAttrs(&attrs, &values);

    const innate = player.world_progress.petInnate(@bitCast(id));
    var parts: std.ArrayList(pb.HeroAttrSubModuleInfo) = try .initCapacity(arena, 1);
    const skills = try packStarSoulSkills(arena, player, id, innate != null);
    parts.appendAssumeCapacity(.{ .sub_module_id = 0, .attrs = .{ .attrs = values }, .skills = skills });
    var modules: std.ArrayList(pb.HeroAttrModuleInfo) = try .initCapacity(arena, 2);
    modules.appendAssumeCapacity(.{
        .module_type = @intFromEnum(pb.HeroAttrModuleType.HAMT_PET_INHERENT),
        .sub_modules = parts,
    });
    if (try packGeneModule(arena, innate, &player.world_progress.petGenes(@bitCast(id)))) |module| modules.appendAssumeCapacity(module);
    return .{
        .hero_guid = @bitCast(id),
        .hero_conf_id = id.config_id,
        .type = @intFromEnum(pb.FightObjType.FO_Pet),
        .modules = modules,
    };
}

fn packGeneModule(arena: std.mem.Allocator, innate: ?u32, loadout: []const u32) !?pb.HeroAttrModuleInfo {
    var skills: std.ArrayList(pb.UnitSkillInfo) = try .initCapacity(arena, loadout.len + 1);
    if (innate) |skill_id| skills.appendAssumeCapacity(.{ .skill_id = skill_id, .skill_lv = 1, .skill_slot = 0, .type = 0 });
    for (loadout) |gene_id| {
        const gene = genes.gene(gene_id) orelse continue;
        if (gene.attributes.len != 0) continue;
        skills.appendAssumeCapacity(.{ .skill_id = gene_id, .skill_lv = 1, .skill_slot = 0, .type = 0 });
    }
    if (skills.items.len == 0) return null;
    var parts: std.ArrayList(pb.HeroAttrSubModuleInfo) = try .initCapacity(arena, 1);
    parts.appendAssumeCapacity(.{ .sub_module_id = 0, .attrs = .{ .attrs = .empty }, .skills = .{ .skills = skills } });
    return .{ .module_type = @intFromEnum(pb.HeroAttrModuleType.HAMT_PET_GEN), .sub_modules = parts };
}

fn packStarSoulSkills(arena: std.mem.Allocator, player: *const PlayerStore, id: PlayerStore.Pet.ID, full_deck: bool) !?pb.FightSkillInfo {
    const index = player.world_progress.petStarSoul(@bitCast(id));
    const level: u8 = if (starsoul.row(id.config_id, index)) |row| row.skill_level else if (full_deck) 1 else return null;
    if (!full_deck and level <= 1) return null;

    const config = tables.pet.getById(id.config_id) orelse return null;
    const normal = try encoding.packPetSkills(arena, config, level, .normal);
    const upgraded = for (normal.items) |skill| {
        if ((skill.skill_lv orelse 0) > 1) break true;
    } else false;
    if (!upgraded and !full_deck) return null;

    var skills: std.ArrayList(pb.UnitSkillInfo) = try .initCapacity(arena, normal.items.len);
    for (normal.items) |skill| {
        skills.appendAssumeCapacity(.{ .skill_id = skill.skill_id, .skill_lv = skill.skill_lv, .skill_slot = skill.skill_slot });
    }
    return .{ .skills = skills };
}
