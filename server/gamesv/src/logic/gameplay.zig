pub fn onFirstEntrance(
    player_store: *PlayerStore,
    gpa: std.mem.Allocator,
) std.mem.Allocator.Error!void {
    for (tables.hero.list) |hero| if (hero.is_usable != 0) {
        player_store.hero.unlockById(hero.getId());
    };

    for (tables.soulessence.list) |soul_essence| {
        try player_store.soul_essence.item_map.put(
            gpa,
            soul_essence.id,
            .init,
        );
    }

    for (tables.pet.list, 0..) |pet, i| {
        if (tables.template_value.getById(pet.id) == null or !tables.pet.supportsFormation(pet.id)) continue;

        var pet_item: PlayerStore.Pet.Item = .init(pet.id);

        pet_item.box = .{
            .index = @enumFromInt(@as(std.meta.Tag(PlayerStore.Pet.Box.Index), @intCast((i / tables.game.pet_box_limit) + 1))),
            .slot = @enumFromInt(@as(std.meta.Tag(PlayerStore.Pet.Box.Slot), @intCast((i % tables.game.pet_box_limit) + 1))),
        };

        try player_store.pet.item_map.put(
            gpa,
            @bitCast(@as(u64, @intCast(pet.id))),
            pet_item,
        );
    }
}

pub fn grantChiyoToExistingAccount(player: *PlayerStore) bool {
    const chiyo = std.enums.fromInt(PlayerStore.Hero.ID, 104001) orelse return false;
    if (player.hero.item_map.contains(chiyo)) return false;
    player.hero.unlockById(chiyo);
    return true;
}

const PlayerStore = logic.PlayerStore;

const logic = @import("../logic.zig");
const tables = @import("../tables.zig");

const std = @import("std");
