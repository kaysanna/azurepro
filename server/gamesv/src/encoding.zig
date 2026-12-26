pub const group_manager_capacity = PlayerStore.Lineup.GroupMap.len + 1;
pub fn packGroupManagers(
    player_store: *PlayerStore,
    group_mgrs: *std.ArrayList(pb.GroupManager),
    group_mgrs_buf: []pb.GroupManager,
    groups_buf: []pb.Group,
    group_heros_buf: []pb.GroupHeroPos,
) void {
    const formations_per_group = PlayerStore.Lineup.Formation.count;
    const heros_per_formation = PlayerStore.Lineup.Formation.HeroPos.count;

    group_mgrs.* = .initBuffer(group_mgrs_buf);

    var group_iterator = player_store.lineup.group_map.iterator();
    var group_i: usize = 0;

    while (group_iterator.next()) |entry| : (group_i += 1) {
        const formation_group = entry.value;

        var group_manager: pb.GroupManager = .{
            .groups = .initBuffer(groups_buf[group_i * formations_per_group ..][0..formations_per_group]),
            .type = entry.key.toGroupManagerType(),
            .cur_group = formation_group.cur_formation + 1,
            .last_group = formation_group.cur_formation + 1,
            .src = .GMS_DEAULFT,
        };

        for (
            &formation_group.formation_names,
            formation_group.formation_heros,
            formation_group.formation_controls,
            0..,
        ) |*name, heros, control, i| {
            var group: pb.Group = .{
                .id = @intCast(i + 1),
                .control = if (control.toHeroId()) |id|
                    logic.Uuid.hero(player_store.id, id).toInt()
                else
                    null,
                .group_name = name.view(),
                .heros = .initBuffer(group_heros_buf[((group_i * formations_per_group) + i) * heros_per_formation ..][0..heros_per_formation]),
            };

            for (heros, 0..) |hero_pos, slot_index| {
                const hero_id = hero_pos.toHeroId() orelse {
                    var empty: pb.GroupHeroPos = .{ .hero_id = null };
                    if (comptime proto.is_jp) empty.pet_id = 0;
                    group.heros.appendAssumeCapacity(empty);
                    continue;
                };

                const uuid: logic.Uuid = .hero(player_store.id, hero_id);
                var slot: pb.GroupHeroPos = .{ .hero_id = uuid.toInt() };
                if (comptime proto.is_jp) slot.pet_id = if (entry.key == .world)
                    PlayerStore.FormationPets.slotPet(player_store, i, slot_index)
                else if (player_store.hero.item_map.get(hero_id)) |hero| hero.pet_id else 0;
                group.heros.appendAssumeCapacity(slot);
            }

            group_manager.groups.appendAssumeCapacity(group);
        }

        group_mgrs.appendAssumeCapacity(group_manager);
    }
    const first = group_i * formations_per_group;
    var groups: std.ArrayList(pb.Group) = .initBuffer(groups_buf[first..][0..PlayerStore.KiboArena.count]);
    for (0..PlayerStore.KiboArena.count) |index| groups.appendAssumeCapacity(.{ .id = @intCast(index + 1), .heros = .empty, .group_name = "", .control = 0, .pet_duel_group_info = player_store.kibo_arena.packet(index) });
    group_mgrs.appendAssumeCapacity(.{ .groups = groups, .type = 6, .cur_group = player_store.kibo_arena.data.current, .last_group = player_store.kibo_arena.data.current, .src = .GMS_DEAULFT });
}

pub fn packFightAttrs(
    attributes: *logic.big_world.Attributes,
    out: *std.ArrayList(pb.FightAttrOne),
) void {
    var it = attributes.iterator();

    while (it.next()) |entry| out.appendAssumeCapacity(.{
        .attr_id = @intFromEnum(entry.key),
        .attr_val = entry.value.*,
    });
}

pub fn packObjBattleInfoSync(
    arena: Allocator,
    battle: *logic.Services.Battle,
    reason: u32,
) Allocator.Error!pb.SCObjBattleInfoSync {
    return packBattleResources(arena, battle, reason, true);
}

