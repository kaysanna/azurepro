pub fn enterGame(txn: Transaction(.CSProtoEnterGame)) !void {
    const log = std.log.scoped(.CSProtoEnterGame);
    const raw_open_id = txn.request.open_id orelse {
        const msg = "received null open_id";

        log.warn("{s}", .{msg});

        return try kickPlayer(txn.any, msg);
    };

    log.debug("open_id: '{s}'", .{raw_open_id});

    const open_id = store.Account.OpenID.init(raw_open_id) catch |err| switch (err) {
        error.TooLongString => return try kickPlayer(txn.any, "received open_id is too long"),
    };

    const io = txn.any.io;
    const player = txn.any.player_store;
    const session = &txn.any.services.session;
    var entered = false;
    defer if (!entered and session.player_id != .none) clearFailedLogin(io, txn.any.gpa, player, session);

    const new_account = claimPlayer(txn.any, &open_id) catch |err| switch (err) {
        error.Canceled, error.OutOfMemory => |e| return e,
        error.InvalidOpenID => return kickPlayer(txn.any, "invalid open_id"),
        error.InputOutput, error.SaveChangedExternally => return kickPlayer(txn.any, "Could not update the active save."),
        error.InvalidPlayerID => return kickPlayer(txn.any, "invalid player ID"),
        error.AlreadyConnected => return kickPlayer(txn.any, "This player is already connected. Close the other session and try again."),
        error.Corrupted => {
            const msg = try std.fmt.allocPrint(
                txn.any.arena,
                "account with open_id '{s}' is corrupted",
                .{raw_open_id},
            );
            log.warn("{s}", .{msg});
            return kickPlayer(txn.any, msg);
        },
    };
    player.id = session.player_id;

    if (new_account) {
        try logic.gameplay.onFirstEntrance(player, txn.any.gpa);

        const old_cancel_protection = io.swapCancelProtection(.blocked);
        defer _ = io.swapCancelProtection(old_cancel_protection);
        store.player.saveAll(io, player) catch |err| {
            const msg = try std.fmt.allocPrint(
                txn.any.arena,
                "failed to save player store upon first entrance: {t}",
                .{err},
            );
            log.warn("{s}", .{msg});
            return kickPlayer(txn.any, msg);
        };
    } else {
        store.player.loadAll(txn.any.gpa, io, player) catch |err| {
            if (err == error.Canceled) return error.Canceled;
            const log_msg = try std.fmt.allocPrint(
                txn.any.arena,
                "failed to load store of player with id {d}: {t}",
                .{ player.id.toInt(), err },
            );
            const kick_msg = if (err == error.Outdated)
                "This account uses a save format this server cannot read. Restore a compatible backup."
            else
                log_msg;
            log.warn("{s}", .{log_msg});
            return kickPlayer(txn.any, kick_msg);
        };
        if (logic.gameplay.grantChiyoToExistingAccount(player)) {
            store.player.saveHeroTable(io, player) catch |err| {
                if (err == error.Canceled) return error.Canceled;
                const msg = try std.fmt.allocPrint(txn.any.arena, "failed to save the new roster character: {t}", .{err});
                log.warn("{s}", .{msg});
                return kickPlayer(txn.any, msg);
            };
        }
    }

    const player_store = txn.any.player_store;
    const player_id = player_store.id.toInt();
    txn.any.services.account = open_id;
    var heros_buffer: [tables.hero.list.len]pb.HeroItemInfo = undefined;
    var battle_heros_buffer: [tables.hero.list.len]pb.GroupHero = undefined;

    const active_form = @import("../logic/jp_main_hero.zig").active(player_store);
    const main_hero = logic.Uuid.hero(player_store.id, active_form).toInt();

    var player_data: pb.PlayerData = .{
        .basic_info = try encoding.packBasicInfo(txn.any.arena, player_store, open_id.view()),
        .heros_info = .{
            .heros = .initBuffer(&heros_buffer),
            .battle_infos = .initBuffer(&battle_heros_buffer),
            .active_main_hero_guid = main_hero,
        },
        .sbag_infos = try encoding.packInventory(txn.any.arena, player_store),
        .attr_infos = if (comptime proto.is_jp) try encoding.packPlayerWallet(txn.any.arena, player_store) else .{},
        .soulessence_infos = .{
            .soulessences = try .initCapacity(
                txn.any.arena,
                player_store.soul_essence.item_map.entries.len,
            ),
        },
        .group_mgrs = .empty,
        .guide_infos = .{ .infos = .empty },
    };

    var hero_items = player_store.hero.item_map.iterator();

    while (hero_items.next()) |entry| {
        const hero_id = entry.key;
        const hero = entry.value;

        if (@intFromEnum(hero_id) == @as(u32, switch (player_store.basic_info.sex) {
            .female => tables.game.avatar_hero_id_male,
            .male => tables.game.avatar_hero_id_female,
        })) continue;

        const uuid: logic.Uuid = .hero(player_store.id, hero_id);

        player_data.heros_info.?.heros.appendAssumeCapacity(
            try encoding.packEquippedHeroItemInfo(
                txn.any.arena,
                player_store,
                uuid,
                hero.*,
            ),
        );
    }

    var soul_essence_items = player_store.soul_essence.item_map.iterator();

    while (soul_essence_items.next()) |entry| {
        const soul_essence_id = entry.key_ptr.*;
        const soul_essence = entry.value_ptr;

        player_data.soulessence_infos.?.soulessences.appendAssumeCapacity(.{
            .guid = soul_essence_id,
            .id = tables.soulessence.configId(soul_essence_id),
            .lv = soul_essence.lv,
            .wear_hero = soul_essence.hero_id,
            .advance = @intFromEnum(soul_essence.stars),
            .exp = soul_essence.exp,
            .lock = true,
            .rank = @intFromEnum(soul_essence.rank),
            .nums = null,
            .zombie = null,
        });
    }

    var group_mgrs_buf: [encoding.group_manager_capacity]pb.GroupManager = undefined;
    var groups_buf: [group_mgrs_buf.len * PlayerStore.Lineup.Formation.count]pb.Group = undefined;
    var group_heros_buf: [PlayerStore.Lineup.Formation.HeroPos.count * groups_buf.len]pb.GroupHeroPos = undefined;

    encoding.packGroupManagers(
        player_store,
        &player_data.group_mgrs,
        &group_mgrs_buf,
        &groups_buf,
        &group_heros_buf,
    );

    if (proto.is_jp) {
        try txn.any.send(.CSProtoEnterGameCallbackStart, .{
            .reconnect = txn.request.reconnect,
            .player_id = player_id,
            .server_time = @intCast(txn.any.time.toMilliseconds()),
            .time_offset = 0,
        });
    }

    try txn.respond(.{
        .data = player_data,
        .reconnect = txn.request.reconnect,
        .time_zone = 3,
        .time = @intCast(txn.any.time.toSeconds()),
        .time_msec = @intCast(@mod(txn.any.time.toMilliseconds(), 1000)),
        .player_id = player_id,
        .server_token = txn.request.server_token,
        .rc4_key = "",
        .ntf_seq = txn.request.ntf_seq,
        .req_seq = txn.any.seq_no,
        .line_id = 0,
        .server_id = "zetsa",
        .node_id = "zetsa-node0",
    });

    if (proto.is_jp) try @import("group-jp.zig").sendMainHeroForms(txn.any, active_form);
    if (proto.is_jp) try txn.any.send(.SCProtoHeroSkinMessageSync, try encoding.packOwnedHeroSkins(txn.any.arena, player_store));
    if (proto.is_jp) try txn.any.send(.SCProtoClothesInfoSync, try encoding.packOwnedClothes(txn.any.arena));
    if (proto.is_jp) try @import("jp_gacha_banners.zig").sync(txn.any);
    if (proto.is_jp) try @import("jp_endgame_flow.zig").sendData(txn.any);
    if (proto.is_jp) try @import("jp_dorm.zig").sync(txn.any);

    var syslist_buf: [1]pb.GameSystemInfo = undefined;
    var syslist: std.ArrayList(pb.GameSystemInfo) = .initBuffer(&syslist_buf);

    syslist.appendAssumeCapacity(.{
        .sysId = @intFromEnum(logic.System.waterMark),
        .status = 1,
        .reason = "",
    });

    if (comptime proto.is_jp) try logic.world_difficulty.sync(txn.any);
    if (comptime proto.is_jp) {
        const grading = @import("../logic/jp_hero_grading.zig");
        const dress_ids = try grading.profileDressIds(txn.any.arena, &player_store.world_progress);
        if (dress_ids.items.len != 0) try txn.any.send(.CSProtoPlayerCardDressInfo, .{ .id = dress_ids });
    }

    try txn.any.send(.CSProtoGMSystemCloseSync, .{ .syslist = syslist });

    try txn.any.send(.CSProtoAllEquipOrnamentSync, .{
        .ornaments = try encoding.packGearBag(txn.any.arena, player_store),
        .smelt_num = 0,
    });

    const pets = try encoding.packOwnedPets(txn.any.arena, player_store);

    try txn.any.send(.CSProtoPetInfoSync, pb.SCPetInfoSync{
        .pet_infos = .{
            .pets = pets,
        },
    });
    if (comptime proto.is_jp) try @import("jp_pet_catalog.zig").sync(txn.any);

    var saddles_buf: [tables.mount_saddle.list.len]u32 = undefined;
    var saddles: std.ArrayList(u32) = .initBuffer(&saddles_buf);

    for (tables.mount_saddle.list) |saddle| {
        saddles.appendAssumeCapacity(saddle.id);
    }

    try txn.any.send(.CSProtoRideMountInfo, pb.PlayerMountInfo{
        .mount_saddlerys = saddles,
    });

    var exploration_info_list_buf: [tables.explore_level.list.len]pb.ExplorationMapInfo = undefined;
    var exploration_info_list: std.ArrayList(pb.ExplorationMapInfo) = .initBuffer(&exploration_info_list_buf);

    for (tables.explore_level.grouped) |g| {
        if (g.max()) |max| {
            exploration_info_list.appendAssumeCapacity(.{
                .map_id = max.regionid,
                .lv = max.lv,
                .exp = 0,
            });
        }
    }

    try txn.any.send(.CSProtoWorldExplorationSync, pb.SCExplorationSync{
        .map_info = exploration_info_list,
    });
    entered = true;
}

