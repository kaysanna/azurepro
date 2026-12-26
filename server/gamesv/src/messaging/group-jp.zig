pub const switchWorldGroupControl = @import("group.zig").switchWorldGroupControl;

pub fn quickChangeGroupInfo(txn: Transaction(.CSProtoQuickChangeGroupInfo)) !void {
    if (@import("jp_endgame_loadout.zig").isActive(txn.any.services)) return txn.respondError(.AbyssInvalidTroop);
    if (txn.request.type != world_type) return txn.respondError(.GroupTypeNotExist);
    const index = formationIndex(txn.request.id) orelse return txn.respondError(.CurGroupIdInvilid);
    const infos = txn.request.infos.items;
    if (infos.len > Formation.HeroPos.count) return txn.respondError(.SetGroupSendHeroNumFail);

    const player = txn.any.player_store;
    const group = player.lineup.group_map.getPtr(.world).?;
    var heroes: Formation.Heros = @splat(.empty);
    var pet_guids: [Formation.HeroPos.count]?u64 = @splat(null);

    for (infos, 0..) |info, slot| {
        const raw_hero = info.hero_guid orelse 0;
        const pet = info.pet_guid orelse 0;
        if (raw_hero == 0) {
            if (pet != 0) return txn.respondError(.ParamError);
            continue;
        }
        const id = ownedHero(player, raw_hero) orelse return txn.respondError(.HeroNotExist);
        const position: Formation.HeroPos = .fromHeroId(id);
        if (std.mem.findScalar(Formation.HeroPos, heroes[0..slot], position) != null)
            return txn.respondError(.SetGroupSendSameHero);
        if (main_hero.isForm(@intFromEnum(position))) for (heroes[0..slot]) |other|
            if (main_hero.isForm(@intFromEnum(other))) return txn.respondError(.SetGroupSendSameHero);
        if (pet != 0) {
            if (player.pet.available(@bitCast(pet)) == null) return txn.respondError(.PetNotExist);
            if (std.mem.findScalar(?u64, pet_guids[0..slot], pet) != null)
                return txn.respondError(.PetInHero);
        }
        heroes[slot] = position;
        pet_guids[slot] = info.pet_guid;
    }

    const first = firstHero(heroes) orelse return txn.respondError(.SetGroupNotSendHero);
    const active = index == group.cur_formation;
    FormationPets.ensure(player);
    const old_pets = player.formation_pets.data;
    if (!active) {
        var next: FormationPets.Slots = @splat(0);
        for (heroes, pet_guids, &next) |pos, requested, *pet| {
            if (pos == .empty) continue;
            pet.* = requested orelse previous: {
                const old_slot = std.mem.findScalar(Formation.HeroPos, &group.formation_heros[index], pos) orelse break :previous 0;
                const guid = old_pets.pets[index][old_slot];
                if (std.mem.findScalar(?u64, &pet_guids, guid) != null) break :previous 0;
                break :previous guid;
            };
        }
        player.formation_pets.data.pets[index] = next;
    }
    const old_group = group.*;
    const old_control = group.formation_controls[index];
    const next_control = if (isUsableControl(player, heroes, old_control))
        old_control
    else if (firstLivingHero(player, heroes)) |living|
        living
    else if (!active)
        first
    else
        return txn.respondError(.GroupAllDead);

    group.formation_heros[index] = heroes;
    group.formation_controls[index] = next_control;
    if (!saveFormation(txn.any)) {
        group.* = old_group;
        player.formation_pets.data = old_pets;
        return txn.respondError(.GroupSysErr);
    }

    if (active) {
        try applyPets(txn.any, heroes, pet_guids);
        FormationPets.capture(player, index);
        if (!saveFormation(txn.any)) log.err("failed to save party Kibo", .{});
    }
    try sendGroups(txn.any, null);
    if (active) try syncFormation(txn.any);
    try txn.respond(.{});
}