pub fn packCombatBattleInfoSync(arena: Allocator, battle: *logic.Services.Battle) Allocator.Error!pb.SCObjBattleInfoSync {
    return packBattleResources(arena, battle, 0, !proto.is_jp);
}

fn packBattleResources(
    arena: Allocator,
    battle: *logic.Services.Battle,
    reason: u32,
    include_all_sp: bool,
) Allocator.Error!pb.SCObjBattleInfoSync {
    var infos: std.ArrayList(pb.ObjBattleInfo) = try .initCapacity(arena, battle.modified_count);
    const slice = battle.objects.slice();

    const uuid_list = slice.items(.uuid);
    const hp_list = slice.items(.hp);
    const sp_list = slice.items(.sp);

    const modified = battle.modified();

    while (modified.next()) |index| {
        const energy_changed = battle.takeEnergyChanged(index);
        infos.appendAssumeCapacity(.{
            .uuid = uuid_list[index].toInt(),
            .hp = hp_list[index].toInt(),
            .sp = if (include_all_sp or energy_changed) sp_list[index].toInt() else null,
            .alive_state = hp_list[index].aliveState().toAliveStateType(),
            .reason = reason,
        });
    }

    return .{ .infos = infos };
}

pub fn packOwnedPets(arena: Allocator, player: *const PlayerStore) Allocator.Error!std.ArrayList(pb.PetbaseInfo) {
    var pets: std.ArrayList(pb.PetbaseInfo) = try .initCapacity(arena, player.pet.item_map.count());
    for (player.pet.item_map.keys(), player.pet.item_map.values()) |id, pet| {
        if (!tables.pet.supportsFormation(id.config_id)) continue;
        pets.appendAssumeCapacity(try packOwnedPetInfo(arena, id, pet, player.pet.getPetRouletteIndex(id), &player.world_progress));
    }
    return pets;
}

pub fn packOwnedPetInfo(
    arena: Allocator,
    pet_id: PlayerStore.Pet.ID,
    pet: PlayerStore.Pet.Item,
    roulette_index: ?PlayerStore.Pet.RouletteIndex,
    progress: *const PlayerStore.WorldProgress,
) Allocator.Error!pb.PetbaseInfo {
    const guid: u64 = @bitCast(pet_id);
    var info = try packPetInfo(arena, pet_id, pet, roulette_index, progress.petStarSoul(guid));
    if (comptime proto.is_jp) {
        info.satiety_val = @import("logic/jp_mount_actions.zig").published(progress.petMountSatiety(guid));
        for (info.comprehension.items, tables.pet_learningenum.list) |*stat, definition| {
            const level = progress.petPotential(guid, definition.id);
            const entry = tables.pet_learningtalent.getByEnumIdAndLevel(definition.id, level) orelse continue;
            stat.level = entry.type;
            stat.value = @intCast(entry.range[0]);
        }
        const favor = progress.petFavor(guid);
        info.favor_lv = favor.level;
        info.favor_val = favor.exp;
        if (favor.daily_timestamp != 0) {
            info.daily_favor_time = favor.daily_timestamp;
            info.daily_favor_count = favor.daily_count;
        }
        if (favor.caressed or favor.fruit_favor != 0) {
            const rules = @import("logic/jp_pet_favor.zig");
            info.daily_favor_val = try .initCapacity(arena, 2);
            if (favor.caressed) info.daily_favor_val.appendAssumeCapacity(.{ .source_type = rules.caress_source, .favor_val = rules.caressGain() });
            if (favor.fruit_favor != 0) info.daily_favor_val.appendAssumeCapacity(.{ .source_type = rules.fruit_source, .favor_val = favor.fruit_favor });
        }
        const gene_rules = @import("logic/jp_pet_genes.zig");
        info.gene_state = gene_rules.open_slot_pairs;
        if (progress.petInnate(guid)) |innate|
            try info.gene_infos.append(arena, .{ .pos = gene_rules.innate_pos, .gene_id = innate, .gene_lv = 1 });
        const genes = progress.petGenes(guid);
        for (genes[0..gene_rules.fruit_slots], 1..) |gene, slot| {
            if (gene == 0) continue;
            try info.gene_infos.append(arena, .{ .pos = gene_rules.wirePos(slot), .gene_id = gene, .gene_lv = 1 });
        }
    }
    return info;
}

