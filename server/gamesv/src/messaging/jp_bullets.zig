const messaging = @import("../messaging.zig");
const Transaction = messaging.Transaction;

pub fn create(txn: Transaction(.CSProtoCreateBullet)) !void {
    const source = txn.request.unit_id orelse return;
    const player = txn.any.player_store.id.toInt();
    const services = txn.any.services;
    if (!services.ownsJpCombatSource(player, source)) return;
    for (txn.request.bullet_info.items) |bullet| {
        _ = try services.jp_bullets.register(
            txn.any.gpa,
            player,
            source,
            bullet.bullet_id orelse continue,
            bullet.config_id orelse continue,
        );
    }
}

pub fn action(txn: Transaction(.CSProtoBulletActionChange)) !void {
    for (txn.request.action_info.items) |info| {
        if (info.action_type != 3) continue;
        _ = txn.any.services.jp_bullets.remove(info.unit_id orelse continue, info.bullet_id orelse continue);
    }
}
