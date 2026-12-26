battle: Battle,
jp_summons: JpSummons,
jp_bullets: JpBullets,
jp_shields: JpShields,
jp_weakness: JpWeakness,
jp_time: JpCombatTime,
jp_joint_strike: ?JointStrike,
jp_joint_strike_sequence: ?u32,
jp_pet_skill_fail_sequence: ?u32,
jp_mount_action_sequence: ?u32,
jp_hero_elements: std.EnumArray(logic.PlayerStore.Hero.ID, ?HeroElements),
jp_campaign: Campaign.Session,
jp_dorm: Dorm.Session,
jp_endgame: @import("jp_endgame.zig").Session,
world_objects: std.AutoHashMapUnmanaged(u64, WorldObject),
session: PlayerSessions.Claim,
account: Account.OpenID,
jp_gacha_targets: [tables.gacha.list.len]u32,

pub fn init(registry: *PlayerSessions) Services {
    return .{
        .battle = .init,
        .jp_summons = .init,
        .jp_bullets = .{},
        .jp_shields = .init,
        .jp_weakness = .{},
        .jp_time = .{},
        .jp_joint_strike = null,
        .jp_joint_strike_sequence = null,
        .jp_pet_skill_fail_sequence = null,
        .jp_mount_action_sequence = null,
        .jp_hero_elements = .initFill(null),
        .jp_campaign = .{},
        .jp_dorm = .{},
        .jp_endgame = .{},
        .world_objects = .empty,
        .session = .{ .registry = registry },
        .account = .constant(""),
        .jp_gacha_targets = @splat(0),
    };
}

pub fn deinit(services: *Services, gpa: Allocator, io: std.Io) void {
    services.battle.deinit(gpa);
    services.jp_summons.deinit(gpa);
    services.jp_bullets.deinit(gpa);
    services.jp_shields.deinit(gpa);
    services.jp_weakness.deinit(gpa);
    services.world_objects.deinit(gpa);
    services.session.release(io);
}

pub const Battle = @import("Services/Battle.zig");
pub const JpSummons = @import("Services/JpSummons.zig");
pub const JpBullets = @import("Services/JpBullets.zig");
pub const JpShields = @import("Services/JpShields.zig");
pub const JpWeakness = @import("Services/JpWeakness.zig");
pub const JpCombatTime = @import("Services/JpCombatTime.zig");
pub const Campaign = @import("jp_campaign.zig");
pub const Dorm = @import("jp_dorm.zig");

pub const HeroElements = struct {
    request_sequence: u32,
    grade: logic.PlayerStore.Hero.Grade,
};

pub const WorldObject = struct {
    task_id: u32 = 0,
    play_id: u32 = 0,
};

pub const JointStrike = struct {
    hero: u64,
    target: u64,
};

pub fn clearCombatTransients(services: *Services) void {
    services.jp_summons.clear();
    services.jp_bullets.clear();
    services.jp_shields.clear();
    services.jp_weakness.clear();
    services.jp_joint_strike = null;
    services.jp_hero_elements = .initFill(null);
}

pub fn hasPublishedEnemyGroup(services: *const Services, group: logic.Uuid) bool {
    if (services.world_objects.contains(group.toInt())) return true;
    if (group.config_id != 0) return false;
    var published = services.world_objects.keyIterator();
    while (published.next()) |guid| {
        if (logic.Uuid.fromInt(guid.*).sameEnemyGroup(group)) return true;
    }
    return false;
}

pub fn ownsJpCombatSource(services: *Services, player_id: u32, guid: u64) bool {
    if (services.battle.hasActivePet(guid)) return true;
    const uuid = logic.Uuid.fromInt(guid);
    const kind = uuid.object_type.toFightObjType() orelse return false;
    if (uuid.isWorldEnemy()) {
        return services.world_objects.contains(guid) and services.battle.isEngagedEnemyAlive(uuid);
    }
    if (uuid.player_id != player_id) return false;
    return switch (kind) {
        .FO_Hero => services.battle.isAlive(uuid),
        .FightObjType_FOSummoner => services.jp_summons.isActive(guid),
        else => false,
    };
}

pub fn effectiveMap(services: *Services, player: *@import("PlayerStore.zig")) *@import("PlayerStore/World.zig").Map {
    if (services.jp_campaign.run) |*run| {
        if (run.entered) return &run.map;
    }
    if (services.jp_dorm.room) |*room| return &room.map;
    return player.world.maps.getPtr(player.world.attrs.active_kind).?;
}

const Allocator = std.mem.Allocator;
const logic = @import("../logic.zig");
const PlayerSessions = @import("../PlayerSessions.zig");
const Account = @import("../store/Account.zig");
const tables = @import("../tables.zig");

const std = @import("std");
const Services = @This();
