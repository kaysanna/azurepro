pub fn updateSkin(txn: Transaction(.CSProtoHeroUpdateSkin)) !void {
    const player = txn.any.player_store;
    const uuid: logic.Uuid = @bitCast(txn.request.hero_guid orelse return txn.respondError(.ReqParamsError));
    if (uuid.player_id != player.id.toInt() or uuid.object_type.toFightObjType() != .FO_Hero)
        return txn.respondError(.HeroNotExist);
    const hero_id = std.enums.fromInt(logic.PlayerStore.Hero.ID, uuid.config_id) orelse return txn.respondError(.HeroNotExist);
    const hero = player.hero.item_map.getPtr(hero_id) orelse return txn.respondError(.HeroNotExist);

    const clothing_id = txn.request.skin_id orelse return txn.respondError(.ReqParamsError);
    const previous_clothing = player.hero.skinOf(hero_id);
    player.hero.setSkin(hero_id, clothing_id) catch return txn.respondError(.HeroSkinNotActivate);

    store.player.saveHeroSkinTable(txn.any.io, player) catch |err| {
        log.warn("failed to save hero outfit table: {t}", .{err});
    };

    var heroes_buf: [1]pb.HeroItemInfo = undefined;
    var heroes: std.ArrayList(pb.HeroItemInfo) = .initBuffer(&heroes_buf);
    const displayed = try @import("jp_endgame_loadout.zig").heroForClient(txn.any, hero_id, hero.*);
    heroes.appendAssumeCapacity(try encoding.packEquippedHeroItemInfo(txn.any.arena, player, uuid, displayed));
    try txn.any.send(.CSProtoSyncPlayerData, pb.PlayerData{ .heros_info = .{ .heros = heroes } });
    if (@import("../logic/hero_skills.zig").clothingChangesSkills(uuid.config_id, previous_clothing, clothing_id)) {
        const attributes = try @import("../ctl_sync.zig").heroAttributes(txn.any.arena, player);
        for (attributes.items) |info| {
            if (info.hero_conf_id != uuid.config_id) continue;
            var buffer = [_]pb.HeroAttrInfo{info};
            try txn.any.send(.CSProtoHeroAttrInfoSync, .{ .heros = .fromOwnedSlice(&buffer) });
            break;
        }
    }
    try txn.respond(.{});
}

const Transaction = messaging.Transaction;
const messaging = @import("../messaging.zig");
const logic = @import("../logic.zig");
const encoding = @import("../encoding.zig");
const store = @import("../store.zig");
const proto = @import("proto");
const pb = proto.pb;
const std = @import("std");
const log = std.log.scoped(.hero_skin);