pub fn packPetInfo(
    arena: Allocator,
    pet_id: PlayerStore.Pet.ID,
    pet: PlayerStore.Pet.Item,
    roulette_index: ?PlayerStore.Pet.RouletteIndex,
    star_soul: u8,
) Allocator.Error!pb.PetbaseInfo {
    const pet_table_entry = tables.pet.getById(pet_id.config_id).?;
    const starsoul = @import("logic/jp_pet_starsoul.zig");
    const desired_level: u8 = if (comptime proto.is_jp) blk: {
        const row = starsoul.row(pet_id.config_id, star_soul) orelse break :blk 1;
        break :blk row.skill_level;
    } else 1;

    var pet_info: pb.PetbaseInfo = .{
        .pet_name = pet.name.viewOrNull(),
        .guid = @bitCast(pet_id),
        .feature = 1,
        .comprehension = try .initCapacity(arena, tables.pet_learningenum.list.len),
        .inherent_skills = try packPetSkills(arena, pet_table_entry, desired_level, .inventory),
        .lv = @intFromEnum(pet.lv),
        .config_id = pet_id.config_id,
        .rank = @intFromEnum(pet.rank),
        .hero_id = @intFromEnum(pet.hero_ref),
        .speed = if (tables.mount.getById(pet_id.config_id)) |mount| mount.fast_move_speed else null,
        .roulette_pos = if (roulette_index) |p| @intFromEnum(p) else null,
        .box_id = pet.box.toInt(),
        .grade = if (comptime proto.is_jp)
            tables.pet_grade.getMaxScoreForConfig(pet.grade, pet_id.config_id) orelse
                std.debug.panic("native pet grade partition missing: config={d} stage={d} rare={d} grade={s}", .{ pet_id.config_id, pet_table_entry.pet_stage, pet_table_entry.petrare, @tagName(pet.grade) })
        else
            tables.pet_grade.getMaxScore(pet.grade),
        .type = @intFromEnum(pb.PetType.PT_NORMAL),
        .satiety_val = tables.game.pet_satiety_max_value,

        .exp = 0,
        .is_lock = true,
        .talent_id = .empty,
        .base_lv = 1,
        .favor_lv = 1,
        .favor_val = 0,
    };
    if (comptime proto.is_jp) {
        pet_info.soul_link_level = starsoul.wireLevel(pet_id.config_id, star_soul);
    }

    for (tables.pet_learningenum.list) |entry| {
        const talent_enum_id = if (proto.is_jp) entry.id else entry.enum_num;
        pet_info.comprehension.appendAssumeCapacity(.{
            .attr_id = entry.enum_num,
            .level = if (tables.pet_learningtalent.getByEnumId(talent_enum_id)) |e| e.type else 1,
            .cur_exp = 0,
            .value = @intCast(tables.pet_learningtalent.getMinLevelValue(talent_enum_id) orelse 0),
        });
    }

    return pet_info;
}

