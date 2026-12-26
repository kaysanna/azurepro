const std = @import("std");
const logic = @import("../logic.zig");
const PlayerStore = logic.PlayerStore;
const Formation = PlayerStore.Lineup.Formation;

pub const PetGuids = [Formation.HeroPos.count]u64;

pub fn isOwnedPet(player: *const PlayerStore, guid: u64) bool {
    return guid == 0 or player.pet.available(@bitCast(guid)) != null;
}

pub fn snapshot(
    arena: std.mem.Allocator,
    player: *const PlayerStore,
    party: Formation.Heros,
    control: ?u64,
    pet_guids: ?PetGuids,
) !PlayerStore {
    var view = player.*;
    const group = view.lineup.group_map.getPtr(.world).?;
    const index = group.cur_formation;
    group.formation_heros[index] = party;
    if (control) |guid| group.formation_controls[index] = @enumFromInt(logic.Uuid.fromInt(guid).config_id);
    if (group.formation_controls[index] == .empty or
        std.mem.findScalar(Formation.HeroPos, &party, group.formation_controls[index]) == null)
    {
        for (party) |pos| if (pos != .empty) {
            group.formation_controls[index] = pos;
            break;
        };
    }

    const pets = pet_guids orelse return view;
    view.pet.item_map = try player.pet.item_map.clone(arena);

    var heroes = view.hero.item_map.iterator();
    while (heroes.next()) |hero| {
        const guid = hero.value.pet_id;
        if (guid == 0) continue;
        const pos = Formation.HeroPos.fromHeroId(hero.key);
        if (std.mem.findScalar(Formation.HeroPos, &party, pos) == null and
            std.mem.findScalar(u64, &pets, guid) == null) continue;
        hero.value.pet_id = 0;
        if (view.pet.item_map.getPtr(@bitCast(guid))) |pet| {
            if (pet.hero_ref == PlayerStore.Hero.Ref.fromUuid(.hero(player.id, hero.key))) pet.hero_ref = .none;
        }
    }

    for (party, pets) |pos, guid| {
        if (guid == 0) continue;
        const id = pos.toHeroId() orelse continue;
        const hero = view.hero.item_map.getPtr(id) orelse continue;
        const pet = view.pet.availablePtr(@bitCast(guid)) orelse continue;
        hero.pet_id = guid;
        pet.hero_ref = .fromUuid(.hero(player.id, id));
    }
    return view;
}
