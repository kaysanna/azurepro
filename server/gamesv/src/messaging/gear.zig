pub fn quickWear(txn: Transaction(.CSProtoQuickWear)) !void {
    const before = captureMaxHp(txn.any.player_store);
    var snapshot = try Snapshot.capture(txn.any);
    snapshot.souls = try txn.any.arena.dupe(logic.PlayerStore.SoulEssence.Item, txn.any.player_store.soul_essence.item_map.values());
    applyQuickWear(txn.any.player_store, txn.request.*) catch return txn.respondError(.ReqParamsError);
    if (!try sync(txn.any, &before, snapshot)) return txn.respondError(.ReqParamsError);
    try txn.respond(.{});
}

fn applyQuickWear(player: *logic.PlayerStore, request: pb.CSQuickWear) !void {
    const uuid = logic.Uuid.fromInt(request.hero_guid orelse return error.InvalidHero);
    const hero_id = validHero(player, uuid) orelse return error.InvalidHero;
    const hero = player.hero.item_map.getPtr(hero_id).?;
    if (request.ornament_guids.items.len > 5) return error.InvalidSlot;
    var slots: [5]bool = @splat(false);
    for (request.ornament_guids.items) |guid| {
        const item = player.gear.item_map.get(guid) orelse return error.GearNotFound;
        const config = tables.accessory.getById(item.config_id) orelse return error.InvalidConfig;
        if (config.slot < 1 or config.slot > 5 or slots[config.slot - 1]) return error.InvalidSlot;
        slots[config.slot - 1] = true;
    }
    const soul_id = request.soulessence_guid orelse 0;
    var soul_owner: ?*logic.PlayerStore.Hero.Item = null;
    if (soul_id != 0) {
        const soul = player.soul_essence.item_map.get(soul_id) orelse return error.SoulNotFound;
        const config = tables.soulessence.getById(tables.soulessence.configId(soul_id)) orelse return error.InvalidConfig;
        const hero_config = tables.hero.getById(@intFromEnum(hero_id)).?;
        if (std.mem.findScalar(u32, config.valid_profession, 0) == null and
            std.mem.findScalar(u32, config.valid_profession, hero_config.position) == null)
            return error.WrongProfession;
        if (hero.soul_essence_id != 0) {
            const old = player.soul_essence.item_map.get(hero.soul_essence_id) orelse return error.InvalidSoulLink;
            if (old.hero_id != uuid.toInt()) return error.InvalidSoulLink;
        }
        if (soul.hero_id != 0) {
            const owner_id = validHero(player, .fromInt(soul.hero_id)) orelse return error.InvalidSoulLink;
            soul_owner = player.hero.item_map.getPtr(owner_id).?;
            if (soul_owner.?.soul_essence_id != soul_id) return error.InvalidSoulLink;
        }
    }
    if (soul_id != 0) {
        if (hero.soul_essence_id != 0) player.soul_essence.item_map.getPtr(hero.soul_essence_id).?.hero_id = 0;
        if (soul_owner) |owner| owner.soul_essence_id = 0;
        hero.soul_essence_id = soul_id;
        player.soul_essence.item_map.getPtr(soul_id).?.hero_id = uuid.toInt();
    }
    for (request.ornament_guids.items) |guid| player.gear.equip(player.id, &player.hero, hero_id, guid) catch unreachable;
}

fn packSoulModule(arena: std.mem.Allocator, player: *const logic.PlayerStore, hero: logic.PlayerStore.Hero.Item) !pb.HeroAttrModuleInfo {
    var attrs: logic.big_world.Attributes = .init(.{});
    var skills: std.ArrayList(pb.UnitSkillInfo) = .empty;
    if (player.soul_essence.item_map.get(hero.soul_essence_id)) |soul| {
        const config = tables.soulessence.getById(tables.soulessence.configId(hero.soul_essence_id)).?;
        logic.big_world.getSoulEssenceAttributes(tables.soulessence.configId(hero.soul_essence_id), soul.lv, @intFromEnum(soul.rank), &attrs);
        try skills.append(arena, .{ .skill_id = config.reishi_skill, .skill_lv = @intFromEnum(soul.stars), .skill_slot = 0, .type = 0 });
    }
    var values: std.ArrayList(pb.FightAttrOne) = try .initCapacity(arena, attrs.count());
    encoding.packFightAttrs(&attrs, &values);
    var subs: std.ArrayList(pb.HeroAttrSubModuleInfo) = try .initCapacity(arena, 1);
    subs.appendAssumeCapacity(.{ .sub_module_id = 0, .attrs = .{ .attrs = values }, .skills = .{ .skills = skills } });
    return .{ .module_type = @intFromEnum(pb.HeroAttrModuleType.HAMT_SOULESSENCE), .sub_modules = subs };
}

