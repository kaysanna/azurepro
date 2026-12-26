pub fn begin(txn: Transaction(.CSProtoCombineAttackBegin)) !void {
    const hero = txn.request.attack_id orelse return txn.respondError(.ParamError);
    const target = txn.request.target_id orelse return txn.respondError(.ParamError);
    const active = try @import("jp_endgame_loadout.zig").activeSnapshot(txn.any);
    const player = if (active) |*view| view else txn.any.player_store;
    if (!isEligibleHero(txn.any, player, hero) or !isLivingTarget(txn.any, target))
        return txn.respondError(.ParamError);

    const services = txn.any.services;
    const sequence = txn.any.seq_no;
    if (services.jp_joint_strike) |strike| {
        if (isEligibleHero(txn.any, player, strike.hero) and isLivingTarget(txn.any, strike.target)) {
            if (strike.hero == hero and strike.target == target and services.jp_joint_strike_sequence == sequence)
                return txn.respond(.{ .u32 = 0 });
            return txn.respondError(.ParamError);
        }
    }
    if (services.jp_joint_strike_sequence) |previous| {
        if (!isAfter(sequence, previous)) return txn.respondError(.ParamError);
    }
    if (!weakness.canJointStrike(txn.any, target)) return txn.respondError(.ParamError);

    try txn.respond(.{ .u32 = 0 });
    services.jp_joint_strike = .{ .hero = hero, .target = target };
    services.jp_joint_strike_sequence = sequence;
}

pub fn end(txn: Transaction(.CSProtoCombineAttackEnd)) !void {
    const services = txn.any.services;
    if (services.jp_joint_strike) |active| {
        if (txn.request.attack_id == active.hero and txn.request.target_id == active.target and
            isAfter(txn.any.seq_no, services.jp_joint_strike_sequence.?))
        {
            services.jp_joint_strike = null;
        }
    }
    try txn.respond(.{});
}

fn isAfter(sequence: u32, previous: u32) bool {
    const distance = sequence -% previous;
    return distance != 0 and distance < 0x80000000;
}

fn isEligibleHero(txn: *const AnyTransaction, player: *const logic.PlayerStore, guid: u64) bool {
    const uuid = logic.Uuid.fromInt(guid);
    const battle = &txn.services.battle;
    if (uuid.object_type.toFightObjType() != .FO_Hero or uuid.player_id != player.id.toInt() or
        !battle.isAlive(uuid)) return false;

    const hero_id = std.enums.fromInt(tables.hero.Id, uuid.config_id) orelse return false;
    const hero = player.hero.item_map.get(hero_id) orelse return false;
    if (!battle.isActivePetAlive(hero.pet_id)) return false;
    const pet_id: logic.PlayerStore.Pet.ID = @bitCast(hero.pet_id);
    const pet = player.pet.available(pet_id) orelse return false;
    if (pet_combat.boundHero(player, pet_id, pet) != hero_id) return false;

    const hero_config = tables.hero.getById(uuid.config_id) orelse return false;
    const pet_config = tables.pet.getById(pet_id.config_id) orelse return false;
    return hasSkill(hero_config.skill_list, .player_joint_strike_skill) and
        pet_config.is_battle and hasSkill(pet_config.break_skill_list, .pet_joint_strike_skill);
}

fn isLivingTarget(txn: *const AnyTransaction, guid: u64) bool {
    const services = txn.services;
    return services.world_objects.contains(guid) and services.battle.isEngagedEnemyAlive(.fromInt(guid));
}

fn hasSkill(skills: []const tables.MapEntry(u32, u32), slot: logic.big_world.ESkillSlotType) bool {
    for (skills) |skill| {
        if (skill.key == @intFromEnum(slot) and skill.value != 0) return true;
    }
    return false;
}

const std = @import("std");
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const pet_combat = @import("../logic/jp_pet_combat.zig");
const weakness = @import("jp_weakness.zig");
const messaging = @import("../messaging.zig");
const AnyTransaction = messaging.AnyTransaction;
const Transaction = messaging.Transaction;