pub fn packPetSkills(
    arena: Allocator,
    config: tables.pet.Entry,
    desired_level: u8,
    comptime scope: enum { inventory, normal },
) Allocator.Error!std.ArrayList(pb.PetSkillInfo) {
    const normal_count = defaultPetCombatSkillCount(config) + config.fixed_skill_list.len +
        config.break_skill_list.len + config.f_propertyskill_list.len;
    const inventory_only_count = if (scope == .inventory)
        config.kibo_b_propertyskill_list.len + config.b_propertyskill_list.len +
            (if (comptime proto.is_jp) 0 else config.kibo_f_propertyskill_list.len)
    else
        0;
    var skills: std.ArrayList(pb.PetSkillInfo) = try .initCapacity(arena, normal_count + inventory_only_count);

    if (comptime proto.is_jp) {
        if (defaultPetBlinkSkill(config)) |skill| {
            skills.appendAssumeCapacity(.{
                .skill_slot = @intFromEnum(logic.big_world.ESkillSlotType.pet_ultra_blink),
                .skill_id = skill,
                .skill_lv = 1,
            });
        }
        for (config.signature_skill_list) |entry| {
            if (entry[1] == 0) continue;
            const slot = tables.game.pet_signatureskilllist;
            skills.appendAssumeCapacity(.{
                .skill_slot = slot,
                .skill_id = entry[1],
                .skill_lv = petSkillLevel(slot, entry[1], desired_level, false),
            });
            break;
        }
        var ordinary: u32 = 0;
        for (config.skill_list) |entry| {
            if (ordinary >= config.skill_list_count) break;
            if (entry[1] == 0) continue;
            const slot = tables.game.pet_skilllist[0] + ordinary;
            skills.appendAssumeCapacity(.{
                .skill_slot = slot,
                .skill_id = entry[1],
                .skill_lv = petSkillLevel(slot, entry[1], desired_level, false),
            });
            ordinary += 1;
        }
    }

    for (config.fixed_skill_list) |entry| {
        skills.appendAssumeCapacity(.{
            .skill_slot = entry.key,
            .skill_id = entry.value,
            .skill_lv = petSkillLevel(entry.key, entry.value, desired_level, true),
        });
    }

    for (config.break_skill_list) |entry| {
        skills.appendAssumeCapacity(.{
            .skill_slot = entry.key,
            .skill_id = entry.value,
            .skill_lv = petSkillLevel(entry.key, entry.value, desired_level, false),
        });
    }

    if (scope == .inventory) {
        for (config.kibo_b_propertyskill_list) |entry| {
            skills.appendAssumeCapacity(.{
                .skill_slot = entry.key,
                .skill_id = entry.value,
                .skill_lv = 1,
            });
        }
        if (comptime !proto.is_jp) for (config.kibo_f_propertyskill_list) |entry| {
            skills.appendAssumeCapacity(.{
                .skill_slot = entry.key,
                .skill_id = entry.value,
                .skill_lv = 1,
            });
        };
    }

    for (config.f_propertyskill_list) |entry| {
        skills.appendAssumeCapacity(.{
            .skill_slot = entry.key,
            .skill_id = entry.value,
            .skill_lv = petSkillLevel(entry.key, entry.value, desired_level, false),
        });
    }

    if (scope == .inventory) for (config.b_propertyskill_list) |entry| {
        skills.appendAssumeCapacity(.{
            .skill_slot = entry.key,
            .skill_id = entry.value,
            .skill_lv = petSkillLevel(entry.key, entry.value, desired_level, false),
        });
    };

    return skills;
}

fn defaultPetCombatSkillCount(config: tables.pet.Entry) usize {
    if (comptime !proto.is_jp) return 0;
    var count: usize = @intFromBool(defaultPetBlinkSkill(config) != null);
    for (config.signature_skill_list) |entry| {
        if (entry[1] != 0) {
            count += 1;
            break;
        }
    }
    var ordinary: u32 = 0;
    for (config.skill_list) |entry| {
        if (ordinary >= config.skill_list_count) break;
        if (entry[1] == 0) continue;
        ordinary += 1;
    }
    return count + ordinary;
}

fn defaultPetBlinkSkill(config: tables.pet.Entry) ?u32 {
    if (comptime !proto.is_jp) return null;
    for (config.blink_skill_list) |entry| {
        if (entry[0] == @intFromEnum(logic.big_world.ESkillSlotType.pet_ultra_blink) and entry[1] != 0 and entry[2] == 1)
            return entry[1];
    }
    return null;
}

fn petSkillLevel(slot: u32, skill_id: u32, desired: u8, fixed: bool) u32 {
    if (comptime !proto.is_jp) return 1;
    const ordinary = slot == tables.game.pet_signatureskilllist or slot == tables.game.pet_breakskilllist or
        (!fixed and slot >= tables.game.pet_skilllist[0] and slot <= tables.game.pet_skilllist[1]);
    if (!ordinary) return 1;
    var level: u32 = desired;
    while (level > 1) : (level -= 1) {
        if (tables.skill_level.getByIdAndLevel(skill_id, level) != null) return level;
    }
    return 1;
}