pub fn moveOrnament(txn: Transaction(.CSProtoMoveOrnament)) !void {
    const player = txn.any.player_store;
    const uuid: logic.Uuid = @bitCast(txn.request.hero_id orelse return txn.respondError(.ReqParamsError));
    const hero_id = validHero(player, uuid) orelse return txn.respondError(.HeroNotExist);
    const guid = txn.request.ornament_guid orelse return txn.respondError(.ReqParamsError);
    if (!player.gear.item_map.contains(guid)) return txn.respondError(.OrnamentNotExist);
    const before = captureMaxHp(player);
    const snapshot = try Snapshot.capture(txn.any);
    player.gear.equip(player.id, &player.hero, hero_id, guid) catch return txn.respondError(.ReqParamsError);
    if (!try sync(txn.any, &before, snapshot)) return txn.respondError(.ReqParamsError);
    try txn.respond(.{});
}

pub fn removeOrnament(txn: Transaction(.CSProtoRemoveOrnament)) !void {
    const player = txn.any.player_store;
    const uuid: logic.Uuid = @bitCast(txn.request.hero_id orelse return txn.respondError(.ReqParamsError));
    const hero_id = validHero(player, uuid) orelse return txn.respondError(.HeroNotExist);
    const before = captureMaxHp(player);
    const snapshot = try Snapshot.capture(txn.any);
    if (if (proto.is_jp) txn.request.remove_all orelse false else false) {
        for (1..6) |slot| player.gear.unequip(player.id, hero_id, @intCast(slot)) catch unreachable;
    } else {
        player.gear.unequip(player.id, hero_id, txn.request.type orelse return txn.respondError(.ReqParamsError)) catch return txn.respondError(.ReqParamsError);
    }
    if (!try sync(txn.any, &before, snapshot)) return txn.respondError(.ReqParamsError);
    try txn.respond(.{});
}

pub fn setLock(txn: Transaction(.CSProtoSetLockOrnament)) !void {
    const player = txn.any.player_store;
    const item = player.gear.item_map.getPtr(txn.request.guid orelse return txn.respondError(.ReqParamsError)) orelse return txn.respondError(.OrnamentNotExist);
    const old = item.locked;
    item.locked = @intFromBool(txn.request.lock orelse return txn.respondError(.ReqParamsError));
    store.player.saveGearTable(txn.any.io, player) catch |err| {
        item.locked = old;
        log.err("saving gear lock failed: {t}", .{err});
        return txn.respondError(.ReqParamsError);
    };
    try txn.any.send(.CSProtoUpdateOrnament, .{ .ornaments = try encoding.packGearBag(txn.any.arena, player), .guid = .empty, .smelt_num = 0 });
    try txn.respond(.{});
}

fn validHero(player: *logic.PlayerStore, uuid: logic.Uuid) ?logic.PlayerStore.Hero.ID {
    if (uuid.player_id != player.id.toInt() or uuid.object_type.toFightObjType() != .FO_Hero) return null;
    const id = std.enums.fromInt(logic.PlayerStore.Hero.ID, uuid.config_id) orelse return null;
    return if (player.hero.item_map.contains(id)) id else null;
}

const MaxHpMap = std.enums.EnumMap(logic.PlayerStore.Hero.ID, u32);
fn captureMaxHp(player: *logic.PlayerStore) MaxHpMap {
    var result: MaxHpMap = .init(.{});
    var it = player.hero.item_map.iterator();
    while (it.next()) |entry| result.put(entry.key, logic.big_world.getHeroMaxHp(player, entry.key));
    return result;
}

