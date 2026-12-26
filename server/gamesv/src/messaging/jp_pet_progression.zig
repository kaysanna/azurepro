const std = @import("std");
const pb = @import("proto").pb;
const messaging = @import("../messaging.zig");
const logic = @import("../logic.zig");
const encoding = @import("../encoding.zig");
const store = @import("../store.zig");
const Progress = logic.PlayerStore.WorldProgress;
const favor = @import("../logic/jp_pet_favor.zig");
const potential = @import("../logic/jp_pet_potential.zig");
const loadout = @import("jp_endgame_loadout.zig");

pub fn kiboStarLinkSoulUpdate(txn: messaging.Transaction(.CSProtoKiboStarLinkSoulUpdate)) !void {
    const guid = txn.request.u64 orelse return txn.respondError(.ReqParamsError);
    const pet_id: logic.PlayerStore.Pet.ID = @bitCast(guid);
    const player = txn.any.player_store;
    const pet = player.pet.available(pet_id) orelse return txn.respondError(.PetNotExist);
    const arena = txn.any.arena;
    const gpa = txn.any.gpa;

    var next = try player.world_progress.clone(gpa);
    defer next.deinit(gpa);
    const updated = next.applyPetStarSoul(gpa, guid, @intFromEnum(pet.lv), @intCast(player.basic_info.gold.toInt())) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InsufficientMaterial => return txn.respondError(.ItemNotEnough),
        error.UnsupportedPet, error.InvalidProgress, error.Maximum, error.PetLevelTooLow => return txn.respondError(.PetSoulLinkConfig),
    };

    const gold = try encoding.packGoldInfo(arena, updated.gold);
    var materials: std.ArrayList(pb.CommonItem) = try .initCapacity(arena, updated.materials.len);
    for (updated.materials) |material| {
        if (material.item_id == 0) continue;
        materials.appendAssumeCapacity(encoding.packInventoryItem(material));
    }
    var pets: std.ArrayList(pb.PetbaseInfo) = try .initCapacity(arena, 1);
    const displayed = try loadout.petForClient(txn.any, pet_id, pet);
    pets.appendAssumeCapacity(try encoding.packOwnedPetInfo(arena, pet_id, displayed, player.pet.getPetRouletteIndex(pet_id), &next));

    store.player.saveWorldProgressValue(txn.any.io, player.id, &next) catch |err| {
        std.log.scoped(.jp_pet_progression).err("cannot save Star Soul progression: {t}", .{err});
        return txn.respondError(.DB);
    };
    std.mem.swap(Progress, &player.world_progress, &next);

    try txn.any.send(.CSProtoSyncPlayerData, .{
        .attr_infos = gold,
        .sbag_infos = if (materials.items.len != 0) .{ .items = materials } else null,
    });
    try txn.any.send(.CSProtoPetInfoSync, .{ .pet_infos = .{ .pets = pets } });
    try @import("jp_pet_stats.zig").sync(txn.any);
    try txn.respond(.{});
}

pub fn petCaress(txn: messaging.Transaction(.CSProtoPetCaress)) !void {
    const guid = txn.request.u64 orelse return txn.respondError(.ReqParamsError);
    const player = txn.any.player_store;
    if (player.world.attrs.active_kind != .home) return txn.respondError(.ReqParamsError);
    const pet_id: logic.PlayerStore.Pet.ID = @bitCast(guid);
    const pet = player.pet.available(pet_id) orelse return txn.respondError(.PetNotExist);
    const now = std.math.cast(u32, txn.any.time.toSeconds()) orelse return txn.respondError(.ReqParamsError);
    const previous = player.world_progress.petFavor(guid);
    const next = previous.grantCaress(now) catch return txn.respondError(.PetFavorDailyValLimit);
    if (!try saveFavor(txn.any, pet_id, pet, next)) return txn.respondError(.DB);
    if (next.level != previous.level) try @import("jp_pet_catalog.zig").sync(txn.any);
    try @import("jp_pet_stats.zig").sync(txn.any);
    try txn.respond(.{ .pet_guid = guid, .favor_exp_add = favor.caressGain(), .favor_lv_add = next.level - previous.level });
}

pub fn petCaressCount(txn: messaging.Transaction(.CSProtoPetCaressCount)) !void {
    const guid = txn.request.u64 orelse return txn.respondError(.ReqParamsError);
    const player = txn.any.player_store;
    if (player.world.attrs.active_kind != .home) return txn.respondError(.ReqParamsError);
    const pet_id: logic.PlayerStore.Pet.ID = @bitCast(guid);
    const pet = player.pet.available(pet_id) orelse return txn.respondError(.PetNotExist);
    const now = std.math.cast(u32, txn.any.time.toSeconds()) orelse return txn.respondError(.ReqParamsError);
    const previous = player.world_progress.petFavor(guid);
    const next = previous.recordCaress(now);
    if (!std.meta.eql(previous, next) and !try saveFavor(txn.any, pet_id, pet, next)) return txn.respondError(.DB);
    try txn.respond(.{});
}

pub fn useGeneFruitReq(txn: messaging.Transaction(.CSProtoUseGeneFruitReq)) !void {
    const guid = txn.request.pet_id orelse return txn.respondError(.ReqParamsError);
    const item_id = txn.request.item_id orelse return txn.respondError(.ReqParamsError);
    const player = txn.any.player_store;
    const id: logic.PlayerStore.Pet.ID = @bitCast(guid);
    const pet = player.pet.available(id) orelse return txn.respondError(.PetNotExist);
    if (txn.any.services.battle.hatred != .reset_acknowledged) return txn.respondError(.ReqParamsError);
    var candidate = try player.world_progress.clone(txn.any.gpa);
    defer candidate.deinit(txn.any.gpa);
    const slot = @import("../logic/jp_pet_genes.zig").slotFromPos(txn.request.slot_pos orelse 0) orelse
        return txn.respondError(.PetGeneAddFail);
    const remaining = candidate.applyGeneFruit(txn.any.gpa, guid, item_id, slot) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidProgress, error.InvalidGeneSlot => return txn.respondError(.PetGeneAddFail),
        error.InvalidFruit => return txn.respondError(.GeneConfIsNull),
        error.InsufficientMaterial => return txn.respondError(.ItemNotEnough),
    };
    if (!try saveFruit(txn.any, id, pet, &candidate, &.{remaining})) return txn.respondError(.DB);
    try txn.respond(.{});
}

