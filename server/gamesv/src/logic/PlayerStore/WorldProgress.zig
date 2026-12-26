const std = @import("std");
const grades = @import("../jp_hero_grade.zig");
const starsoul = @import("../jp_pet_starsoul.zig");
const genes = @import("../jp_pet_genes.zig");
const innates = @import("../jp_pet_innates.zig");
const potential = @import("../jp_pet_potential.zig");
const catalog = @import("../jp_pet_catalog.zig");
const mount_actions = @import("../jp_mount_actions.zig");
const hero_favor = @import("../jp_hero_favor.zig");
const hero_bond = @import("../jp_hero_bond.zig");
const dorm_scenes = @import("../../tables.zig").home_dorm_scene;
const hero_talents = @import("../jp_hero_talents.zig");
const endgame_rewards = @import("../jp_endgame_rewards.zig");
const Uuid = @import("../../logic.zig").Uuid;
const Allocator = std.mem.Allocator;
const WorldProgress = @This();
const keys = @import("WorldProgressKeys.zig");
const pets = @import("WorldProgressPets.zig");
const petRecord = pets.petRecord;
const decodePetFavor = pets.decodePetFavor;
const max_gene_ordinal = pets.max_gene_ordinal;

entries: Entries,

pub const Entries = std.array_hash_map.Auto(u64, Entry);
pub const init: WorldProgress = .{ .entries = .empty };

pub const Entry = struct {
    count: u32 = 0,
    step: u32 = 0,
    complete: u8 = 0,
};

pub const Reward = struct {
    item_type: u32,
    item_id: u32,
    count: u32,
};

pub const profile_dress_type: u32 = 26;
pub const gold_type: u32 = 10;
pub const gold_id: u32 = 2;

pub fn deinit(self: *WorldProgress, gpa: Allocator) void {
    self.entries.deinit(gpa);
}

pub fn clone(self: *const WorldProgress, gpa: Allocator) Allocator.Error!WorldProgress {
    return .{ .entries = try self.entries.clone(gpa) };
}

pub fn object(self: *const WorldProgress, map_id: u32, point_id: u32) Entry {
    if (map_id == 0 or map_id >= keys.lowest_reserved_group) return .{};
    return self.entries.get(keys.keyFromParts(map_id, point_id)) orelse .{};
}

pub fn itemCount(self: *const WorldProgress, item_type: u32, item_id: u32) u32 {
    if (item_type >= keys.namespace_bit) return 0;
    const entry = self.entries.get(keys.inventory_flag | keys.keyFromParts(item_type, item_id)) orelse return 0;
    return entry.count;
}

pub fn inventoryItem(key: u64, entry: Entry) ?Reward {
    if (key & keys.inventory_flag == 0) return null;
    return .{
        .item_type = @truncate((key & ~keys.inventory_flag) >> 32),
        .item_id = @truncate(key),
        .count = entry.count,
    };
}