pub fn packHeroItemInfo(
    arena: Allocator,
    hero_uuid: logic.Uuid,
    hero: PlayerStore.Hero.Item,
) Allocator.Error!pb.HeroItemInfo {
    var system_skill_levels: std.ArrayList(u32) = try .initCapacity(arena, PlayerStore.Hero.SystemSkillLevel.count);

    for (hero.system_skill_levels) |level|
        system_skill_levels.appendAssumeCapacity(@intFromEnum(level));

    const info: pb.HeroItemInfo = .{
        .guid = hero_uuid.toInt(),
        .hero_lv = hero.lv.toInt(),
        .hero_exp = hero.exp,
        .hero_rank = hero.rank.toInt(),
        .system_skill_levels = system_skill_levels,
        .wguid = hero.soul_essence_id,
        .pet_id = hero.pet_id,
        .conf_id = hero_uuid.config_id,
        .type = PlayerStore.Hero.Type.byHeroId(@enumFromInt(hero_uuid.config_id)).toHeroType(),

        .hero_star = 0,
        .oguid = .empty,
        .waguid = null,
        .favorability_exp = 0,
        .favorability_lv = 1,
        .trail = false,
        .store_favor_rewards = .empty,
        .rune_ids = .empty,
        .trial_pet = null,
        .hero_rank_reward = null,
        .furnitures = .empty,
        .fight_favorability_exp = 0,
        .dorm_id = null,
        .daily_gift_num = null,
    };
    if (@import("proto").is_jp) {
        var jp_info = info;
        jp_info.hero_grade = hero.grade.toInt();
        jp_info.hero_skin = hero_uuid.config_id;
        if (jp_info.oguid.items.len == 0) {
            jp_info.oguid = try .initCapacity(arena, 5);
            jp_info.oguid.appendSliceAssumeCapacity(&.{ 0, 0, 0, 0, 0 });
        }
        return jp_info;
    }
    return info;
}

pub fn packEquippedHeroItemInfo(arena: Allocator, player: *const PlayerStore, hero_uuid: logic.Uuid, hero: PlayerStore.Hero.Item) Allocator.Error!pb.HeroItemInfo {
    var info = try packHeroItemInfo(arena, hero_uuid, hero);
    if (proto.is_jp) {
        if (std.enums.fromInt(PlayerStore.Hero.ID, hero_uuid.config_id)) |id| info.hero_skin = player.hero.skinOf(id);
        const favor = player.world_progress.heroFavor(hero_uuid);
        info.favorability_lv = favor.level;
        info.favorability_exp = favor.exp;
        info.daily_gift_num = player.world_progress.heroGiftCount(hero_uuid.config_id, player.today);
        const pending = hero_bond.pending(&player.world_progress, hero_uuid.config_id, favor.level);
        for (0..@bitSizeOf(hero_bond.LevelMask)) |level| {
            if (pending >> @intCast(level) & 1 != 0) try info.store_favor_rewards.append(arena, @intCast(level));
        }
        const talents = @import("logic/jp_hero_talents.zig");
        if (talents.get(hero_uuid.config_id, hero.rank.toInt())) |rank| {
            var buffer: [talents.slot_count]u32 = undefined;
            const selected = talents.selectRunes(rank, player.world_progress.heroRuneMask(hero_uuid.config_id, hero.rank.toInt()), &buffer);
            info.rune_ids = try .initCapacity(arena, selected.len);
            info.rune_ids.appendSliceAssumeCapacity(selected);
        }
    }
    info.oguid = try .initCapacity(arena, 5);
    info.oguid.appendSliceAssumeCapacity(&player.gear.equipped(hero_uuid.toInt()));
    return info;
}

