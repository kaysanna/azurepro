const std = @import("std");
const Player = @import("../PlayerStore.zig");
const Formation = Player.Lineup.Formation;

pub const Slots = [Formation.HeroPos.count]u64;
pub const Data = struct { pets: [Formation.count]Slots = @splat(@splat(0)) };

data: Data = .{},
loaded: bool = false,

pub fn seed(player: *Player) void {
    const group = player.lineup.group_map.getPtr(.world) orelse return;
    for (group.formation_heros, &player.formation_pets.data.pets) |heroes, *pets|
        for (heroes, pets) |pos, *pet| {
            pet.* = boundPet(player, pos);
        };
    player.formation_pets.loaded = true;
}

pub fn ensure(player: *Player) void {
    if (!player.formation_pets.loaded) seed(player);
}

pub fn slotPet(player: *const Player, index: usize, slot: usize) u64 {
    const group = player.lineup.group_map.get(.world) orelse return 0;
    const pos = group.formation_heros[index][slot];
    if (pos == .empty) return 0;
    if (!player.formation_pets.loaded or index == group.cur_formation) return boundPet(player, pos);
    const guid = player.formation_pets.data.pets[index][slot];
    return if (guid != 0 and player.pet.available(@bitCast(guid)) != null) guid else 0;
}

pub fn capture(player: *Player, index: usize) void {
    ensure(player);
    const group = player.lineup.group_map.get(.world) orelse return;
    for (group.formation_heros[index], &player.formation_pets.data.pets[index]) |pos, *pet|
        pet.* = boundPet(player, pos);
}

pub fn assign(player: *Player, hero: Player.Hero.ID, guid: u64) void {
    ensure(player);
    const group = player.lineup.group_map.get(.world) orelse return;
    const target: Formation.HeroPos = .fromHeroId(hero);
    for (group.formation_heros, &player.formation_pets.data.pets) |heroes, *pets| {
        if (std.mem.findScalar(Formation.HeroPos, &heroes, target) == null) continue;
        for (heroes, pets) |pos, *pet| {
            if (pos == target) pet.* = guid else if (guid != 0 and pet.* == guid) pet.* = 0;
        }
    }
}

pub fn replace(player: *Player, old: u64, heir: u64) void {
    ensure(player);
    for (&player.formation_pets.data.pets) |*pets| {
        const keep_heir = heir != 0 and std.mem.findScalar(u64, pets, heir) == null;
        for (pets) |*pet| if (pet.* == old) {
            pet.* = if (keep_heir) heir else 0;
        };
    }
}

pub fn sanitize(player: *Player) bool {
    var changed = false;
    for (&player.formation_pets.data.pets) |*pets| for (pets) |*pet| {
        if (pet.* != 0 and player.pet.available(@bitCast(pet.*)) == null) {
            pet.* = 0;
            changed = true;
        }
    };
    return changed;
}

fn boundPet(player: *const Player, pos: Formation.HeroPos) u64 {
    const id = pos.toHeroId() orelse return 0;
    const hero = player.hero.item_map.get(id) orelse return 0;
    return hero.pet_id;
}