pub fn validate(self: *const WorldProgress) error{InvalidFormat}!void {
    for (self.entries.keys(), self.entries.values(), 0..) |key, entry, index| {
        const id: u32 = @truncate(key);
        const group: u32 = @truncate((key & ~keys.inventory_flag) >> 32);
        if (key & keys.inventory_flag == 0 and group == keys.endgame_clear_group) {
            if ((endgame_rewards.row(id) == null and !endgame_rewards.isPast(id)) or entry.count > endgame_rewards.max_clear_seconds or
                entry.step != 0 or (entry.complete != 1 and entry.complete != 2)) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.endgame_star_reward_group) {
            if (entry.count != 0 or entry.step != 0 or entry.complete != 1) return error.InvalidFormat;
            if (endgame_rewards.isPast(id)) continue;
            const row = endgame_rewards.row(id) orelse return error.InvalidFormat;
            if (self.endgameTotalStars() < row.star_requirement) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.hero_rune_group) {
            if (entry.count == 0 or entry.count > hero_talents.all_runes or entry.complete != 1 or
                hero_talents.get(id, entry.step) == null) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.hero_favor_group) {
            const state: hero_favor.State = .{ .level = entry.complete, .exp = entry.count };
            if (!hero_favor.supports(id) or entry.step == 0 or !state.valid() or
                std.meta.eql(state, hero_favor.State{})) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.hero_gift_group) {
            if (!hero_favor.supports(id) or entry.count == 0 or entry.count > hero_bond.daily_limit or entry.step == 0 or
                entry.complete != 1) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.hero_topic_group) {
            if (!hero_favor.supports(id) or entry.count != 0 or entry.step == 0 or entry.complete != 1) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.hero_favor_claim_group) {
            if (!hero_favor.supports(id) or entry.count == 0 or entry.count & ~@as(u32, hero_bond.rewardLevels(id)) != 0 or
                entry.step != 0 or entry.complete != 1) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.dorm_style_group) {
            const standard = entry.count == 0 and entry.step == 1 and ownDormStyle(id) != 0;
            const own = dormHasStyle(id, entry.count) and entry.step == 0;
            if ((!standard and !own) or entry.complete != 1) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.pet_innate_group) {
            const identity = self.entries.get(keys.keyFromParts(keys.pet_gene_identity_group, id)) orelse return error.InvalidFormat;
            if (entry.step != 0 or entry.complete != 1 or !innates.legal(identity.count, entry.count)) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.pet_mount_satiety_group) {
            const identity = self.entries.get(keys.keyFromParts(keys.pet_gene_identity_group, id)) orelse return error.InvalidFormat;
            if (entry.count >= mount_actions.max_balance or entry.step != 0 or entry.complete != 1 or
                mount_actions.cost(identity.count, .jump) == null) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.pet_catalog_claim_group) {
            if (entry.count != 0 or entry.step != 0 or entry.complete <= 1 or entry.complete > catalog.max_level or
                catalog.indexOf(id) == null) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.pet_favor_fruit_group) {
            if (id == 0 or entry.count == 0 or entry.count > std.math.maxInt(u16) or entry.step != 0 or entry.complete != 1 or
                !self.entries.contains(keys.keyFromParts(keys.pet_favor_identity_group, id))) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.pet_gene_identity_group) {
            const guid = keys.keyFromParts(entry.step, entry.count);
            if (id == 0 or id > max_gene_ordinal or entry.count == 0 or entry.complete != 1 or
                self.petRecord(keys.pet_gene_identity_group, guid) != id) return error.InvalidFormat;
            const loadout = self.petGenes(guid);
            for (loadout, 0..) |gene, slot_index| {
                if (gene != 0 and std.mem.indexOfScalar(u32, loadout[0..slot_index], gene) != null) return error.InvalidFormat;
            }
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.pet_gene_state_group) {
            const owner = id / genes.slot_count;
            if (!self.entries.contains(keys.keyFromParts(keys.pet_gene_identity_group, owner)) or
                genes.gene(entry.count) == null or entry.step != 0 or entry.complete != 1) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.pet_potential_group) {
            const owner = id / genes.slot_count;
            if (!self.entries.contains(keys.keyFromParts(keys.pet_gene_identity_group, owner)) or
                id % genes.slot_count >= potential.definitions.len or entry.count != 0 or entry.step != 0 or
                entry.complete <= 1 or entry.complete > potential.max_level) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.pet_favor_identity_group) {
            const state = self.entries.get(keys.keyFromParts(keys.pet_favor_state_group, id)) orelse return error.InvalidFormat;
            if (id == 0 or entry.count == 0 or state.complete > 1 or !self.decodePetFavor(id, entry, state).valid()) return error.InvalidFormat;
            const guid = keys.keyFromParts(entry.step, entry.count);
            if (self.petRecord(keys.pet_favor_identity_group, guid) != id) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.pet_favor_state_group) {
            if (!self.entries.contains(keys.keyFromParts(keys.pet_favor_identity_group, id))) return error.InvalidFormat;
            continue;
        }
        if (key & keys.inventory_flag == 0 and group == keys.pet_progress_group) {
            if (key == keys.gold_key) {
                if (entry.step != 0 or entry.complete != 0) return error.InvalidFormat;
                continue;
            }
            if (entry.complete == 0 or starsoul.row(entry.count, entry.complete) == null) return error.InvalidFormat;
            for (self.entries.keys()[0..index], self.entries.values()[0..index]) |previous_key, previous| {
                if (previous_key > keys.gold_key and previous_key >> 32 == keys.pet_progress_group and
                    previous.count == entry.count and previous.step == entry.step) return error.InvalidFormat;
            }
            continue;
        }
        if (id == 0) return error.InvalidFormat;
        if (key & keys.inventory_flag != 0) {
            if (group == 0 or entry.count == 0 or entry.step != 0 or entry.complete != 0) return error.InvalidFormat;
        } else if (group == 0) {
            if (entry.count != 0 or entry.complete != 1 or !validHeroGrade(id, entry.step)) return error.InvalidFormat;
        } else if (entry.complete > 1 or std.meta.eql(entry, Entry{})) {
            return error.InvalidFormat;
        }
    }
}

