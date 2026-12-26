pub fn grantChiyoToExistingAccount(player: *PlayerStore) bool {
    const chiyo = std.enums.fromInt(PlayerStore.Hero.ID, 104001) orelse return false;
    if (player.hero.item_map.contains(chiyo)) return false;
    player.hero.unlockById(chiyo);
    return true;
}

const PlayerStore = logic.PlayerStore;

const logic = @import("../logic.zig");

const std = @import("std");
