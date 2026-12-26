const std = @import("std");
const pb = @import("proto").pb;
const logic = @import("../logic.zig");
const pet_combat = @import("../logic/jp_pet_combat.zig");
const AnyTransaction = @import("../messaging.zig").AnyTransaction;
const Run = @import("../logic/jp_campaign.zig").Session.Run;

pub fn sync(txn: *AnyTransaction, run: *const Run, phase: pb.MultiCampaignStatus) !void {
    try txn.send(.CSProtoCurMultiCampaignInfoSync, .{
        .dungeon_id = run.entry.dungeon_id,
        .status = phase,
        .start_time = run.startsAtSeconds(),
        .dungeon_scene_id = run.entry.scene_id,
        .map_id = run.entry.map_id,
        .dungeon_player_num = 1,
        .clearance_time = if (run.outcome == .victory) run.settled_at_ms.? -| run.started_at_ms else null,
        .reward_claimed_num = 0,
    });
}

pub fn roster(txn: *AnyTransaction, run: *const Run) !void {
    const player = txn.player_store;
    const pid = player.id.toInt();
    const world = player.lineup.group_map.getPtr(.world).?;
    const formation = world.cur_formation;
    const control = world.formation_controls[formation].toHeroId();
    var heroes: std.ArrayList(pb.TeamV2Hero) = .empty;
    for (world.formation_heros[formation]) |pos| {
        const id = pos.toHeroId() orelse continue;
        const hero = player.hero.item_map.get(id) orelse continue;
        const pet_id: logic.PlayerStore.Pet.ID = @bitCast(hero.pet_id);
        const pet_info: ?pb.TeamV2Pet = pet: {
            const pet = player.pet.available(pet_id) orelse break :pet null;
            if (pet_combat.boundHero(player, pet_id, pet) != id) break :pet null;
            break :pet .{ .pet_id = pet_id.config_id, .level = @intFromEnum(pet.lv) };
        };
        try heroes.append(txn.arena, .{
            .hero_id = @intFromEnum(id),
            .hero_level = hero.lv.toInt(),
            .hero_skin_id = player.hero.skinOf(id),
            .pet = pet_info,
        });
    }

    var members_buffer: [1]pb.InitMapMember = undefined;
    var members: std.ArrayList(pb.InitMapMember) = .initBuffer(&members_buffer);
    members.appendAssumeCapacity(.{
        .pid = pid,
        .data = .{
            .name = player.basic_info.name.view(),
            .lv = player.basic_info.level.toInt(),
            .group = .{ .control_hero = if (control) |id| @intFromEnum(id) else null, .hero_list = heroes },
        },
    });
    var statuses_buffer: [1]pb.MultiCampaignPlayerStatus = undefined;
    var statuses: std.ArrayList(pb.MultiCampaignPlayerStatus) = .initBuffer(&statuses_buffer);
    statuses.appendAssumeCapacity(.{ .player_id = pid, .status = .MultiCampaignPlayerStatusType_McpsInit });
    try txn.send(.CSProtoMultiCampaignBaseInfoSync, .{
        .player_list = members,
        .player_status_list = statuses,
        .dungeon_id = run.entry.dungeon_id,
        .dungeon_scene_id = run.entry.scene_id,
    });
}

pub fn status(run: *const Run) pb.MultiCampaignStatus {
    return if (run.outcome) |outcome| switch (outcome) {
        .victory => .MCST_WIN,
        .defeat => .MCST_LOSE,
    } else .MCST_START;
}

pub fn filterWaveHits(txn: *AnyTransaction, report: *const pb.BattleInfoReduce) !pb.BattleInfoReduce {
    const run = if (txn.services.jp_campaign.run) |*active| active else return report.*;
    if (run.entry.waves.len == 0) return report.*;
    var filtered = report.*;
    for (report.battle_info.items, 0..) |info, index| {
        if (acceptsReportRow(run, report, info)) continue;
        filtered.battle_info = try .initCapacity(txn.arena, report.battle_info.items.len - 1);
        try filtered.battle_info.appendSlice(txn.arena, report.battle_info.items[0..index]);
        for (report.battle_info.items[index + 1 ..]) |later| {
            if (acceptsReportRow(run, report, later)) filtered.battle_info.appendAssumeCapacity(later);
        }
        break;
    }
    return filtered;
}

fn acceptsReportRow(run: *const Run, report: *const pb.BattleInfoReduce, info: pb.BattleInfoData) bool {
    const hit = info.hurt_info orelse return true;
    const index = hit.tar_id orelse return true;
    if (index == 0 or index > report.uint64_dic.items.len) return true;
    return run.acceptsHit(logic.Uuid.fromInt(report.uint64_dic.items[index - 1]));
}

pub fn observeOutcome(txn: *AnyTransaction) !void {
    try @import("jp_endgame_flow.zig").observeOutcome(txn);
    const run = if (txn.services.jp_campaign.run) |*active| active else return;
    const battle = &txn.services.battle;
    if (run.entry.mode != .solo_material or !run.entered or run.outcome != null or
        battle.dungeon_id != run.entry.dungeon_id) return;
    const now_ms: u64 = @intCast(txn.time.toMilliseconds());
    const outcome = run.materialOutcome(now_ms, partyDefeated(txn.player_store, battle)) orelse return;
    run.outcome = outcome;
    run.settled_at_ms = now_ms;
    try sync(txn, run, status(run));
}

fn partyDefeated(player: *const logic.PlayerStore, battle: *const logic.Services.Battle) bool {
    const world = player.lineup.group_map.getPtrConst(.world) orelse return false;
    const rows = battle.objects.slice();
    var saw_hero = false;
    for (world.formation_heros[world.cur_formation]) |pos| {
        const hero_id = pos.toHeroId() orelse continue;
        const hero = logic.Uuid.hero(player.id, hero_id);
        const hp = lookup: for (rows.items(.uuid), rows.items(.hp), rows.items(.state)) |id, hp, state| {
            if (id.toInt() == hero.toInt() and state != .free) break :lookup hp;
        } else return false;
        if (hp.aliveState() != .dead) return false;
        saw_hero = true;
    }
    return saw_hero;
}
