const std = @import("std");
const proto = @import("proto");
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const store = @import("../store.zig");
const Progress = logic.PlayerStore.WorldProgress;
const messaging = @import("../messaging.zig");
const Transaction = messaging.Transaction;
const HeroId = logic.PlayerStore.Hero.ID;
const pb = proto.pb;

pub fn enter(txn: Transaction(.CSProtoHomeDormEnter), comptime world: type) !void {
    const any = txn.any;
    const services = any.services;
    if (services.jp_campaign.run != null or services.jp_campaign.returning)
        return txn.respondError(.EnterInstanceSceneFail);
    const guid = txn.request.hero_id orelse return txn.respondError(.ReqParamsError);
    const hero = ownedHero(any.player_store, guid) orelse return txn.respondError(.HeroNotExist);
    services.jp_dorm.night = false;
    if (!try begin(any, hero, world)) return txn.respondError(.HomeDormSceneConfNone);
    try txn.respond(.{});
    try world.sync(any, null);
}

fn begin(any: *messaging.AnyTransaction, hero: HeroId, comptime world: type) !bool {
    const dorm = &any.services.jp_dorm;
    const room = dorm.roomWith(hero, any.player_store.world_progress.dormStyle(@intFromEnum(hero))) orelse return false;
    const config = any.assets.world_maps.map.getPtr(room) orelse return false;
    dorm.enter(hero, room) catch return false;
    try sync(any);
    try world.reset(any, config, room, null);
    try any.send(.SCProtoHomeDormReEnterNtf, .{ .hero_id = logic.Uuid.hero(any.player_store.id, hero).toInt() });
    return true;
}

pub const ChatEntry = enum { entered, unknown, not_owned, busy, inside, unavailable };

pub fn enterFromChat(any: *messaging.AnyTransaction, text: []const u8, comptime world: type) !ChatEntry {
    const services = any.services;
    const night = std.ascii.eqlIgnoreCase(text, "night") or std.ascii.endsWithIgnoreCase(text, " night");
    const name = std.mem.trimEnd(u8, if (night) text[0 .. text.len - "night".len] else text, " ");
    const hero = if (name.len != 0) findHero(name) orelse return .unknown else controlledHero(any.player_store) orelse return .unknown;
    if (!any.player_store.hero.item_map.contains(hero)) return .not_owned;
    if (services.jp_dorm.room != null) return .inside;
    const hatred = @intFromEnum(services.battle.hatred);
    if (services.jp_campaign.run != null or services.jp_campaign.returning or
        (hatred != 0 and hatred != std.math.maxInt(u32))) return .busy;
    services.jp_dorm.night = night;
    if (!try begin(any, hero, world)) return .unavailable;
    try world.sync(any, null);
    return .entered;
}

pub fn leaveFromChat(any: *messaging.AnyTransaction, comptime world: type) !bool {
    if (!try finish(any, world)) return false;
    try world.sync(any, null);
    return true;
}

fn controlledHero(player: *const logic.PlayerStore) ?HeroId {
    const group = player.lineup.group_map.getPtrConst(.world) orelse return null;
    const hero = group.formation_controls[group.cur_formation].toHeroId() orelse return null;
    return if (tables.home_dorm_scene.indexOf(@intFromEnum(hero)) != null) hero else null;
}

fn findHero(text: []const u8) ?HeroId {
    if (std.fmt.parseInt(u32, text, 10) catch null) |id| {
        if (tables.home_dorm_scene.indexOf(id) == null) return null;
        return std.enums.fromInt(HeroId, id);
    }
    var wanted_buffer: [64]u8 = undefined;
    const wanted = plainName(&wanted_buffer, text);
    if (wanted.len < 3) return null;
    var partial: ?HeroId = null;
    var matches: usize = 0;
    for (tables.home_dorm_scene.list) |entry| {
        const hero = std.enums.fromInt(HeroId, entry.hero_id) orelse continue;
        var name_buffer: [64]u8 = undefined;
        const name = plainName(&name_buffer, tables.hero.getById(entry.hero_id).?.english_name);
        if (std.mem.eql(u8, name, wanted)) return hero;
        if (std.mem.find(u8, name, wanted) != null) {
            partial = hero;
            matches += 1;
        }
    }
    return if (matches == 1) partial else null;
}

