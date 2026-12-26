const std = @import("std");
const proto = @import("proto");
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const messaging = @import("../messaging.zig");
const encoding = @import("../encoding.zig");
const store = @import("../store.zig");
const bond = @import("../logic/jp_hero_bond.zig");
const hero_favor = @import("../logic/jp_hero_favor.zig");
const Transaction = messaging.Transaction;
const AnyTransaction = messaging.AnyTransaction;
const Progress = logic.PlayerStore.WorldProgress;
const HeroId = logic.PlayerStore.Hero.ID;
const pb = proto.pb;

pub fn sendHeroGift(txn: Transaction(.CSProtoSendHeroGift)) !void {
    const player = txn.any.player_store;
    const hero = ownedConfig(player, txn.request.heroId orelse 0) orelse return txn.respondError(.HeroNotExist);
    const hero_id = @intFromEnum(hero);
    const item = bond.gift(txn.request.item_id orelse 0) orelse return txn.respondError(.SendHeroFavorItemError);
    if ((txn.request.item_type orelse bond.gift_type) != bond.gift_type) return txn.respondError(.SendHeroFavorItemError);
    const count = txn.request.num orelse 1;
    const today = bond.day(txn.any.time.toSeconds());
    const given = player.world_progress.heroGiftCount(hero_id, today);
    if (count == 0 or count > bond.daily_limit - given) return txn.respondError(.HeroGiftArgs);

    var next = try player.world_progress.clone(txn.any.gpa);
    defer next.deinit(txn.any.gpa);
    try next.setHeroGiftCount(txn.any.gpa, hero_id, today, given + count);
    if (!try addBond(txn.any, &next, hero, bond.giftValue(item, hero_id) * count)) return txn.respondError(.DB);
    player.today = today;
    if (!try commit(txn.any, &next, hero, null)) return txn.respondError(.DB);
    try txn.respond(.{ .item_id = item.id, .hero_id = hero_id, .item_type = bond.gift_type, .num = count });
}

pub fn homeHeroStoryReward(txn: Transaction(.CSProtoHomeHeroStoryReward)) !void {
    const player = txn.any.player_store;
    const story = txn.request.storys orelse return txn.respondError(.ReqParamsError);
    const hero = ownedConfig(player, story.heor_id orelse 0) orelse return txn.respondError(.HeroNotExist);
    const hero_id = @intFromEnum(hero);
    const today = bond.day(txn.any.time.toSeconds());
    const topic = bond.topic(hero_id, today) orelse return txn.respondError(.ReqParamsError);
    if (player.world_progress.heroTopicDone(hero_id, today)) return txn.respondError(.ReqParamsError);
    if (story.story_id != topic.story) {
        try syncTopics(txn.any);
        return txn.respondError(.ReqParamsError);
    }

    var next = try player.world_progress.clone(txn.any.gpa);
    defer next.deinit(txn.any.gpa);
    const gained = if (next.heroFavor(logic.Uuid.hero(player.id, hero)).level == hero_favor.max_level) 0 else topic.favor;
    try next.setHeroTopicDone(txn.any.gpa, hero_id, today);
    if (!try addBond(txn.any, &next, hero, gained)) return txn.respondError(.DB);
    if (!try commit(txn.any, &next, hero, null)) return txn.respondError(.DB);
    try txn.respond(.{ .storys = .{ .heor_id = hero_id, .story_id = topic.story }, .favorability = gained });
}