pub fn switchWorldGroup(txn: Transaction(.CSProtoSwitchWorldGroup)) !void {
    if (@import("jp_endgame_loadout.zig").isActive(txn.any.services)) return txn.respondError(.AbyssInvalidTroop);
    if (txn.request.type != world_type) return txn.respondError(.GroupTypeNotExist);
    const index = formationIndex(txn.request.group_id) orelse return txn.respondError(.CurGroupIdInvilid);
    const player = txn.any.player_store;
    const group = player.lineup.group_map.getPtr(.world).?;
    const previous = group.cur_formation;
    if (index == previous) return txn.respond(.{});

    const heroes = group.formation_heros[index];
    if (firstHero(heroes) == null) return txn.respondError(.SetGroupNotSendHero);
    const old_control = group.formation_controls[index];
    if (!isUsableControl(player, heroes, old_control))
        group.formation_controls[index] = firstLivingHero(player, heroes) orelse
            return txn.respondError(.GroupAllDead);
    FormationPets.ensure(player);
    const old_pets = player.formation_pets.data;
    FormationPets.capture(player, previous);
    var next_pets: [Formation.HeroPos.count]?u64 = @splat(null);
    for (&next_pets, 0..) |*pet, slot| pet.* = FormationPets.slotPet(player, index, slot);
    group.cur_formation = index;
    if (!saveFormation(txn.any)) {
        group.cur_formation = previous;
        group.formation_controls[index] = old_control;
        player.formation_pets.data = old_pets;
        return txn.respondError(.GroupSysErr);
    }

    try applyPets(txn.any, heroes, next_pets);
    try sendGroups(txn.any, previous);
    try syncFormation(txn.any);
    try txn.respond(.{});
}

pub fn switchMainHeroForm(txn: Transaction(.CSProtoSwitchMainHeroForm)) !void {
    if (@import("jp_endgame_loadout.zig").isActive(txn.any.services)) return txn.respondError(.AbyssInvalidTroop);
    const player = txn.any.player_store;
    const id = ownedHero(player, txn.request.u64 orelse 0) orelse return txn.respondError(.HeroNotExist);
    if (!main_hero.owns(player, id)) return txn.respondError(.HeroNotExist);
    const group = player.lineup.group_map.getPtr(.world).?;
    const old_group = group.*;
    const index = group.cur_formation;
    FormationPets.ensure(player);
    const old_pets = player.formation_pets.data;
    FormationPets.capture(player, index);
    var pet_guids: [Formation.HeroPos.count]?u64 = @splat(null);
    for (&pet_guids, 0..) |*pet, slot| pet.* = FormationPets.slotPet(player, index, slot);
    main_hero.replace(group, player.basic_info.sex, id);
    const heroes = group.formation_heros[index];
    const changed = !std.mem.eql(Formation.HeroPos, &old_group.formation_heros[index], &heroes);
    if (changed and !isUsableControl(player, heroes, group.formation_controls[index]))
        group.formation_controls[index] = firstLivingHero(player, heroes) orelse {
            group.* = old_group;
            player.formation_pets.data = old_pets;
            return txn.respondError(.GroupAllDead);
        };
    if (!saveFormation(txn.any)) {
        group.* = old_group;
        player.formation_pets.data = old_pets;
        return txn.respondError(.GroupSysErr);
    }
    if (changed) try applyPets(txn.any, heroes, pet_guids);
    try sendMainHeroForms(txn.any, id);
    try sendGroups(txn.any, null);
    if (changed) try syncFormation(txn.any);
    try txn.respond(.{});
}

pub fn sendMainHeroForms(txn: *AnyTransaction, active: HeroId) !void {
    const player = txn.player_store;
    var guids: std.ArrayList(u64) = try .initCapacity(txn.arena, 2);
    for (main_hero.forms(player.basic_info.sex)) |raw| {
        const id: HeroId = @enumFromInt(raw);
        if (player.hero.item_map.contains(id)) guids.appendAssumeCapacity(logic.Uuid.hero(player.id, id).toInt());
    }
    try txn.send(.SCProtoMainHeroFormSync, .{ .form_guids = guids, .active_guid = logic.Uuid.hero(player.id, active).toInt() });
}

