pub fn changeHeroGroupIndex(txn: Transaction(.CSProtoChangeHeroGroupIndex)) !void {
    const log = std.log.scoped(.CSProtoChangeHeroGroupIndex);

    const player_store = txn.any.player_store;

    if (txn.request.type != 1) {
        log.warn("group type {?d} is not implemented yet.", .{txn.request.type});
        return;
    }

    const client_group = txn.request.group orelse {
        log.warn("received null group from client", .{});
        return;
    };

    if (client_group.heros.items.len > PlayerStore.Lineup.Formation.HeroPos.count) {
        log.warn(
            "hero count exceeded ({d}/{d})",
            .{ client_group.heros.items.len, PlayerStore.Lineup.Formation.HeroPos.count },
        );
        return;
    }

    const formation_id = client_group.id orelse {
        log.warn("received null group.id from client", .{});
        return;
    };

    if (formation_id > PlayerStore.Lineup.Formation.count or formation_id == 0) {
        log.warn("illegal group.id: {d}", .{formation_id});
        return;
    }

    var new_heros: PlayerStore.Lineup.Formation.Heros = @splat(.empty);

    for (client_group.heros.items, 0..) |hero_pos, i| {
        if (hero_pos.hero_id) |raw_uuid| {
            const uuid: logic.Uuid = @bitCast(raw_uuid);
            if (uuid.object_type.toFightObjType() != .FO_Hero or
                uuid.player_id != player_store.id.toInt()) return;
            const hero_id = std.enums.fromInt(tables.hero.Id, uuid.config_id) orelse {
                log.warn("illegal hero_id: {d}", .{uuid.config_id});
                return;
            };

            if (!player_store.hero.item_map.contains(hero_id)) {
                log.warn("hero '{t}' is not unlocked", .{hero_id});
                return;
            }

            const pos: PlayerStore.Lineup.Formation.HeroPos = .fromHeroId(hero_id);
            if (std.mem.findScalar(PlayerStore.Lineup.Formation.HeroPos, &new_heros, pos) != null) return;
            new_heros[i] = pos;
        }
    }

    const formation_group = player_store.lineup.group_map.getPtr(.world).?;
    if (std.mem.allEqual(PlayerStore.Lineup.Formation.HeroPos, &new_heros, .empty)) return;
    formation_group.formation_heros[formation_id - 1] = new_heros;
    if (std.mem.findScalar(PlayerStore.Lineup.Formation.HeroPos, &new_heros, formation_group.formation_controls[formation_id - 1]) == null) {
        for (new_heros) |pos| if (pos != .empty) {
            formation_group.formation_controls[formation_id - 1] = pos;
            break;
        };
    }

    store.player.saveFormationTable(txn.any.io, player_store) catch |err| {
        log.warn("failed to save formation table: {t}", .{err});
        return;
    };

    var group_mgrs: std.ArrayList(pb.GroupManager) = .empty;
    var group_mgrs_buf: [encoding.group_manager_capacity]pb.GroupManager = undefined;
    var groups_buf: [group_mgrs_buf.len * PlayerStore.Lineup.Formation.count]pb.Group = undefined;
    var group_heros_buf: [PlayerStore.Lineup.Formation.HeroPos.count * groups_buf.len]pb.GroupHeroPos = undefined;

    encoding.packGroupManagers(
        player_store,
        &group_mgrs,
        &group_mgrs_buf,
        &groups_buf,
        &group_heros_buf,
    );

    try txn.any.send(.CSProtoSyncPlayerData, .{ .group_mgrs = group_mgrs });

    try txn.any.services.battle.reset(txn.any.gpa, player_store);
    try txn.any.send(
        .CSProtoObjBattleInfoSync,
        try encoding.packObjBattleInfoSync(txn.any.arena, &txn.any.services.battle, 0),
    );

    try txn.respond(.{});
}

pub fn switchWorldGroupControl(txn: Transaction(.CSProtoSwitchWorldGroupControl)) !void {
    const log = std.log.scoped(.CSProtoSwitchWorldGroupControl);

    const in_endgame = if (comptime @import("proto").is_jp)
        if (txn.any.services.jp_campaign.run) |run| @import("../logic/jp_endgame.zig").isEndgame(run.entry) else false
    else
        false;
    const accepted = if (comptime @import("proto").is_jp)
        @import("../logic/jp_endgame.zig").acceptsControlGroup(txn.request.type, in_endgame)
    else
        txn.request.type == 1;
    if (!accepted) {
        log.warn("group type {?d} is not implemented yet.", .{txn.request.type});
        if (comptime proto.is_jp) return txn.respondError(.GroupTypeNotExist);
        return;
    }

    const raw_uuid = txn.request.control orelse {
        log.warn("received null control UUID", .{});
        if (comptime proto.is_jp) return txn.respondError(.ParamError);
        return;
    };

    const uuid: logic.Uuid = @bitCast(raw_uuid);
    if (uuid.object_type.toFightObjType() != .FO_Hero or
        uuid.player_id != txn.any.player_store.id.toInt())
    {
        if (comptime proto.is_jp) return txn.respondError(.GroupHeroNotFound);
        return;
    }
    if (comptime !proto.is_jp) if (!txn.any.services.battle.isAlive(uuid)) return;

    const world_group = txn.any.player_store.lineup.group_map.getPtr(.world).?;
    const formation_index = world_group.cur_formation;

    const party = if (in_endgame) txn.any.services.jp_campaign.run.?.endgame_party.? else world_group.formation_heros[formation_index];
    for (party) |hero_pos| {
        if (hero_pos != .empty and @intFromEnum(hero_pos) == uuid.config_id) {
            break;
        }
    } else {
        log.warn("hero with config_id {d} is not in formation", .{uuid.config_id});
        if (comptime proto.is_jp) return txn.respondError(.GroupHeroNotFound);
        return;
    }
    if (comptime proto.is_jp) if (!txn.any.services.battle.isAlive(uuid))
        return txn.respondError(.GroupHeroDead);

    if (in_endgame) {
        txn.any.services.jp_campaign.run.?.endgame_control = raw_uuid;
        log.info("accepted Abyss character switch to {d}", .{uuid.config_id});
        try txn.respond(.{});
        return;
    }
    const previous = world_group.formation_controls[formation_index];
    world_group.formation_controls[formation_index] = @enumFromInt(uuid.config_id);

    store.player.saveFormationTable(txn.any.io, txn.any.player_store) catch |err| {
        log.warn("failed to save formation table: {t}", .{err});
        if (comptime proto.is_jp) {
            world_group.formation_controls[formation_index] = previous;
            return txn.respondError(.GroupSysErr);
        }
        return;
    };

    try txn.respond(.{});
}

const PlayerStore = logic.PlayerStore;
const Transaction = messaging.Transaction;

const store = @import("../store.zig");
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const encoding = @import("../encoding.zig");
const messaging = @import("../messaging.zig");

const proto = @import("proto");
const pb = proto.pb;
const std = @import("std");
