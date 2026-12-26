const std = @import("std");
const proto = @import("proto");
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const store = @import("../store.zig");
const encoding = @import("../encoding.zig");
const grading = @import("../logic/jp_hero_grading.zig");
const Transaction = @import("../messaging.zig").Transaction;
const Progress = logic.PlayerStore.WorldProgress;
const HeroId = logic.PlayerStore.Hero.ID;
const PlayerStore = logic.PlayerStore;
const pb = proto.pb;

pub fn gradeUp(txn: Transaction(.CSProtoGradeUpHero)) !void {
    const player = txn.any.player_store;
    const guid = txn.request.u64 orelse return txn.respondError(.ReqParamsError);
    const hero_id = ownedHero(player, guid) orelse return txn.respondError(.HeroNotExist);
    const uuid = logic.Uuid.fromInt(guid);
    const hero = player.hero.item_map.getPtr(hero_id).?;
    if (hero.grade == .six) return txn.respondError(.HeroGradeMax);
    const upgrade = grading.next(hero_id, hero.grade) orelse return txn.respondError(.HeroGradeConfigInvalid);
    if (player.world_progress.itemCount(upgrade.cost.item_type, upgrade.cost.item_id) < upgrade.cost.count)
        return txn.respondError(.ItemNotEnough);

    var candidate = try player.world_progress.clone(txn.any.gpa);
    defer candidate.deinit(txn.any.gpa);
    const remaining = candidate.applyHeroGrade(txn.any.gpa, uuid.config_id, upgrade.grade, upgrade.cost, upgrade.rewards) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InsufficientMaterial => return txn.respondError(.ItemNotEnough),
        error.InvalidGrade, error.InvalidReward => return txn.respondError(.HeroGradeConfigInvalid),
    };

    const arena = txn.any.arena;
    var drops: std.ArrayList(pb.CommonItem) = try .initCapacity(arena, upgrade.rewards.len);
    for (upgrade.rewards) |reward| {
        if (player.world_progress.itemCount(reward.item_type, reward.item_id) != 0) continue;
        drops.appendAssumeCapacity(.{ .itemtype = reward.item_type, .itemid = reward.item_id, .itemnum = reward.count, .first_get = true });
    }
    const dress_ids: std.ArrayList(u32) = if (drops.items.len != 0) try grading.profileDressIds(arena, &candidate) else .empty;

    var updated = hero.*;
    updated.grade = upgrade.grade;
    var heroes: std.ArrayList(pb.HeroItemInfo) = try .initCapacity(arena, 1);
    const displayed = try @import("jp_endgame_loadout.zig").heroForClient(txn.any, hero_id, updated);
    heroes.appendAssumeCapacity(try encoding.packEquippedHeroItemInfo(arena, player, uuid, displayed));
    var material = upgrade.cost;
    material.count = remaining;
    var changed_materials: std.ArrayList(pb.CommonItem) = try .initCapacity(arena, 1);
    changed_materials.appendAssumeCapacity(encoding.packInventoryItem(material));

    var modules: std.ArrayList(pb.HeroAttrModuleInfo) = try .initCapacity(arena, 1);
    modules.appendAssumeCapacity(try encoding.packHeroGradeAttrModule(arena, hero_id, updated.grade));
    var attributes: std.ArrayList(pb.HeroAttrInfo) = try .initCapacity(arena, 1);
    attributes.appendAssumeCapacity(.{
        .hero_guid = guid,
        .hero_conf_id = uuid.config_id,
        .type = @intFromEnum(pb.FightObjType.FO_Hero),
        .modules = modules,
    });
    const received = txn.any.services.jp_hero_elements.getPtr(hero_id);
    const effect_sync = if (received.*) |snapshot|
        try elementSync(arena, guid, hero_id, snapshot.grade, updated.grade, false)
    else
        null;

    store.player.saveWorldProgressValue(txn.any.io, player.id, &candidate) catch |err| {
        std.log.scoped(.jp_hero_grading).err("cannot save hero grade: {t}", .{err});
        return txn.respondError(.ReqParamsError);
    };
    std.mem.swap(Progress, &player.world_progress, &candidate);
    hero.* = updated;

    try txn.any.send(.CSProtoSyncPlayerData, .{ .heros_info = .{ .heros = heroes }, .sbag_infos = .{ .items = changed_materials } });
    try txn.any.send(.CSProtoHeroAttrInfoSync, .{ .heros = attributes });
    if (effect_sync) |sync| try txn.any.send(.CSProtoElementSync, sync);
    if (received.*) |*snapshot| snapshot.grade = updated.grade;
    try @import("jp_pet_stats.zig").sync(txn.any);
    if (dress_ids.items.len != 0) try txn.any.send(.CSProtoPlayerCardDressInfo, .{ .id = dress_ids });
    try txn.respond(.{ .rewards = drops });
}

pub fn requestHeroElement(txn: Transaction(.CSProtoRequestHeroElement)) !void {
    try txn.respond(.{});
    const guids = txn.request.u64s.items;
    if (guids.len == 0 or guids.len > @typeInfo(HeroId).@"enum".fields.len) return;
    const player = txn.any.player_store;

    var requested: std.EnumSet(HeroId) = .initEmpty();
    for (guids) |guid| requested.insert(ownedHero(player, guid) orelse return);

    var ids = requested.iterator();
    while (ids.next()) |id| {
        const grade = player.hero.item_map.get(id).?.grade;
        const current = txn.any.services.jp_hero_elements.getPtr(id);
        if (current.*) |snapshot| {
            if (snapshot.request_sequence == txn.any.seq_no) continue;
        }
        const guid = logic.Uuid.hero(player.id, id).toInt();
        const previous = if (current.*) |snapshot| snapshot.grade else null;
        if (try elementSync(txn.any.arena, guid, id, previous, grade, true)) |sync|
            try txn.any.send(.CSProtoElementSync, sync);
        current.* = .{ .request_sequence = txn.any.seq_no, .grade = grade };
    }
}

fn ownedHero(player: *const PlayerStore, guid: u64) ?HeroId {
    const uuid = logic.Uuid.fromInt(guid);
    const id = std.enums.fromInt(HeroId, uuid.config_id) orelse return null;
    if (logic.Uuid.hero(player.id, id).toInt() != guid) return null;
    const inactive_avatar: u32 = switch (player.basic_info.sex) {
        .female => tables.game.avatar_hero_id_male,
        .male => tables.game.avatar_hero_id_female,
    };
    if (uuid.config_id == inactive_avatar or !player.hero.item_map.contains(id)) return null;
    return id;
}

const elementSync = @import("../logic/jp_hero_elements.zig").elementSync;