pub fn lvUpComprehension(txn: messaging.Transaction(.CSProtoLvUpComprehension)) !void {
    const guid = txn.request.pet_id orelse return txn.respondError(.ReqParamsError);
    const player = txn.any.player_store;
    const id: logic.PlayerStore.Pet.ID = @bitCast(guid);
    const pet = player.pet.available(id) orelse return txn.respondError(.PetNotExist);
    if (txn.any.services.battle.hatred != .reset_acknowledged) return txn.respondError(.ReqParamsError);
    const items = txn.request.items.items;
    if (items.len == 0 or items.len > potential.definitions.len) return txn.respondError(.PetComprehensionItemSizeInvilid);

    var seen = std.StaticBitSet(potential.definitions.len).initEmpty();
    var remaining: [potential.definitions.len]Progress.Reward = undefined;
    var total: u16 = 0;
    var candidate = try player.world_progress.clone(txn.any.gpa);
    defer candidate.deinit(txn.any.gpa);
    for (items, remaining[0..items.len]) |item, *slot| {
        const item_id = item.item_id orelse return txn.respondError(.ReqParamsError);
        const count = item.item_num orelse return txn.respondError(.ReqParamsError);
        const fruit = potential.byFruit(item_id) orelse return txn.respondError(.PetComprehensionItemInvilid);
        const index = fruit.talent_id - 1;
        if (seen.isSet(index) or count == 0) return txn.respondError(.PetComprehensionItemSizeInvilid);
        seen.set(index);
        slot.* = candidate.applyPotentialFruit(txn.any.gpa, guid, item_id, count) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidProgress => return txn.respondError(.PetComprehensionNotExist),
            error.InvalidFruit => return txn.respondError(.PetComprehensionItemInvilid),
            error.InvalidPotential => return txn.respondError(.PetTalentUpgradeExpOverflow),
            error.InsufficientMaterial => return txn.respondError(.ItemNotEnough),
        };
        total += @intCast(count);
    }
    const now = std.math.cast(u32, txn.any.time.toSeconds()) orelse return txn.respondError(.ReqParamsError);
    if (candidate.petFavor(guid).grantPotentialFruit(now, total)) |bond| {
        candidate.setPetFavor(txn.any.gpa, guid, bond) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidProgress => return txn.respondError(.DB),
        };
    }
    if (!try saveFruit(txn.any, id, pet, &candidate, remaining[0..items.len])) return txn.respondError(.DB);
    try @import("jp_pet_catalog.zig").sync(txn.any);
    try txn.respond(.{});
}

fn saveFruit(txn: *messaging.AnyTransaction, id: logic.PlayerStore.Pet.ID, pet: logic.PlayerStore.Pet.Item, candidate: *Progress, remaining: []const Progress.Reward) !bool {
    const player = txn.player_store;
    var items: std.ArrayList(pb.CommonItem) = try .initCapacity(txn.arena, remaining.len);
    for (remaining) |item| items.appendAssumeCapacity(encoding.packInventoryItem(item));
    var pets: std.ArrayList(pb.PetbaseInfo) = try .initCapacity(txn.arena, 1);
    const displayed = try loadout.petForClient(txn, id, pet);
    pets.appendAssumeCapacity(try encoding.packOwnedPetInfo(txn.arena, id, displayed, player.pet.getPetRouletteIndex(id), candidate));
    store.player.saveWorldProgressValue(txn.io, player.id, candidate) catch |err| {
        std.log.scoped(.jp_pet_progression).err("cannot save pet fruit: {t}", .{err});
        return false;
    };
    std.mem.swap(Progress, &player.world_progress, candidate);
    try txn.send(.CSProtoSyncPlayerData, .{ .sbag_infos = .{ .items = items } });
    try txn.send(.CSProtoPetInfoSync, .{ .pet_infos = .{ .pets = pets } });
    try @import("jp_pet_stats.zig").sync(txn);
    return true;
}

fn saveFavor(txn: *messaging.AnyTransaction, id: logic.PlayerStore.Pet.ID, pet: logic.PlayerStore.Pet.Item, favor_state: favor.State) !bool {
    const player = txn.player_store;
    var candidate = try player.world_progress.clone(txn.gpa);
    defer candidate.deinit(txn.gpa);
    candidate.setPetFavor(txn.gpa, @bitCast(id), favor_state) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidProgress => return false,
    };
    var pets: std.ArrayList(pb.PetbaseInfo) = try .initCapacity(txn.arena, 1);
    const displayed = try loadout.petForClient(txn, id, pet);
    pets.appendAssumeCapacity(try encoding.packOwnedPetInfo(txn.arena, id, displayed, player.pet.getPetRouletteIndex(id), &candidate));
    store.player.saveWorldProgressValue(txn.io, player.id, &candidate) catch |err| {
        std.log.scoped(.jp_pet_progression).err("cannot save pet favor: {t}", .{err});
        return false;
    };
    std.mem.swap(Progress, &player.world_progress, &candidate);
    try txn.send(.CSProtoPetInfoSync, .{ .pet_infos = .{ .pets = pets } });
    return true;
}
