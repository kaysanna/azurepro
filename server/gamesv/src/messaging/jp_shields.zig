const logic = @import("../logic.zig");
const messaging = @import("../messaging.zig");
const Transaction = messaging.Transaction;

pub fn update(txn: Transaction(.CSProtoShieldInfo)) !void {
    const holder = txn.request.uuid orelse return;
    const services = txn.any.services;
    if (!services.battle.isActivePetAlive(holder)) {
        const uuid = logic.Uuid.fromInt(holder);
        const kind = uuid.object_type.toFightObjType() orelse return;
        const present = switch (kind) {
            .FO_Hero => uuid.player_id == txn.any.player_store.id.toInt() and services.battle.isAlive(uuid),
            .FightObjType_FOMonster => services.battle.isAlive(uuid) or services.world_objects.contains(holder),
            .FightObjType_FOTaskMonster => services.world_objects.contains(holder),
            .FightObjType_FOSummoner => services.jp_summons.contains(holder),
            else => false,
        };
        if (!present) return;
    }

    try services.jp_shields.update(txn.any.gpa, holder, txn.request.shield.items);
}

pub fn remove(txn: Transaction(.CSProtoShieldInfoDel)) !void {
    const holder = txn.request.uuid orelse return;
    txn.any.services.jp_shields.remove(holder, txn.request.shield_id.items);
}
