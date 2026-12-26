const std = @import("std");
const pb = @import("proto").pb;
const logic = @import("../logic.zig");
const tables = @import("../tables.zig");
const endgame = @import("../logic/jp_endgame.zig");
const campaign = @import("../logic/jp_campaign.zig");
const messaging = @import("../messaging.zig");
const AnyTransaction = messaging.AnyTransaction;
const Transaction = messaging.Transaction;
const stage_run = @import("jp_endgame_stage.zig");
const mode: pb.AbyssModeType = .AbyssModeType_AbyssModeRotation;

pub fn isActive(txn: *AnyTransaction) bool {
    const run = txn.services.jp_campaign.run orelse return false;
    return endgame.isEndgame(run.entry);
}

pub fn globalView(txn: *AnyTransaction) pb.SCAbyssGlobalView {
    const stars = @import("jp_endgame_requests.zig").totalStars(&txn.player_store.world_progress);
    return .{
        .rotation_id = endgame.rotation_id,
        .rotation_mode_end_time = endgame.endTime(txn.time.toSeconds()),
        .cur_level = (txn.services.jp_endgame.level orelse endgame.first_level) - endgame.first_level + 1,
        .total_star = stars,
        .inherit_notify_flag = false,
        .mode = mode,
    };
}

pub fn sendData(txn: *AnyTransaction) !void {
    var levels: std.ArrayList(pb.AbyssLevelInfo) = .empty;
    var three_star_floors: u32 = 0;
    const saved = @import("jp_endgame_requests.zig");
    for (0..endgame.level_count) |index| {
        const info = saved.levelInfo(&txn.player_store.world_progress, endgame.first_level + @as(u32, @intCast(index)));
        if (info.star_num == 3) three_star_floors += 1;
        try levels.append(txn.arena, info);
    }
    const view = globalView(txn);
    var newer: std.ArrayList(pb.AbyssLevelInfo) = try .initCapacity(txn.arena, 7);
    var persistent: std.ArrayList(pb.AbyssLevelInfo) = try .initCapacity(txn.arena, 7);
    for (0..7) |index| {
        newer.appendAssumeCapacity(.{ .cur_level = 10001 + @as(u32, @intCast(index)), .star_num = 0, .passed = false, .pass_level_reward_flag = false });
        persistent.appendAssumeCapacity(.{ .cur_level = 20001 + @as(u32, @intCast(index)), .star_num = 0, .passed = false, .pass_level_reward_flag = false });
    }
    try txn.send(.SCProtoAbyssData, .{
        .newer_mode_info = newer,
        .persistent_mode_info = persistent,
        .rotation_mode_info = levels,
        .rotation_star_reward_info = try saved.starRewardInfo(txn.arena, &txn.player_store.world_progress),
        .newer_star_reward_info = .{},
        .persistent_star_reward_info = .{},
        .rotation_id = endgame.rotation_id,
        .rotation_mode_end_time = view.rotation_mode_end_time,
        .max_rotation_3star_count = three_star_floors,
        .inherit_notify_flag = false,
        .last_challenge_mode = mode,
    });
    const encoding = @import("../encoding.zig");
    var heroes: std.ArrayList(pb.HeroItemInfo) = .empty;
    var effective = try @import("jp_endgame_loadout.zig").activeSnapshot(txn);
    const player = if (effective) |*snapshot| snapshot else txn.player_store;
    const pets = try encoding.packOwnedPets(txn.arena, player);
    var it = player.hero.item_map.iterator();
    while (it.next()) |item| {
        const hidden_avatar: u32 = switch (player.basic_info.sex) {
            .female => tables.game.avatar_hero_id_male,
            .male => tables.game.avatar_hero_id_female,
        };
        if (@intFromEnum(item.key) == hidden_avatar) continue;
        try heroes.append(txn.arena, try encoding.packEquippedHeroItemInfo(txn.arena, player, .hero(player.id, item.key), item.value.*));
    }
    try txn.send(.CSProtoAbyssHeroInfoSync, .{ .heros = heroes, .pets = pets });
}