pub fn packBasicInfo(arena: Allocator, player: *const PlayerStore, account: []const u8) Allocator.Error!pb.PlayerBasicInfo {
    const basic_info = &player.basic_info;
    const gold = player.world_progress.goldBalance(@intCast(basic_info.gold.toInt()));
    var info: pb.PlayerBasicInfo = .{
        .id = player.id.toInt(),
        .zone_id = 1,
        .name = basic_info.name.view(),
        .sex = basic_info.sex.toPlayerSexType(),
        .lv = basic_info.level.toInt(),
        .sign = basic_info.sign.view(),
        .gold = @intCast(@min(gold, std.math.maxInt(i32))),
        .diamond = @intCast(@min(diamondBalance(player), std.math.maxInt(i32))),
        .birth = 1,
        .offlinetm = 0,
        .onlinetm = 0,
        .is_busy = false,
        .wardrobe = .{
            .sex = basic_info.sex.toPlayerSexType(),
            .height = 90,
            .complexion = defaultComplexion(basic_info.sex),
        },
        .account = account,
        .regtm = 0,
        .exp = 0,
        .home_lv = 1,
        .info = .{},
        .detail_info = .{},
        .lend_info = .{ .can_lend_num = 0, .last_lend_time = 0 },
        .language = 1,
        .lock_system = .empty,
        .preffix_title = 0,
        .suffix_title = 0,
        .little_avatar = "",
        .last_change_name_time = 0,
        .birthday = .{ .month = 2, .day = 21 },
        .world_time = 0,
        .stand_plates = .{},
        .hero_gift_info = .{},
        .is_created = true,
        .scene_showcase = .empty,
        .skip_guide = 1,
        .apparel_info = .{},
        .show_case = 0,
        .show_case_id = 0,
        .team_id = 0,
        .map_id = 0,
        .nest_star = 0,
        .nest_guide_finish = 1,
    };
    if (proto.is_jp) info.clothes_info = try packWornClothes(arena, player);
    return info;
}

fn defaultComplexion(sex: PlayerStore.BasicInfo.Sex) u32 {
    return switch (sex) {
        .male => 7001,
        .female => 8001,
    };
}

pub fn packWornClothes(arena: Allocator, player: *const PlayerStore) Allocator.Error!?pb.ClothesInfo {
    if (!proto.is_jp or player.wardrobe.clothes.len == 0) return null;
    var reader = std.Io.Reader.fixed(player.wardrobe.clothes);
    return proto.decode(pb.ClothesInfo, arena, &reader) catch |err| switch (err) {
        error.OutOfMemory => |e| e,
        else => null,
    };
}

pub fn packOwnedClothes(arena: Allocator) Allocator.Error!pb.SCClothesInfo {
    var result: pb.SCClothesInfo = .{ .unlock_clothes = .empty };
    for (tables.clothing_item.list) |piece| try result.unlock_clothes.append(arena, piece.id);
    return result;
}

pub fn packOwnedHeroSkins(arena: Allocator, player: *const PlayerStore) Allocator.Error!pb.SCHeroSkinMessageSync {
    var result: pb.SCHeroSkinMessageSync = .{ .hero_skin_info = .empty };
    var heroes = @constCast(&player.hero.item_map).iterator();
    while (heroes.next()) |entry| {
        const hero: u32 = @intFromEnum(entry.key);
        var ids: std.ArrayList(u32) = .empty;
        for (tables.hero_clothing.list) |row| {
            if (row.hero == hero and row.id != hero) try ids.append(arena, row.id);
        }
        if (ids.items.len != 0) try result.hero_skin_info.append(arena, .{ .hero_id = hero, .skin_id = ids });
    }
    return result;
}

pub fn packGear(arena: Allocator, guid: u32, item: PlayerStore.Gear.Item) Allocator.Error!pb.Ornament {
    const config = tables.accessory.getById(item.config_id).?;
    var result: pb.Ornament = .{
        .guid = guid,
        .id = item.config_id,
        .lv = item.level,
        .wear_hero = item.hero_id,
        .lock = item.locked != 0,
        .group = item.main_group,
        .infos = try .initCapacity(arena, 4),
        .affixes = .empty,
        .decomposes = .empty,
        .del = false,
        .score = 0,
    };
    if (proto.is_jp) {
        result.grade = item.grade;
        result.quality = item.quality;
        result.ele_group = config.element_group;
    }
    for (item.sub_keys, item.sub_values, 0..) |key, value, index| {
        if (key == 0) continue;
        const sub = tables.accessory.getSubAt(config.sub_group, key, @intCast(index + 1)) orelse continue;
        result.infos.appendAssumeCapacity(.{ .type = sub.kind, .key = @intCast(key), .val = value, .sort = @intCast(index + 1) });
    }
    return result;
}