pub fn changeGroupName(txn: Transaction(.CSProtoChangeGroupName)) !void {
    if (txn.request.type != world_type) return txn.respondError(.GroupTypeNotExist);
    const index = formationIndex(txn.request.group_id) orelse return txn.respondError(.CurGroupIdInvilid);
    const name = txn.request.name orelse return txn.respondError(.ParamError);
    if (!std.unicode.utf8ValidateSlice(name) or std.mem.findAny(u8, name, "\x00\t\r\n,") != null)
        return txn.respondError(.ParamError);
    const new_name = Formation.Name.init(name) catch return txn.respondError(.ParamError);
    const group = txn.any.player_store.lineup.group_map.getPtr(.world).?;
    const old_name = group.formation_names[index];
    group.formation_names[index] = new_name;
    if (!saveFormation(txn.any)) {
        group.formation_names[index] = old_name;
        return txn.respondError(.GroupSysErr);
    }
    try sendGroups(txn.any, null);
    try txn.respond(.{});
}

fn formationIndex(raw: ?u32) ?u8 {
    const id = raw orelse return null;
    if (id == 0 or id > Formation.count) return null;
    return @intCast(id - 1);
}

fn ownedHero(player: *const PlayerStore, raw: u64) ?HeroId {
    const uuid = logic.Uuid.fromInt(raw);
    if (uuid.object_type.toFightObjType() != .FO_Hero or uuid.player_id != player.id.toInt()) return null;
    const id = std.enums.fromInt(HeroId, uuid.config_id) orelse return null;
    if (!player.hero.item_map.contains(id)) return null;
    return id;
}

fn firstHero(heroes: Formation.Heros) ?Formation.HeroPos {
    for (heroes) |pos| if (pos != .empty) return pos;
    return null;
}

fn firstLivingHero(player: *const PlayerStore, heroes: Formation.Heros) ?Formation.HeroPos {
    for (heroes) |pos| if (isLiving(player, pos)) return pos;
    return null;
}

fn isUsableControl(player: *const PlayerStore, heroes: Formation.Heros, control: Formation.HeroPos) bool {
    return std.mem.findScalar(Formation.HeroPos, &heroes, control) != null and isLiving(player, control);
}

fn isLiving(player: *const PlayerStore, pos: Formation.HeroPos) bool {
    const id = pos.toHeroId() orelse return false;
    const hero = player.hero.item_map.get(id) orelse return false;
    return hero.hp.toInt() != 0;
}

fn saveFormation(txn: *AnyTransaction) bool {
    store.player.saveParts(txn.io, txn.player_store, &.{ .formation, .formation_pets }) catch |err| {
        log.err("failed to save formation: {t}", .{err});
        return false;
    };
    return true;
}

fn sendGroups(txn: *AnyTransaction, previous: ?u8) !void {
    var managers: std.ArrayList(pb.GroupManager) = .empty;
    var manager_buf: [encoding.group_manager_capacity]pb.GroupManager = undefined;
    var group_buf: [manager_buf.len * Formation.count]pb.Group = undefined;
    var hero_buf: [group_buf.len * Formation.HeroPos.count]pb.GroupHeroPos = undefined;
    encoding.packGroupManagers(txn.player_store, &managers, &manager_buf, &group_buf, &hero_buf);
    for (managers.items) |*manager| {
        if (manager.type != world_type) continue;
        if (previous) |index| {
            manager.last_group = index + 1;
            manager.src = .GMS_SWITCH;
        }
    }
    try txn.send(.CSProtoSyncPlayerData, .{ .group_mgrs = managers });
}

fn syncFormation(txn: *AnyTransaction) !void {
    try txn.services.battle.syncFormation(txn.gpa, txn.player_store);
    try txn.send(
        .CSProtoObjBattleInfoSync,
        try encoding.packObjBattleInfoSync(txn.arena, &txn.services.battle, 0),
    );
}