pub fn challenge(txn: Transaction(.CSProtoAbyssChallenge)) !void {
    const level = txn.request.abyss_level orelse return txn.respondError(.AbyssInvalidLevel);
    if (txn.request.mode != mode or !endgame.hasLevel(level))
        return txn.respondError(.AbyssInvalidLevel);
    if (!campaign.canStart(txn.any.services, txn.any.player_store)) return txn.respondError(.CannotEnterBattle);
    if (txn.request.challenge_list.items.len != 2) return txn.respondError(.AbyssNoChallengeList);
    var teams: [2]endgame.Team = .{ .{}, .{} };
    for (txn.request.challenge_list.items, 0..) |node, team_index| {
        const stage = &endgame.halves(level)[team_index];
        if (node.dungeon_id != stage.entry.dungeon_id) return txn.respondError(.AbyssInvalidDungeonID);
        const config = txn.any.assets.world_maps.map.getPtr(stage.entry.map_id) orelse return txn.respondError(.DungeonHasNotScene);
        if (!campaign.validEncounter(&stage.entry, config)) return txn.respondError(.DungeonHasNotScene);
        if (node.heros.items.len == 0 or node.heros.items.len > teams[team_index].party.len)
            return txn.respondError(.AbyssHeroNumLimit);
        const buff = node.buff_id orelse endgame.buffs(level).choices[0];
        if (endgame.buffs(level).heroBuff(buff) == null) return txn.respondError(.ReqParamsError);
        teams[team_index].buff_id = buff;
        for (node.heros.items, 0..) |unit, index| {
            const wear = unit.hero orelse return txn.respondError(.AbyssHeroEmpty);
            const raw = wear.hero_guid orelse return txn.respondError(.AbyssHeroEmpty);
            const uuid = logic.Uuid.fromInt(raw);
            if (uuid.player_id != txn.any.player_store.id.toInt() or uuid.object_type.toFightObjType() != .FO_Hero)
                return txn.respondError(.HeroNotExist);
            const id = std.enums.fromInt(tables.hero.Id, uuid.config_id) orelse return txn.respondError(.HeroNotExist);
            const hero = txn.any.player_store.hero.item_map.get(id) orelse return txn.respondError(.HeroNotExist);
            _ = hero;
            const pet = wear.pet_guid orelse 0;
            if (!@import("../logic/jp_endgame_loadout.zig").isOwnedPet(txn.any.player_store, pet))
                return txn.respondError(.AbyssInvalidTroop);
            const pos = logic.PlayerStore.Lineup.Formation.HeroPos.fromHeroId(id);
            for (teams) |team| if (std.mem.indexOfScalar(logic.PlayerStore.Lineup.Formation.HeroPos, &team.party, pos) != null)
                return txn.respondError(.AbyssHeroRepeated);
            if (pet != 0) for (teams) |team| {
                if (std.mem.indexOfScalar(u64, &team.pets, pet) != null)
                    return txn.respondError(.AbyssPetRepeated);
            };
            teams[team_index].party[index] = pos;
            teams[team_index].pets[index] = pet;
            if (teams[team_index].control == 0) teams[team_index].control = raw;
        }
        if (node.control) |raw| {
            for (teams[team_index].party) |pos| {
                if (pos.toHeroId()) |id| if (logic.Uuid.hero(txn.any.player_store.id, id).toInt() == raw) break;
            } else return txn.respondError(.AbyssInvalidTroop);
            teams[team_index].control = raw;
        }
    }
    const state = &txn.any.services.jp_endgame;
    state.* = .{ .level = level };
    state.teams = teams;
    state.team_index = 0;
    state.elapsed_seconds = 0;
    state.deaths = 0;
    try txn.respond(.{});
    try start(txn.any, false);
}

fn start(txn: *AnyTransaction, is_retry: bool) !void {
    const state = &txn.services.jp_endgame;
    const team = state.teams[state.team_index];
    try stage_run.start(txn, state.entry(), is_retry, team.party, team.control, team.pets);
}

pub fn sendStage(txn: *AnyTransaction, is_retry: bool) !void {
    const state = &txn.services.jp_endgame;
    var challenges: std.ArrayList(pb.AbyssChallengeNode) = .empty;
    for (state.teams, 0..) |team, team_index| {
        var heroes: std.ArrayList(pb.AbyssHeroUnit) = .empty;
        for (team.party, 0..) |pos, index| if (pos.toHeroId()) |id| {
            const hero = txn.player_store.hero.item_map.get(id).?;
            try heroes.append(txn.arena, .{
                .index = @intCast(index + 1),
                .hero = .{ .hero_guid = logic.Uuid.hero(txn.player_store.id, id).toInt(), .pet_guid = team.pets[index] },
                .hero_level = hero.lv.toInt(),
                .hp = state.hero_hp[team_index][index],
                .pet_hp = state.pet_hp[team_index][index],
            });
        };
        try challenges.append(txn.arena, .{
            .dungeon_id = endgame.halves(state.level.?)[team_index].entry.dungeon_id,
            .control = team.control,
            .heros = heroes,
            .buff_id = team.buff_id,
            .win = state.half_seconds[team_index] != null,
            .battle_time = state.half_seconds[team_index],
            .dead_hero_num = state.half_deaths[team_index],
        });
    }
    try txn.send(.SCProtoAbyssLevelInfoUpdate, .{
        .mode = mode,
        .level_info = .{ .cur_level = state.level, .challenge_list = challenges },
    });
    try txn.send(.SCProtoAbyssDungeonInfoSync, .{
        .dungeon_id = state.entry().dungeon_id,
        .abyss_level = state.level,
        .total_battle_time = state.elapsed_seconds,
        .is_retry = is_retry,
    });
    try campaignSync(txn, null, .CST_START);
    var buffs = [_]u32{endgame.buffs(state.level.?).monsters};
    try txn.send(.SCProtoAbyssDungeonMonsterBuffSync, .{ .buff_ids = .{ .items = &buffs, .capacity = buffs.len } });
}

