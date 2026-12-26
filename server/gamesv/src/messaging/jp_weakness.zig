pub fn sync(txn: *AnyTransaction, message: ?*const pb.BattleInfoReduce) !void {
    const services = txn.services;
    const weakness = &services.jp_weakness;
    const now = services.jp_time.weaknessNow(receiptMilliseconds(txn));
    var response: pb.SCFightBreak = .{};
    var index: usize = 0;
    while (index < weakness.gauges.count()) {
        const target = weakness.gauges.keys()[index];
        if (!services.battle.isEngagedEnemyAlive(.fromInt(target))) {
            weakness.gauges.swapRemoveAt(index);
            continue;
        }
        const gauge = &weakness.gauges.values()[index];
        const advanced = gauge.advance(now);
        if (advanced and services.world_objects.contains(target))
            try addSnapshot(txn, &response, gauge.snapshot(target, null));
        index += 1;
    }

    if (message) |report| {
        var checked_sequence = false;
        for (report.battle_info.items) |entry| {
            const hurt = entry.hurt_info orelse continue;
            if (!logic.Services.JpWeakness.isReport(hurt)) continue;
            const target = participant(report, hurt.tar_id) orelse continue;
            const source = participant(report, hurt.from_id) orelse continue;
            if (!isLivingTarget(services, target)) continue;
            const source_uuid = logic.Uuid.fromInt(source);
            const owns_source = !source_uuid.isWorldEnemy() and services.ownsJpCombatSource(txn.player_store.id.toInt(), source);
            const is_authored = hurt.element_uniqueId != null;
            const profile = services.battle.jpWeaknessProfile(.fromInt(target)) orelse continue;
            const delta = hurt.change_break_val.?;
            const adjustment = if (is_authored) authored: {
                if (entry.element_info != null or entry.attr_change != null or !logic.Services.JpWeakness.isAuthoredShape(hurt)) continue;
                if (!owns_source and !(source_uuid.sameEnemyGroup(.fromInt(target)) and isLivingTarget(services, source))) continue;
                const config = participant(report, hurt.element_uniqueId) orelse continue;
                break :authored logic.Services.JpWeakness.authoredDelta(config, delta, profile.maximum) orelse continue;
            } else ordinary: {
                if (delta >= 0 or !owns_source) continue;
                break :ordinary null;
            };
            if (!checked_sequence) {
                if (!weakness.acceptSequence(txn.seq_no)) break;
                checked_sequence = true;
            }
            const gauge = weakness.gauges.getPtr(target) orelse make: {
                const fresh = try weakness.gauges.getOrPut(txn.gpa, target);
                fresh.value_ptr.* = .init(profile, now);
                break :make fresh.value_ptr;
            };
            const changed = if (adjustment) |native_delta| gauge.adjust(native_delta, now) else gauge.deplete(delta, hurt.is_break.?, now);
            if (changed) try addSnapshot(txn, &response, gauge.snapshot(target, source));
        }
    }
    if (response.infos.items.len != 0) try txn.send(.CSProtoFightBreakNtf, response);
}

pub fn canJointStrike(txn: *const AnyTransaction, target: u64) bool {
    if (!isLivingTarget(txn.services, target)) return false;
    var gauge = txn.services.jp_weakness.gauges.get(target) orelse return false;
    _ = gauge.advance(txn.services.jp_time.weaknessNow(receiptMilliseconds(txn)));
    return gauge.canJointStrike();
}

pub fn monsterAppearance(txn: *const AnyTransaction, target: logic.Uuid) ?pb.BreakVal {
    const services = txn.services;
    const now = services.jp_time.weaknessNow(receiptMilliseconds(txn));
    if (services.battle.isEngagedEnemyAlive(target)) {
        if (services.jp_weakness.gauges.get(target.toInt())) |tracked| {
            var gauge = tracked;
            _ = gauge.advance(now);
            return gauge.snapshot(target.toInt(), null).val;
        }
    }
    const profile = services.battle.jpWeaknessProfile(target) orelse return null;
    const gauge: logic.Services.JpWeakness.Gauge = .init(profile, now);
    return gauge.snapshot(target.toInt(), null).val;
}

fn receiptMilliseconds(txn: *const AnyTransaction) u64 {
    return @intCast(@max(0, Io.Timestamp.now(txn.io, .awake).toMilliseconds()));
}

fn addSnapshot(txn: *AnyTransaction, response: *pb.SCFightBreak, info: pb.BreakInfo) !void {
    for (response.infos.items) |*row| {
        if (row.tarId == info.tarId) {
            row.* = info;
            return;
        }
    }
    try response.infos.append(txn.arena, info);
}

fn isLivingTarget(services: *const logic.Services, target: u64) bool {
    return services.world_objects.contains(target) and services.battle.isEngagedEnemyAlive(.fromInt(target));
}

fn participant(report: *const pb.BattleInfoReduce, index: ?u64) ?u64 {
    const value = index orelse return null;
    if (value == 0 or value > report.uint64_dic.items.len) return null;
    return report.uint64_dic.items[@intCast(value - 1)];
}

const pb = @import("proto").pb;
const Io = @import("std").Io;
const logic = @import("../logic.zig");
const AnyTransaction = @import("../messaging.zig").AnyTransaction;