pub fn goldBalance(self: *const WorldProgress, legacy_balance: u32) u64 {
    const saved = if (self.entries.get(keys.gold_key)) |entry| entry.count else legacy_balance;
    return @as(u64, saved) + self.itemCount(gold_type, gold_id);
}

pub const petStarSoul = pets.petStarSoul;
pub const forgetPet = pets.forgetPet;
pub const petFavor = pets.petFavor;
pub const setPetFavor = pets.setPetFavor;
pub const petGenes = pets.petGenes;
pub const setPetGene = pets.setPetGene;
pub const petInnate = pets.petInnate;
pub const setPetInnate = pets.setPetInnate;
pub const petMountSatiety = pets.petMountSatiety;
pub const spendPetMountSatiety = pets.spendPetMountSatiety;
pub const applyGeneFruit = pets.applyGeneFruit;
pub const petPotential = pets.petPotential;
pub const setPetPotential = pets.setPetPotential;
pub const minimumPetPotential = pets.minimumPetPotential;
pub const applyPotentialFruit = pets.applyPotentialFruit;

pub const StarSoulChange = struct {
    progress: u8,
    gold: u32,
    materials: [2]Reward,
};

pub const validatePetStarSoulAtLevel = pets.validatePetStarSoulAtLevel;
pub const setPetStarSoul = pets.setPetStarSoul;
pub const applyPetStarSoul = pets.applyPetStarSoul;

pub fn heroGrade(self: *const WorldProgress, hero_id: u32) ?grades.Grade {
    const entry = self.entries.get(hero_id) orelse return null;
    return @enumFromInt(entry.step);
}

pub fn heroRuneMask(self: *const WorldProgress, hero_id: u32, rank: u32) hero_talents.RuneMask {
    const entry = self.entries.get(keys.keyFromParts(keys.hero_rune_group, hero_id)) orelse return 0;
    return if (entry.step == rank) @intCast(entry.count) else 0;
}

pub fn setHeroRuneMask(
    self: *WorldProgress,
    gpa: Allocator,
    hero_id: u32,
    rank: u32,
    mask: hero_talents.RuneMask,
) (Allocator.Error || error{InvalidHeroRuneRank})!void {
    if (hero_talents.get(hero_id, rank) == null) return error.InvalidHeroRuneRank;
    const key = keys.keyFromParts(keys.hero_rune_group, hero_id);
    if (mask == 0) {
        _ = self.entries.orderedRemove(key);
        return;
    }
    try self.entries.put(gpa, key, .{ .count = mask, .step = rank, .complete = 1 });
}

pub fn heroFavor(self: *const WorldProgress, uuid: Uuid) hero_favor.State {
    if (uuid.object_type.toFightObjType() != .FO_Hero) return .{};
    const entry = self.entries.get(keys.keyFromParts(keys.hero_favor_group, uuid.config_id)) orelse return .{};
    if (entry.step != uuid.player_id) return .{};
    return .{ .level = entry.complete, .exp = entry.count };
}

pub fn setHeroFavor(self: *WorldProgress, gpa: Allocator, uuid: Uuid, state: hero_favor.State) (Allocator.Error || error{InvalidHeroFavor})!void {
    if (uuid.player_id == 0 or uuid.object_type.toFightObjType() != .FO_Hero or
        !hero_favor.supports(uuid.config_id) or !state.valid()) return error.InvalidHeroFavor;
    const key = keys.keyFromParts(keys.hero_favor_group, uuid.config_id);
    if (self.entries.get(key)) |entry| if (entry.step != uuid.player_id) return error.InvalidHeroFavor;
    if (std.meta.eql(state, hero_favor.State{})) {
        _ = self.entries.swapRemove(key);
        return;
    }
    try self.entries.put(gpa, key, .{ .count = state.exp, .step = uuid.player_id, .complete = state.level });
}