fn campaignSync(txn: *AnyTransaction, real_start: ?u32, status: pb.CampaignStatusType) !void {
    const run = txn.services.jp_campaign.run.?;
    var scenes = [_]pb.CampaignSceneData{.{ .scene_id = run.entry.scene_id, .scene_status = if (run.outcome == null) .CSST_NORMAL else .CSST_FINISH }};
    try txn.send(.CSProtoCampaignInfoSync, .{
        .start_time = run.startsAtSeconds(),
        .real_start_time = real_start,
        .status = status,
        .cur_scene_id = run.entry.scene_id,
        .dungeon_id = run.entry.dungeon_id,
        .dungeon_instance_id = run.instance_id,
        .scene_datas = .{ .items = &scenes, .capacity = scenes.len },
    });
}

pub fn realStart(txn: Transaction(.CSProtoAbyssChallengeRealStart)) !void {
    try txn.respond(.{});
    const run = &txn.any.services.jp_campaign.run.?;
    if (!run.acceptsStart() or run.real_start_seconds != null) return;
    @import("jp_endgame_stage.zig").startBattle(txn.any);
    run.real_start_seconds = @intCast(txn.any.time.toSeconds());
    try campaignSync(txn.any, run.real_start_seconds, .CST_START);
    try publishWave(txn.any);
}

pub fn publishWave(txn: *AnyTransaction) !void {
    if (!isActive(txn)) return;
    const run = &txn.services.jp_campaign.run.?;
    if (!run.entered or !run.light_complete or run.battle_started_ms == null or
        run.outcome != null or run.current_wave >= run.entry.waves.len or run.published_wave == run.current_wave) return;
    const wave = run.entry.waves[run.current_wave];
    const group = logic.Uuid.monster(wave.point_id, 0);
    try txn.services.battle.instantiateEnemyGroup(txn.gpa, group);
    try txn.services.world_objects.ensureUnusedCapacity(txn.gpa, @intCast(wave.pack_ids.len));
    for (0..wave.pack_ids.len) |index| {
        const guid = logic.Uuid.monster(wave.point_id, @intCast(index)).toInt();
        if (txn.services.world_objects.contains(guid)) continue;
        const info = try @import("jp_world.zig").appearance(txn, guid, .{}) orelse return;
        try txn.send(.SCProtoObjAppearNtf, info);
        txn.services.world_objects.putAssumeCapacity(guid, .{});
    }
    run.published_wave = run.current_wave;
    std.log.scoped(.jp_endgame).info("published dungeon {d} wave {d}: point {d}, {d} actors", .{
        run.entry.dungeon_id, run.current_wave + 1, wave.point_id, wave.pack_ids.len,
    });
}

pub fn retry(txn: Transaction(.CSProtoAbyssChallengeRetry)) !void {
    const run = txn.any.services.jp_campaign.run orelse return txn.respondError(.DungeonNotIn);
    if (!run.entered or !run.scene_ready) return txn.respondError(.DungeonNotIn);
    txn.any.services.jp_endgame.retryHalf();
    try txn.respond(.{});
    try stage_run.leaveForTransition(txn.any);
    try start(txn.any, true);
}

pub fn next(txn: Transaction(.CSProtoAbyssChallengeNext)) !void {
    const run = txn.any.services.jp_campaign.run.?;
    if (run.outcome != .victory) return txn.respondError(.CannotEnterBattle);
    const state = &txn.any.services.jp_endgame;
    if (state.team_index != 0) return txn.respondError(.AbyssInvalidChallengeLevel);
    try txn.respond(.{});
    try stage_run.leaveForTransition(txn.any);
    state.team_index = 1;
    try start(txn.any, false);
}

pub fn reset(txn: Transaction(.CSProtoAbyssChallengeReset)) !void {
    if (txn.request.mode != mode or txn.request.abyss_level != txn.any.services.jp_endgame.level)
        return txn.respondError(.AbyssInvalidLevel);
    try txn.respond(.{});
    try stage_run.leave(txn.any);
    txn.any.services.jp_endgame = .{};
    try sendData(txn.any);
}