pub fn packOwnedSoulEssences(arena: Allocator, player: *const PlayerStore) Allocator.Error!std.ArrayList(pb.SoulEssence) {
    const items = &player.soul_essence.item_map;
    var result: std.ArrayList(pb.SoulEssence) = try .initCapacity(arena, items.count());
    for (items.keys(), items.values()) |guid, soul| result.appendAssumeCapacity(.{
        .guid = guid,
        .id = tables.soulessence.configId(guid),
        .lv = soul.lv,
        .wear_hero = soul.hero_id,
        .advance = @intFromEnum(soul.stars),
        .exp = soul.exp,
        .lock = true,
        .rank = @intFromEnum(soul.rank),
    });
    return result;
}

pub fn packGearBag(arena: Allocator, player: *const PlayerStore) Allocator.Error!std.ArrayList(pb.Ornament) {
    var result: std.ArrayList(pb.Ornament) = try .initCapacity(arena, player.gear.item_map.count());
    for (player.gear.item_map.keys(), player.gear.item_map.values()) |guid, item| result.appendAssumeCapacity(try packGear(arena, guid, item));
    return result;
}

pub fn packGearAttrModule(arena: Allocator, player: *const PlayerStore, hero_guid: u64) Allocator.Error!pb.HeroAttrModuleInfo {
    var attrs: logic.big_world.Attributes = .init(.{});
    player.gear.appendAttributes(hero_guid, &attrs);
    var values: std.ArrayList(pb.FightAttrOne) = try .initCapacity(arena, logic.big_world.Attributes.len);
    packFightAttrs(&attrs, &values);
    var sub: std.ArrayList(pb.HeroAttrSubModuleInfo) = try .initCapacity(arena, 1);
    var skills: std.ArrayList(pb.UnitSkillInfo) = try .initCapacity(arena, tables.accessory.set_bonuses.len + if (proto.is_jp) tables.accessory.star_entries.len else 0);
    for (tables.accessory.set_bonuses) |bonus| if (player.gear.setPieces(hero_guid, bonus.set_id) >= bonus.pieces) {
        skills.appendAssumeCapacity(.{ .skill_id = bonus.skill, .skill_lv = 1, .skill_slot = 0, .type = 0 });
    };
    const set_skill_count = skills.items.len;
    if (proto.is_jp) for (player.gear.item_map.values()) |item| {
        if (item.hero_id != hero_guid) continue;
        const config = tables.accessory.getById(item.config_id) orelse continue;
        for (tables.accessory.star_entries) |entry| {
            if (entry.group != config.skill_group or entry.skill == 0 or !tables.accessory.starEntryActive(entry, item.grade)) continue;
            for (skills.items[set_skill_count..]) |*skill| {
                if (skill.skill_id != entry.skill) continue;
                skill.skill_lv = skill.skill_lv.? + entry.level;
                break;
            } else {
                skills.appendAssumeCapacity(.{ .skill_id = entry.skill, .skill_lv = entry.level, .skill_slot = 0, .type = 0 });
            }
        }
    };
    sub.appendAssumeCapacity(.{ .sub_module_id = 0, .attrs = .{ .attrs = values }, .skills = if (@import("proto").is_jp) .{ .skills = skills } else skills });
    return .{ .module_type = @intFromEnum(pb.HeroAttrModuleType.HAMT_ORNAMENT), .sub_modules = sub };
}

pub fn packHeroGradeAttrModule(arena: Allocator, hero_id: PlayerStore.Hero.ID, grade: PlayerStore.Hero.Grade) Allocator.Error!pb.HeroAttrModuleInfo {
    var attrs: logic.big_world.Attributes = .init(.{});
    logic.big_world.appendHeroGradeAttributes(hero_id, grade, &attrs);
    var values: std.ArrayList(pb.FightAttrOne) = try .initCapacity(arena, attrs.count());
    packFightAttrs(&attrs, &values);
    var sub_modules: std.ArrayList(pb.HeroAttrSubModuleInfo) = try .initCapacity(arena, 1);
    sub_modules.appendAssumeCapacity(.{ .sub_module_id = 0, .attrs = .{ .attrs = values } });
    return .{ .module_type = @intFromEnum(pb.HeroAttrModuleType.HeroAttrModuleType_HamtHeroGrade), .sub_modules = sub_modules };
}