pub fn heroGiftCount(self: *const WorldProgress, hero_id: u32, day: u32) u32 {
    const entry = self.entries.get(keys.keyFromParts(keys.hero_gift_group, hero_id)) orelse return 0;
    return if (entry.step == day) entry.count else 0;
}

pub fn setHeroGiftCount(self: *WorldProgress, gpa: Allocator, hero_id: u32, day: u32, count: u32) Allocator.Error!void {
    try self.entries.put(gpa, keys.keyFromParts(keys.hero_gift_group, hero_id), .{ .count = count, .step = day, .complete = 1 });
}

pub fn heroTopicDone(self: *const WorldProgress, hero_id: u32, day: u32) bool {
    const entry = self.entries.get(keys.keyFromParts(keys.hero_topic_group, hero_id)) orelse return false;
    return entry.step == day;
}

pub fn setHeroTopicDone(self: *WorldProgress, gpa: Allocator, hero_id: u32, day: u32) Allocator.Error!void {
    try self.entries.put(gpa, keys.keyFromParts(keys.hero_topic_group, hero_id), .{ .step = day, .complete = 1 });
}

pub fn heroFavorClaimed(self: *const WorldProgress, hero_id: u32) hero_bond.LevelMask {
    const entry = self.entries.get(keys.keyFromParts(keys.hero_favor_claim_group, hero_id)) orelse return 0;
    return @intCast(entry.count);
}

pub fn setHeroFavorClaimed(self: *WorldProgress, gpa: Allocator, hero_id: u32, levels: hero_bond.LevelMask) Allocator.Error!void {
    try self.entries.put(gpa, keys.keyFromParts(keys.hero_favor_claim_group, hero_id), .{ .count = levels, .complete = 1 });
}

pub fn claimHeroFavor(self: *WorldProgress, gpa: Allocator, hero_id: u32, levels: hero_bond.LevelMask, rewards: []const Reward) ApplyError!void {
    if (levels == 0 or levels & self.heroFavorClaimed(hero_id) != 0) return error.InvalidProgress;
    try self.addRewards(gpa, rewards, 1);
    try self.setHeroFavorClaimed(gpa, hero_id, levels | self.heroFavorClaimed(hero_id));
}

pub fn dormStyle(self: *const WorldProgress, hero_id: u32) u32 {
    const entry = self.entries.get(keys.keyFromParts(keys.dorm_style_group, hero_id)) orelse return ownDormStyle(hero_id);
    return entry.count;
}

pub fn setDormStyle(self: *WorldProgress, gpa: Allocator, hero_id: u32, item: u32) Allocator.Error!void {
    if (ownDormStyle(hero_id) == 0) return;
    const own = dormHasStyle(hero_id, item);
    try self.entries.put(gpa, keys.keyFromParts(keys.dorm_style_group, hero_id), .{
        .count = if (own) item else 0,
        .step = if (own) 0 else 1,
        .complete = 1,
    });
}

fn ownDormStyle(hero_id: u32) u32 {
    const index = dorm_scenes.indexOf(hero_id) orelse return 0;
    const styles = dorm_scenes.list[index].styles;
    return if (styles.len == 0) 0 else styles[0].item;
}

fn dormHasStyle(hero_id: u32, item: u32) bool {
    const index = dorm_scenes.indexOf(hero_id) orelse return false;
    for (dorm_scenes.list[index].styles) |style| if (style.item == item) return true;
    return false;
}

fn validHeroGrade(hero_id: u32, grade: u32) bool {
    const max = grades.maximum(hero_id);
    return max != .zero and grade <= max.toInt();
}