pub fn gotFavorReward(txn: Transaction(.CSProtoGotFavorReward)) !void {
    const player = txn.any.player_store;
    const uuid = logic.Uuid.fromInt(txn.request.u64 orelse return txn.respondError(.ReqParamsError));
    const hero = ownedConfig(player, uuid.config_id) orelse return txn.respondError(.HeroNotExist);
    const hero_id = @intFromEnum(hero);
    const own = logic.Uuid.hero(player.id, hero);
    if (own.toInt() != uuid.toInt()) return txn.respondError(.HeroNotExist);
    const levels = bond.pending(&player.world_progress, hero_id, player.world_progress.heroFavor(own).level);
    if (levels == 0) return txn.respondError(.HeroFavorRewardEmpty);

    const rewards = try bond.collect(txn.any.arena, hero_id, levels);
    var next = try player.world_progress.clone(txn.any.gpa);
    defer next.deinit(txn.any.gpa);
    next.claimHeroFavor(txn.any.gpa, hero_id, levels, rewards) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return txn.respondError(.HeroFavorRewardEmpty),
    };
    var shown: std.ArrayList(pb.CommonItem) = try .initCapacity(txn.any.arena, rewards.len);
    for (rewards) |reward| shown.appendAssumeCapacity(.{ .itemtype = reward.item_type, .itemid = reward.item_id, .itemnum = reward.count });
    if (!try commit(txn.any, &next, hero, rewards)) return txn.respondError(.DB);
    try txn.respond(.{ .rewards = shown });
}

pub fn syncTopics(txn: *AnyTransaction) !void {
    const player = txn.player_store;
    const today = bond.day(txn.time.toSeconds());
    var topics: std.ArrayList(pb.HomeHeroStoryInfo) = .empty;
    for (tables.home_dorm_scene.list) |entry| {
        if (ownedConfig(player, entry.hero_id) == null or player.world_progress.heroTopicDone(entry.hero_id, today)) continue;
        const topic = bond.topic(entry.hero_id, today) orelse continue;
        try topics.append(txn.arena, .{ .heor_id = entry.hero_id, .story_id = topic.story });
    }
    try txn.send(.SCProtoHomeHeroStoryInfoNtf, .{ .storys = topics });
}

fn addBond(txn: *AnyTransaction, next: *Progress, hero: HeroId, amount: u32) !bool {
    const uuid = logic.Uuid.hero(txn.player_store.id, hero);
    next.setHeroFavor(txn.gpa, uuid, bond.add(next.heroFavor(uuid), amount)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidHeroFavor => return false,
    };
    return true;
}

fn commit(txn: *AnyTransaction, next: *Progress, hero: HeroId, rewards: ?[]const Progress.Reward) !bool {
    const player = txn.player_store;
    const uuid = logic.Uuid.hero(player.id, hero);
    store.player.saveWorldProgressValue(txn.io, player.id, next) catch |err| {
        std.log.scoped(.jp_hero_bond).err("cannot save bond: {t}", .{err});
        return false;
    };
    const leveled = next.heroFavor(uuid).level != player.world_progress.heroFavor(uuid).level;
    std.mem.swap(Progress, &player.world_progress, next);

    var heroes: std.ArrayList(pb.HeroItemInfo) = try .initCapacity(txn.arena, 1);
    const displayed = try @import("jp_endgame_loadout.zig").heroForClient(txn, hero, player.hero.item_map.get(hero).?);
    heroes.appendAssumeCapacity(try encoding.packEquippedHeroItemInfo(txn.arena, player, uuid, displayed));
    var update: pb.PlayerData = .{ .heros_info = .{ .heros = heroes } };
    if (rewards) |list| {
        var items: std.ArrayList(pb.CommonItem) = .empty;
        for (list) |reward| {
            if (reward.item_type == Progress.gold_type) {
                update.attr_infos = try encoding.packPlayerWallet(txn.arena, player);
                continue;
            }
            var owned = reward;
            owned.count = player.world_progress.itemCount(reward.item_type, reward.item_id);
            try items.append(txn.arena, encoding.packInventoryItem(owned));
        }
        if (items.items.len != 0) update.sbag_infos = .{ .items = items };
    }
    try txn.send(.CSProtoSyncPlayerData, update);
    if (leveled) try @import("jp_pet_stats.zig").sync(txn);
    return true;
}

fn ownedConfig(player: *const logic.PlayerStore, id: u32) ?HeroId {
    const hero = std.enums.fromInt(HeroId, id) orelse return null;
    if (!hero_favor.supports(id) or !player.hero.item_map.contains(hero)) return null;
    return hero;
}
