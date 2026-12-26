const std = @import("std");
const pb = @import("proto").pb;
const logic = @import("../logic.zig");
const encoding = @import("../encoding.zig");
const loadout = @import("../logic/jp_endgame_loadout.zig");
const AnyTransaction = @import("../messaging.zig").AnyTransaction;
const PlayerStore = logic.PlayerStore;

pub fn isActive(services: *const logic.Services) bool {
    const run = services.jp_campaign.run orelse return false;
    return @import("../logic/jp_endgame.zig").isEndgame(run.entry);
}

pub fn activeSnapshot(txn: *const AnyTransaction) !?PlayerStore {
    if (!isActive(txn.services)) return null;
    const run = txn.services.jp_campaign.run orelse return null;
    const party = run.endgame_party orelse return null;
    return try loadout.snapshot(txn.arena, txn.player_store, party, run.endgame_control, run.endgame_pets);
}

pub fn heroForClient(txn: *const AnyTransaction, id: PlayerStore.Hero.ID, hero: PlayerStore.Hero.Item) !PlayerStore.Hero.Item {
    const view = try activeSnapshot(txn) orelse return hero;
    var displayed = hero;
    displayed.pet_id = view.hero.item_map.get(id).?.pet_id;
    return displayed;
}

pub fn petForClient(txn: *const AnyTransaction, id: PlayerStore.Pet.ID, pet: PlayerStore.Pet.Item) !PlayerStore.Pet.Item {
    const view = try activeSnapshot(txn) orelse return pet;
    var displayed = pet;
    displayed.hero_ref = view.pet.item_map.get(id).?.hero_ref;
    return displayed;
}

pub fn syncBindings(txn: *AnyTransaction, before: *const PlayerStore, after: *const PlayerStore) !void {
    var heroes: std.ArrayList(pb.HeroItemInfo) = .empty;
    var pets: std.ArrayList(pb.PetbaseInfo) = .empty;
    for (std.enums.values(PlayerStore.Hero.ID)) |id| {
        const hero = after.hero.item_map.get(id) orelse continue;
        const previous = before.hero.item_map.get(id) orelse continue;
        if (previous.pet_id == hero.pet_id) continue;
        try heroes.append(txn.arena, .{ .guid = logic.Uuid.hero(after.id, id).toInt(), .pet_id = hero.pet_id });
    }
    for (after.pet.item_map.keys(), after.pet.item_map.values()) |id, pet| {
        const previous = before.pet.item_map.get(id) orelse continue;
        if (previous.hero_ref == pet.hero_ref) continue;
        if (after.pet.available(id) == null) continue;
        try pets.append(txn.arena, try encoding.packOwnedPetInfo(
            txn.arena,
            id,
            pet,
            after.pet.getPetRouletteIndex(id),
            &after.world_progress,
        ));
    }
    if (heroes.items.len != 0) try txn.send(.CSProtoSyncPlayerData, .{ .heros_info = .{ .heros = heroes } });
    if (pets.items.len != 0) try txn.send(.CSProtoPetInfoSync, .{ .pet_infos = .{ .pets = pets } });
}