const Snapshot = struct {
    items: []const logic.PlayerStore.Gear.Item,
    heroes: logic.PlayerStore.Hero.ItemMap,
    souls: ?[]const logic.PlayerStore.SoulEssence.Item = null,

    fn capture(txn: *messaging.AnyTransaction) !Snapshot {
        return .{ .items = try txn.arena.dupe(logic.PlayerStore.Gear.Item, txn.player_store.gear.item_map.values()), .heroes = txn.player_store.hero.item_map };
    }

    fn restore(self: Snapshot, txn: *messaging.AnyTransaction) void {
        @memcpy(txn.player_store.gear.item_map.values(), self.items);
        txn.player_store.hero.item_map = self.heroes;
        if (self.souls) |souls| @memcpy(txn.player_store.soul_essence.item_map.values(), souls);
    }
};

fn sync(txn: *messaging.AnyTransaction, before: *const MaxHpMap, snapshot: Snapshot) !bool {
    const player = txn.player_store;
    var committed = false;
    errdefer if (!committed) snapshot.restore(txn);
    const endgame_loadout = try @import("jp_endgame_loadout.zig").activeSnapshot(txn);
    var heroes: std.ArrayList(pb.HeroItemInfo) = try .initCapacity(txn.arena, player.hero.item_map.count());
    var attrs: std.ArrayList(pb.HeroAttrInfo) = try .initCapacity(txn.arena, player.hero.item_map.count());
    var it = player.hero.item_map.iterator();
    while (it.next()) |entry| {
        const uuid = logic.Uuid.hero(player.id, entry.key);
        const old_max = before.get(entry.key) orelse 0;
        const new_max = logic.big_world.getHeroMaxHp(player, entry.key);
        if (old_max != new_max) entry.value.hp = @enumFromInt(if (old_max == 0) new_max else @as(u32, @intCast(@min(new_max, @as(u64, entry.value.hp.toInt()) * new_max / old_max))));
        var displayed = entry.value.*;
        if (endgame_loadout) |*view| displayed.pet_id = view.hero.item_map.get(entry.key).?.pet_id;
        heroes.appendAssumeCapacity(try encoding.packEquippedHeroItemInfo(txn.arena, player, uuid, displayed));
        var modules: std.ArrayList(pb.HeroAttrModuleInfo) = try .initCapacity(txn.arena, if (snapshot.souls != null) 2 else 1);
        modules.appendAssumeCapacity(try encoding.packGearAttrModule(txn.arena, player, uuid.toInt()));
        if (snapshot.souls != null) modules.appendAssumeCapacity(try packSoulModule(txn.arena, player, entry.value.*));
        attrs.appendAssumeCapacity(.{ .hero_guid = uuid.toInt(), .hero_conf_id = @intFromEnum(entry.key), .type = @intFromEnum(pb.FightObjType.FO_Hero), .modules = modules });
    }
    const parts: []const store.player.Part = if (snapshot.souls != null)
        &.{ .heroes, .gear, .anima }
    else
        &.{ .heroes, .gear };
    store.player.saveParts(txn.io, player, parts) catch |err| {
        snapshot.restore(txn);
        log.err("saving equipped gear failed: {t}", .{err});
        return false;
    };
    committed = true;
    if (endgame_loadout == null) {
        var active = player.hero.item_map.iterator();
        while (active.next()) |entry| txn.services.battle.setHeroResources(logic.Uuid.hero(player.id, entry.key), entry.value.hp, entry.value.sp);
    }
    try txn.send(.CSProtoUpdateOrnament, .{ .ornaments = try encoding.packGearBag(txn.arena, player), .guid = .empty, .smelt_num = 0 });
    try txn.send(.CSProtoSyncPlayerData, .{
        .heros_info = .{ .heros = heroes },
        .soulessence_infos = if (snapshot.souls != null) .{ .soulessences = try encoding.packOwnedSoulEssences(txn.arena, player) } else null,
    });
    try txn.send(.CSProtoHeroAttrInfoSync, .{ .heros = attrs });
    try @import("jp_pet_stats.zig").sync(txn);
    try txn.send(.CSProtoObjBattleInfoSync, try encoding.packObjBattleInfoSync(txn.arena, &txn.services.battle, 0));
    return true;
}

const Transaction = messaging.Transaction;
const messaging = @import("../messaging.zig");
const logic = @import("../logic.zig");
const encoding = @import("../encoding.zig");
const store = @import("../store.zig");
const proto = @import("proto");
const pb = proto.pb;
const std = @import("std");
const log = std.log.scoped(.gear);

const tables = @import("../tables.zig");
