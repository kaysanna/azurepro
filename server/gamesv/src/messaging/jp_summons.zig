const messaging = @import("../messaging.zig");
const Transaction = messaging.Transaction;
const logic = @import("../logic.zig");

pub fn create(txn: Transaction(.CSProtoCreateSummon)) !void {
    const request = txn.request;
    const verify = request.verify_info orelse return;
    const battle_index = verify.battle_index orelse return;
    const player_id = txn.any.player_store.id.toInt();
    if (battle_index >> 32 != player_id) return;

    const guid = if (request.summon_info) |*summon| guid: {
        const source = request.unit_id orelse break :guid null;
        const services = txn.any.services;
        if (!services.ownsJpCombatSource(player_id, source)) break :guid null;
        if (request.owner_unit_id) |owner| {
            if (owner != 0 and owner != source and !services.ownsJpCombatSource(player_id, owner)) break :guid null;
        }
        const owner = request.owner_unit_id orelse 0;
        const monster_hp = if (summon.summon_type == .monster and (owner == 0 or owner == source)) hp: {
            const parent = services.battle.worldEnemySummonSource(logic.Uuid.fromInt(source)) orelse break :hp null;
            break :hp logic.Services.JpSummons.initialMonsterHp(parent, summon);
        } else null;
        break :guid try services.jp_summons.register(txn.any.gpa, player_id, battle_index, source, summon, monster_hp);
    } else null;
    try txn.any.send(.SCProtoCreateSummon, .{ .unit_id = guid orelse 0, .battle_index = battle_index });
}

pub fn remove(txn: Transaction(.CSProtoRemoveSummon)) !void {
    const request = txn.request;
    const guid = request.unit_id orelse return;
    if (!txn.any.services.jp_summons.remove(guid)) return;
    txn.any.services.jp_shields.clearUnit(guid);
    try txn.any.send(.CSProtoRemoveSummonSync, .{
        .unit_id = guid,
        .op = request.op,
        .op_time = request.op_time,
    });
}