fn applyPets(txn: *AnyTransaction, heroes: Formation.Heros, pet_guids: [Formation.HeroPos.count]?u64) !void {
    const player = txn.player_store;
    var changed_heroes: std.EnumSet(HeroId) = .initEmpty();
    var changed_pets: std.array_hash_map.Auto(u64, void) = .empty;
    try changed_pets.ensureTotalCapacity(txn.arena, Formation.HeroPos.count * 2);

    for (heroes, pet_guids) |pos, pet_or_null| {
        const hero_id = pos.toHeroId() orelse continue;
        const pet_guid = pet_or_null orelse continue;
        const hero = player.hero.item_map.getPtr(hero_id).?;
        if (hero.pet_id == pet_guid) continue;
        if (hero.pet_id != 0) {
            if (player.pet.availablePtr(@bitCast(hero.pet_id))) |old_pet| {
                old_pet.hero_ref = .none;
                changed_pets.putAssumeCapacity(hero.pet_id, {});
            }
        }
        hero.pet_id = 0;
        changed_heroes.insert(hero_id);
    }

    for (heroes, pet_guids) |pos, pet_or_null| {
        const hero_id = pos.toHeroId() orelse continue;
        const pet_guid = pet_or_null orelse continue;
        const hero = player.hero.item_map.getPtr(hero_id).?;
        if (pet_guid == 0 or hero.pet_id == pet_guid) continue;
        const pet = player.pet.availablePtr(@bitCast(pet_guid)).?;
        if (pet.hero_ref.toUuid()) |previous| {
            if (ownedHero(player, previous.toInt())) |old_id| {
                player.hero.item_map.getPtr(old_id).?.pet_id = 0;
                changed_heroes.insert(old_id);
            }
        }
        hero.pet_id = pet_guid;
        pet.hero_ref = @enumFromInt(logic.Uuid.hero(player.id, hero_id).toInt());
        changed_heroes.insert(hero_id);
        changed_pets.putAssumeCapacity(pet_guid, {});
    }
    if (changed_heroes.count() == 0) return;

    store.player.saveParts(txn.io, player, &.{ .heroes, .pets }) catch |err|
        log.err("failed to save formation pets: {t}", .{err});

    var hero_updates: std.ArrayList(pb.HeroItemInfo) = try .initCapacity(txn.arena, changed_heroes.count());
    var hero_iter = changed_heroes.iterator();
    while (hero_iter.next()) |id| hero_updates.appendAssumeCapacity(.{
        .guid = logic.Uuid.hero(player.id, id).toInt(),
        .pet_id = player.hero.item_map.get(id).?.pet_id,
    });
    var pet_updates: std.ArrayList(pb.PetbaseInfo) = try .initCapacity(txn.arena, changed_pets.count());
    for (changed_pets.keys()) |raw| {
        const id: PlayerStore.Pet.ID = @bitCast(raw);
        pet_updates.appendAssumeCapacity(try encoding.packOwnedPetInfo(
            txn.arena,
            id,
            player.pet.available(id).?,
            player.pet.getPetRouletteIndex(id),
            &player.world_progress,
        ));
    }
    try txn.send(.CSProtoSyncPlayerData, .{ .heros_info = .{ .heros = hero_updates } });
    try txn.send(.CSProtoPetInfoSync, .{ .pet_infos = .{ .pets = pet_updates } });
    try @import("jp_pet_stats.zig").sync(txn);
}

const world_type: u32 = @intFromEnum(pb.GroupManagerType.GMT_WORLD);
const HeroId = PlayerStore.Hero.ID;
const Formation = PlayerStore.Lineup.Formation;
const FormationPets = PlayerStore.FormationPets;
const PlayerStore = logic.PlayerStore;
const AnyTransaction = messaging.AnyTransaction;
const Transaction = messaging.Transaction;
const log = std.log.scoped(.formation);
const encoding = @import("../encoding.zig");
const logic = @import("../logic.zig");
const main_hero = @import("../logic/jp_main_hero.zig");
const messaging = @import("../messaging.zig");
const store = @import("../store.zig");
const pb = @import("proto").pb;
const std = @import("std");