pub fn setHeroGrade(self: *WorldProgress, gpa: Allocator, hero_id: u32, grade: grades.Grade) (Allocator.Error || error{InvalidGrade})!void {
    if (!validHeroGrade(hero_id, grade.toInt())) return error.InvalidGrade;
    try self.entries.put(gpa, hero_id, .{ .step = grade.toInt(), .complete = 1 });
}

pub fn applyHeroGrade(
    self: *WorldProgress,
    gpa: Allocator,
    hero_id: u32,
    grade: grades.Grade,
    cost: Reward,
    rewards: []const Reward,
) (Allocator.Error || error{ InvalidGrade, InvalidReward, InsufficientMaterial })!u32 {
    const previous = self.heroGrade(hero_id) orelse .zero;
    if (!validHeroGrade(hero_id, grade.toInt()) or grade.toInt() != previous.toInt() + 1) return error.InvalidGrade;
    if (cost.item_type != 3 or cost.item_id == 0 or cost.count == 0) return error.InvalidReward;
    for (rewards) |reward| {
        if (reward.item_type != profile_dress_type or reward.item_id == 0 or reward.count != 1) return error.InvalidReward;
    }
    const owned = self.itemCount(cost.item_type, cost.item_id);
    if (owned < cost.count) return error.InsufficientMaterial;

    try self.entries.ensureUnusedCapacity(gpa, rewards.len + 1);
    const remaining = owned - cost.count;
    const cost_key = keys.inventory_flag | keys.keyFromParts(cost.item_type, cost.item_id);
    if (remaining == 0) {
        _ = self.entries.swapRemove(cost_key);
    } else self.entries.putAssumeCapacity(cost_key, .{ .count = remaining });
    self.entries.putAssumeCapacity(hero_id, .{ .step = grade.toInt(), .complete = 1 });
    for (rewards) |reward| {
        const key = keys.inventory_flag | keys.keyFromParts(reward.item_type, reward.item_id);
        self.entries.putAssumeCapacity(key, .{ .count = 1 });
    }
    return remaining;
}

pub const ApplyError = Allocator.Error || error{
    InvalidObject,
    InvalidReward,
    InvalidProgress,
    AlreadyComplete,
    InventoryOverflow,
};

pub const CatalogClaim = struct { pet_id: u32, level: u8 };

pub const EndgameClear = struct {
    passed: bool = false,
    stars: u32 = 0,
    seconds: u32 = 0,
    pass_reward_claimed: bool = false,
};

pub const EndgameRewardKind = enum { pass, star };

pub fn endgameClear(self: *const WorldProgress, level: u32) EndgameClear {
    const entry = self.entries.get(keys.keyFromParts(keys.endgame_clear_group, level)) orelse return .{};
    return .{
        .passed = true,
        .stars = endgame_rewards.stars(entry.count),
        .seconds = entry.count,
        .pass_reward_claimed = entry.complete == 2,
    };
}

pub fn endgameStarRewardClaimed(self: *const WorldProgress, reward_id: u32) bool {
    return self.entries.contains(keys.keyFromParts(keys.endgame_star_reward_group, reward_id));
}

pub fn endgameTotalStars(self: *const WorldProgress) u32 {
    var total: u32 = 0;
    for (endgame_rewards.rows) |row| total += self.endgameClear(row.level).stars;
    return total;
}

pub fn recordEndgameClear(self: *WorldProgress, gpa: Allocator, level: u32, seconds: u32) (Allocator.Error || error{InvalidProgress})!bool {
    if (endgame_rewards.row(level) == null or seconds > endgame_rewards.max_clear_seconds) return error.InvalidProgress;
    const key = keys.keyFromParts(keys.endgame_clear_group, level);
    if (self.entries.getPtr(key)) |entry| {
        if (seconds >= entry.count) return false;
        entry.count = seconds;
    } else try self.entries.put(gpa, key, .{ .count = seconds, .complete = 1 });
    return true;
}

