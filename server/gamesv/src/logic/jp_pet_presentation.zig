const std = @import("std");
const Player = @import("PlayerStore.zig");

pub fn sanitize(player: *Player) bool {
    var changed = false;
    var heroes = player.hero.item_map.iterator();
    while (heroes.next()) |hero| {
        if (hero.value.pet_id != 0 and player.pet.available(@bitCast(hero.value.pet_id)) == null) {
            hero.value.pet_id = 0;
            changed = true;
        }
    }
    for (player.pet.item_map.keys(), player.pet.item_map.values()) |id, *pet| {
        if (player.pet.available(id) == null and pet.hero_ref != .none) {
            pet.hero_ref = .none;
            changed = true;
        }
    }
    for (std.enums.values(Player.Pet.RouletteIndex)) |slot| {
        if (player.pet.roulette_map.get(slot)) |id| {
            if (player.pet.available(id) == null) {
                player.pet.roulette_map.remove(slot);
                changed = true;
            }
        }
    }
    for (&player.kibo_arena.data.slots) |*slot| for (&slot.pets) |*guid| {
        if (guid.* != 0 and player.pet.available(@bitCast(guid.*)) == null) {
            guid.* = 0;
            changed = true;
        }
    };
    if (player.world.mount != 0 and player.pet.available(@bitCast(player.world.mount)) == null) {
        player.world.mount = 0;
        player.world.mount_status = 0;
        changed = true;
    }
    return changed;
}