const endgame_rewards = @import("logic/jp_endgame_rewards.zig");
const endgame_currency_ids = [_]u32{ endgame_rewards.diamond_id, endgame_rewards.abyss_coin_id };

fn diamondBalance(player: *const PlayerStore) u64 {
    return @as(u64, @intCast(player.basic_info.diamond.toInt())) +
        player.world_progress.itemCount(PlayerStore.WorldProgress.gold_type, endgame_rewards.diamond_id);
}

pub fn packInventory(arena: Allocator, player: *const PlayerStore) Allocator.Error!pb.BagInfo {
    var items: std.ArrayList(pb.CommonItem) = .empty;
    for (player.world_progress.entries.keys(), player.world_progress.entries.values()) |key, entry| {
        const item = PlayerStore.WorldProgress.inventoryItem(key, entry) orelse continue;
        if (item.item_type == PlayerStore.WorldProgress.profile_dress_type) continue;
        if (comptime proto.is_jp) {
            if (item.item_type == PlayerStore.WorldProgress.gold_type and item.item_id == PlayerStore.WorldProgress.gold_id) continue;
            if (item.item_type == PlayerStore.WorldProgress.gold_type and
                std.mem.indexOfScalar(u32, &endgame_currency_ids, item.item_id) != null) continue;
            if (item.item_type == gacha_ticket_type and tables.gacha.isTicket(item.item_id)) continue;
            if (item.item_type == hero_bond.gift_type and hero_bond.gift(item.item_id) != null) continue;
        }
        try items.append(arena, packInventoryItem(item));
    }
    for (tables.gacha.list, 0..) |banner, index| {
        for (tables.gacha.list[0..index]) |earlier| {
            if (earlier.ticket == banner.ticket) break;
        } else try items.append(arena, packInventoryItem(.{
            .item_type = gacha_ticket_type,
            .item_id = banner.ticket,
            .count = tables.gacha.ticket_count,
        }));
    }
    if (comptime proto.is_jp) for (hero_bond.gifts) |gift| {
        try items.append(arena, packInventoryItem(.{ .item_type = hero_bond.gift_type, .item_id = gift.id, .count = hero_bond.gift_stock }));
    };
    return .{ .items = items };
}

const gacha_ticket_type: u32 = 3;
const hero_bond = @import("logic/jp_hero_bond.zig");

pub fn packInventoryItem(item: PlayerStore.WorldProgress.Reward) pb.CommonItem {
    return .{
        .itemtype = item.item_type,
        .itemid = item.item_id,
        .itemnum = item.count,
        .guid = (@as(u64, item.item_type) << 32) | item.item_id,
    };
}

pub fn packGoldInfo(arena: Allocator, gold: u64) Allocator.Error!pb.PlayerAttrInfo {
    var attrs: std.ArrayList(pb.AttrInfo) = try .initCapacity(arena, 1);
    attrs.appendAssumeCapacity(.{ .attr_id = PlayerStore.WorldProgress.gold_id, .attr_val = gold });
    return .{ .attrs = attrs };
}

pub fn packPlayerWallet(arena: Allocator, player: *const PlayerStore) Allocator.Error!pb.PlayerAttrInfo {
    const progress = &player.world_progress;
    const gold = progress.goldBalance(@intCast(player.basic_info.gold.toInt()));
    var info = try packGoldInfo(arena, gold);
    const diamond = diamondBalance(player);
    if (diamond > 0) try info.attrs.append(arena, .{ .attr_id = endgame_rewards.diamond_id, .attr_val = diamond });
    const coins = progress.itemCount(PlayerStore.WorldProgress.gold_type, endgame_rewards.abyss_coin_id);
    if (coins > 0) try info.attrs.append(arena, .{ .attr_id = endgame_rewards.abyss_coin_id, .attr_val = coins });
    return info;
}

const PlayerStore = logic.PlayerStore;
const Allocator = std.mem.Allocator;

const logic = @import("logic.zig");
const tables = @import("tables.zig");

const proto = @import("proto");
const pb = proto.pb;
const std = @import("std");