pub fn claimEndgameRewards(self: *WorldProgress, gpa: Allocator, kind: EndgameRewardKind) ApplyError!bool {
    const reward_count = comptime blk: {
        var count: usize = 0;
        for (endgame_rewards.rows) |row| count += @max(row.pass_rewards.len, row.star_rewards.len);
        break :blk count;
    };
    const total = self.endgameTotalStars();
    var claim_buffer: [endgame_rewards.rows.len]u64 = undefined;
    var reward_buffer: [reward_count]Reward = undefined;
    var claims: std.ArrayList(u64) = .initBuffer(&claim_buffer);
    var rewards: std.ArrayList(Reward) = .initBuffer(&reward_buffer);
    for (endgame_rewards.rows) |row| {
        switch (kind) {
            .pass => {
                const clear = self.endgameClear(row.level);
                if (!clear.passed or clear.pass_reward_claimed) continue;
                claims.appendAssumeCapacity(keys.keyFromParts(keys.endgame_clear_group, row.level));
                rewards.appendSliceAssumeCapacity(row.pass_rewards);
            },
            .star => {
                if (total < row.star_requirement or self.endgameStarRewardClaimed(row.level)) continue;
                claims.appendAssumeCapacity(keys.keyFromParts(keys.endgame_star_reward_group, row.level));
                for (row.star_rewards) |reward| {
                    if (reward.item_type == profile_dress_type and self.itemCount(reward.item_type, reward.item_id) != 0) continue;
                    rewards.appendAssumeCapacity(reward);
                }
            },
        }
    }
    if (claims.items.len == 0) return false;

    try self.addRewards(gpa, rewards.items, claims.items.len);
    for (claims.items) |key| switch (kind) {
        .pass => self.entries.getPtr(key).?.complete = 2,
        .star => self.entries.putAssumeCapacity(key, .{ .complete = 1 }),
    };
    return true;
}

pub fn petCatalogClaimed(self: *const WorldProgress, pet_id: u32) u8 {
    const entry = self.entries.get(keys.keyFromParts(keys.pet_catalog_claim_group, pet_id)) orelse return 1;
    return entry.complete;
}

pub fn applyPetCatalogRewards(self: *WorldProgress, gpa: Allocator, claims: []const CatalogClaim, rewards: []const Reward) ApplyError!void {
    if (claims.len == 0 or rewards.len == 0) return error.InvalidReward;
    for (claims) |claim| {
        if (catalog.indexOf(claim.pet_id) == null or claim.level > catalog.max_level or
            claim.level <= self.petCatalogClaimed(claim.pet_id)) return error.InvalidProgress;
    }
    try self.addRewards(gpa, rewards, claims.len);
    for (claims) |claim| {
        self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_catalog_claim_group, claim.pet_id), .{ .complete = claim.level });
    }
}

pub fn apply(
    self: *WorldProgress,
    gpa: Allocator,
    map_id: u32,
    point_id: u32,
    next: Entry,
    rewards: []const Reward,
) ApplyError!void {
    if (map_id == 0 or map_id >= keys.lowest_reserved_group or point_id == 0) return error.InvalidObject;
    const previous = self.object(map_id, point_id);
    if (previous.complete != 0) return error.AlreadyComplete;
    if (next.complete > 1 or next.count < previous.count or next.step < previous.step or
        std.meta.eql(previous, next)) return error.InvalidProgress;

    try self.addRewards(gpa, rewards, 1);
    self.entries.putAssumeCapacity(keys.keyFromParts(map_id, point_id), next);
}

fn addRewards(self: *WorldProgress, gpa: Allocator, rewards: []const Reward, additional_entries: usize) ApplyError!void {
    var totals: std.array_hash_map.Auto(u64, u32) = .empty;
    defer totals.deinit(gpa);
    for (rewards) |reward| {
        if (reward.item_type == 0 or reward.item_type >= keys.namespace_bit or
            reward.item_id == 0 or reward.count == 0) return error.InvalidReward;

        const key = keys.inventory_flag | keys.keyFromParts(reward.item_type, reward.item_id);
        const count = try totals.getOrPut(gpa, key);
        const existing = if (count.found_existing) count.value_ptr.* else self.itemCount(reward.item_type, reward.item_id);
        count.value_ptr.* = std.math.add(u32, existing, reward.count) catch return error.InventoryOverflow;
    }

    try self.entries.ensureUnusedCapacity(gpa, totals.count() + additional_entries);
    for (totals.keys(), totals.values()) |key, count| {
        self.entries.putAssumeCapacity(key, .{ .count = count });
    }
}
