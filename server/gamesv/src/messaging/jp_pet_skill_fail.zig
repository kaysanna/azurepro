const messaging = @import("../messaging.zig");
const PlayerStore = @import("../logic/PlayerStore.zig");
const pet_combat = @import("../logic/jp_pet_combat.zig");
const tables = @import("../tables.zig");

pub fn skillFailVec(txn: messaging.Transaction(.CSProtoSkillFailVec)) !void {
    const guid = txn.request.unit_id orelse return txn.respondError(.ParamError);
    const services = txn.any.services;
    const active = try @import("jp_endgame_loadout.zig").activeSnapshot(txn.any);
    const player = if (active) |*view| view else txn.any.player_store;
    const pet_id: PlayerStore.Pet.ID = @bitCast(guid);
    const pet = player.pet.available(pet_id) orelse return txn.respondError(.PetNotExist);
    const config = tables.pet.getById(pet_id.config_id) orelse return txn.respondError(.PetNotExist);
    if (!config.is_battle) return txn.respondError(.ParamError);

    if (!services.battle.isActivePetAlive(guid) or
        pet_combat.boundHero(player, pet_id, pet) == null) return txn.respond(.{});

    const sequence = txn.any.seq_no;
    if (services.jp_pet_skill_fail_sequence) |previous| {
        const distance = sequence -% previous;
        if (distance == 0) return txn.respond(.{});
        if (distance >= 0x80000000) return txn.respondError(.ParamError);
    }

    try txn.any.send(.SCProtoSkillFailVec, .{ .unit_id = guid, .success = true });
    services.jp_pet_skill_fail_sequence = sequence;
    try txn.respond(.{});
}