fn claimPlayer(txn: *messaging.AnyTransaction, open_id: *const store.Account.OpenID) !bool {
    const io = txn.io;
    const session = &txn.services.session;
    try session.registry.beginAccountLookup(io);
    defer session.registry.endAccountLookup(io);

    const account = store.Account.fetch(io, open_id) catch |err| switch (err) {
        error.NotFound => try store.Account.create(io, open_id),
        else => |e| return e,
    };

    const id: PlayerStore.ID = @enumFromInt(account.player_id);
    if (id == .none) return error.InvalidPlayerID;
    if (!try session.acquire(txn.gpa, io, id)) return error.AlreadyConnected;
    return !try store.player.isInitialized(io, id);
}

fn clearFailedLogin(io: std.Io, gpa: std.mem.Allocator, player: *PlayerStore, session: *PlayerSessions.Claim) void {
    player.deinit(gpa);
    player.* = .init;
    session.release(io);
}

fn kickPlayer(txn: *messaging.AnyTransaction, reason: []const u8) !void {
    return try txn.sendErrorMsg(
        .CSProtoRetrun2Login,
        .Ban,
        .{
            .timestamp = 1,
            .reason = reason,
        },
    );
}

const PlayerStore = logic.PlayerStore;
const PlayerSessions = @import("../PlayerSessions.zig");
const ArrayList = std.ArrayList;

const Transaction = messaging.Transaction;

const pb = proto.pb;

const messaging = @import("../messaging.zig");
const encoding = @import("../encoding.zig");
const tables = @import("../tables.zig");
const logic = @import("../logic.zig");
const store = @import("../store.zig");
const proto = @import("proto");
const std = @import("std");