pub fn observeOutcome(txn: *AnyTransaction) !void {
    if (!isActive(txn)) return;
    const run = &txn.services.jp_campaign.run.?;
    if (!run.entered or run.outcome != null or run.battle_started_ms == null) return;
    while (run.reported_wave_count < run.current_wave) {
        var objects: [1]pb.WorldObj = undefined;
        const update = endgame.lightState(txn.player_store.id.toInt(), run.entry, true, &objects);
        objects[0].obj_id = run.entry.waves[run.reported_wave_count].point_id;
        try txn.send(.CSProtoWorldMapSync, update);
        run.reported_wave_count += 1;
    }
    try publishWave(txn);
    const now = @import("jp_endgame_stage.zig").battleTime(txn);
    const timeout = now >= run.deadline().?;
    const party = run.endgame_party.?;
    var wiped = true;
    var deaths: u32 = 0;
    for (party) |pos| if (pos.toHeroId()) |id| {
        if (txn.services.battle.isAlive(.hero(txn.player_store.id, id))) wiped = false else deaths += 1;
    };
    if (!timeout and !wiped and !run.boss_defeated) return;
    const won = !timeout and !wiped and run.boss_defeated;
    const seconds: u32 = @intCast(@min(600, (now -| run.battle_started_ms.?) / 1000));
    const state = &txn.services.jp_endgame;
    const total = state.elapsed_seconds + seconds;
    if (won and state.team_index == 1)
        try @import("jp_endgame_requests.zig").recordClear(txn, state.level.?, total);
    run.outcome = if (won) .victory else .defeat;
    run.settled_at_ms = now;
    if (won) {
        state.settleHalf(seconds, deaths);
    }
    const remaining = try snapshotHp(txn);
    try campaignSync(txn, run.real_start_seconds, if (won) .CST_WIN else .CST_LOSE);
    try txn.send(.CSProtoAbyssDungeonEndSync, .{
        .type = @intFromEnum(mode),
        .state = if (won) .CST_WIN else .CST_LOSE,
        .star = if (won and state.team_index == 1) (@as(u32, 1) << @intCast(endgame.Session.stars(total))) - 1 else 0,
        .cost_time = seconds,
        .total_cost_time = total,
        .last_dungeon = state.team_index == 1,
        .heros = remaining,
        .task_tags_list = try conditionResults(txn.arena, if (won and state.team_index == 1) endgame.Session.stars(total) else 0),
    });
    if (won and state.team_index == 1) try sendData(txn);
}

fn conditionResults(arena: std.mem.Allocator, earned: u32) !std.ArrayList(pb.ChallengeTaskNode) {
    var tags: std.ArrayList(pb.ChallengeTaskNode) = try .initCapacity(arena, 3);
    for (0..3) |index| tags.appendAssumeCapacity(.{
        .status = if (index < earned) .ChallengeTaskStatus_ChallengeTaskStatusCompleted else .ChallengeTaskStatus_ChallengeTaskStatusFailed,
    });
    return tags;
}

fn snapshotHp(txn: *AnyTransaction) !std.ArrayList(pb.AbyssHeroUnitHP) {
    var effective = try @import("jp_endgame_loadout.zig").activeSnapshot(txn);
    const player = if (effective) |*view| view else txn.player_store;
    const state = &txn.services.jp_endgame;
    const battle = &txn.services.battle;
    const objects = battle.objects.slice();
    var result: std.ArrayList(pb.AbyssHeroUnitHP) = .empty;
    for (state.teams[state.team_index].party, 0..) |pos, slot| {
        const id = pos.toHeroId() orelse continue;
        const uuid = logic.Uuid.hero(txn.player_store.id, id);
        var hp: u32 = 0;
        const maximum = @import("../logic/big_world.zig").getHeroMaxHp(player, id) / 10000;
        for (objects.items(.uuid), objects.items(.hp), objects.items(.state)) |actor_id, health, status| {
            if (status != .free and actor_id.toInt() == uuid.toInt()) {
                hp = if (maximum == 0) 0 else @intCast(@min(10000, @as(u64, health.toInt()) * 10000 / maximum));
                break;
            }
        }
        const pet_id = state.teams[state.team_index].pets[slot];
        var pet_hp: u32 = if (pet_id == 0) 0 else 10000;
        for (battle.pet_resources) |entry| if (entry) |pet| {
            if (pet.guid == pet_id and pet.max_hp != 0)
                pet_hp = @intCast(@min(10000, @as(u64, pet.hp.toInt()) * 10000 / pet.max_hp));
        };
        state.hero_hp[state.team_index][slot] = hp;
        state.pet_hp[state.team_index][slot] = pet_hp;
        try result.append(txn.arena, .{
            .index = @intCast(slot + 1),
            .hero = .{ .hero_guid = uuid.toInt(), .pet_guid = pet_id },
            .hp = hp,
            .pet_hp = pet_hp,
        });
    }
    return result;
}