fn plainName(buffer: *[64]u8, text: []const u8) []const u8 {
    var len: usize = 0;
    for (text) |c| {
        if (!std.ascii.isAlphanumeric(c)) continue;
        if (len == buffer.len) return "";
        buffer[len] = std.ascii.toLower(c);
        len += 1;
    }
    return buffer[0..len];
}

pub fn quit(txn: Transaction(.CSProtoHomeDormQuit), comptime world: type) !void {
    const any = txn.any;
    if (any.services.jp_dorm.room == null) return txn.respond(.{});
    if (!try finish(any, world)) return txn.respondError(.ReqParamsError);
    try txn.respond(.{});
    try world.sync(any, null);
}

fn finish(any: *messaging.AnyTransaction, comptime world: type) !bool {
    const services = any.services;
    if (services.jp_dorm.room == null) return false;
    services.jp_dorm.room = null;
    const map = services.effectiveMap(any.player_store);
    const config = any.assets.world_maps.map.getPtr(map.id) orelse return false;
    try world.reset(any, config, map.id, null);
    return true;
}

pub fn changeStyle(txn: Transaction(.CSProtoChangeHeroBackGround), comptime world: type) !void {
    const any = txn.any;
    const dorm = &any.services.jp_dorm;
    const guid = txn.request.hero_id orelse return txn.respondError(.ReqParamsError);
    const hero = ownedHero(any.player_store, guid) orelse return txn.respondError(.HeroNotExist);
    const item = txn.request.itemid orelse 0;
    const room = dorm.roomWith(hero, item) orelse return txn.respondError(.HomeDormSceneConfNone);
    const config = any.assets.world_maps.map.getPtr(room) orelse return txn.respondError(.HomeDormSceneConfNone);
    if (any.player_store.world_progress.dormStyle(@intFromEnum(hero)) != item) {
        var next = try any.player_store.world_progress.clone(any.gpa);
        defer next.deinit(any.gpa);
        try next.setDormStyle(any.gpa, @intFromEnum(hero), item);
        store.player.saveWorldProgressValue(any.io, any.player_store.id, &next) catch |err| {
            std.log.scoped(.jp_dorm).err("cannot save dorm style: {t}", .{err});
            return txn.respondError(.DB);
        };
        std.mem.swap(Progress, &any.player_store.world_progress, &next);
        try syncStyles(any);
    }

    const current = dorm.room orelse return txn.respond(.{});
    if (!(txn.request.is_change orelse false) or current.hero != hero) return txn.respond(.{});
    dorm.enter(hero, room) catch return txn.respondError(.HomeDormSceneConfNone);
    try world.reset(any, config, room, null);
    try txn.respond(.{});
    try world.sync(any, null);
}

pub fn sync(any: *messaging.AnyTransaction) !void {
    try syncStyles(any);
    try @import("jp_hero_bond.zig").syncTopics(any);
}

fn syncStyles(any: *messaging.AnyTransaction) !void {
    const player = any.player_store;
    var items: std.ArrayList(pb.CommonItem) = .empty;
    var chosen: std.ArrayList(pb.DormHeroBackGround) = .empty;
    for (tables.home_dorm_scene.list) |entry| {
        for (entry.styles) |style| try items.append(any.arena, .{ .itemid = style.item, .itemnum = 1 });
        const hero = std.enums.fromInt(HeroId, entry.hero_id) orelse continue;
        const item = player.world_progress.dormStyle(entry.hero_id);
        if (item == 0 or !player.hero.item_map.contains(hero)) continue;
        try chosen.append(any.arena, .{
            .hero_id = logic.Uuid.hero(player.id, hero).toInt(),
            .sceneid = entry.roomFor(item, false),
            .night_sceneid = entry.roomFor(item, true),
            .itemid = item,
        });
    }
    try any.send(.CSProtoHomeSync, .{ .dorm = .{
        .hero_pajamas = .empty,
        .back_ground_scene = .{ .rewards = items },
        .hero_back_ground = chosen,
    } });
}

fn ownedHero(player: *const logic.PlayerStore, guid: u64) ?HeroId {
    const id = std.enums.fromInt(HeroId, logic.Uuid.fromInt(guid).config_id) orelse return null;
    if (logic.Uuid.hero(player.id, id).toInt() != guid or !player.hero.item_map.contains(id)) return null;
    return id;
}
