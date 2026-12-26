const WorldProgress = @import("WorldProgress.zig");
const Entry = WorldProgress.Entry;
const Reward = WorldProgress.Reward;
const StarSoulChange = WorldProgress.StarSoulChange;
const gold_type = WorldProgress.gold_type;
const gold_id = WorldProgress.gold_id;
const keys = @import("WorldProgressKeys.zig");
const std = @import("std");
const starsoul = @import("../jp_pet_starsoul.zig");
const favor = @import("../jp_pet_favor.zig");
const genes = @import("../jp_pet_genes.zig");
const innates = @import("../jp_pet_innates.zig");
const potential = @import("../jp_pet_potential.zig");
const mount_actions = @import("../jp_mount_actions.zig");
const Allocator = std.mem.Allocator;

pub fn petStarSoul(self: *const WorldProgress, pet_guid: u64) u8 {
    const key = petStarSoulKey(self, pet_guid) orelse return 0;
    return self.entries.get(key).?.complete;
}

pub fn petRecord(self: *const WorldProgress, group: u32, pet_guid: u64) ?u32 {
    const config_id: u32 = @truncate(pet_guid);
    const serial: u32 = @truncate(pet_guid >> 32);
    for (self.entries.keys(), self.entries.values()) |key, entry| {
        if (key >> 32 == group and @as(u32, @truncate(key)) != 0 and
            entry.count == config_id and entry.step == serial) return @truncate(key);
    }
    return null;
}

fn petStarSoulKey(self: *const WorldProgress, pet_guid: u64) ?u64 {
    return keys.keyFromParts(keys.pet_progress_group, petRecord(self, keys.pet_progress_group, pet_guid) orelse return null);
}

fn nextPetRecord(self: *const WorldProgress, group: u32) error{InvalidProgress}!u32 {
    var max_ordinal: u32 = 0;
    for (self.entries.keys()) |key| {
        if (key >> 32 == group) max_ordinal = @max(max_ordinal, @as(u32, @truncate(key)));
    }
    return std.math.add(u32, max_ordinal, 1) catch error.InvalidProgress;
}

pub fn forgetPet(self: *WorldProgress, pet_guid: u64) void {
    if (petRecord(self, keys.pet_progress_group, pet_guid)) |id|
        _ = self.entries.swapRemove(keys.keyFromParts(keys.pet_progress_group, id));
    if (petRecord(self, keys.pet_favor_identity_group, pet_guid)) |id| {
        for ([_]u32{ keys.pet_favor_identity_group, keys.pet_favor_state_group, keys.pet_favor_fruit_group }) |group|
            _ = self.entries.swapRemove(keys.keyFromParts(group, id));
    }
    if (petRecord(self, keys.pet_gene_identity_group, pet_guid)) |owner| {
        for (0..genes.slot_count) |index| {
            const slot = owner * genes.slot_count + @as(u32, @intCast(index));
            _ = self.entries.swapRemove(keys.keyFromParts(keys.pet_gene_state_group, slot));
            _ = self.entries.swapRemove(keys.keyFromParts(keys.pet_potential_group, slot));
        }
        _ = self.entries.swapRemove(keys.keyFromParts(keys.pet_mount_satiety_group, owner));
        _ = self.entries.swapRemove(keys.keyFromParts(keys.pet_innate_group, owner));
        _ = self.entries.swapRemove(keys.keyFromParts(keys.pet_gene_identity_group, owner));
    }
}

pub fn petFavor(self: *const WorldProgress, pet_guid: u64) favor.State {
    const id = petRecord(self, keys.pet_favor_identity_group, pet_guid) orelse return .{};
    const identity = self.entries.get(keys.keyFromParts(keys.pet_favor_identity_group, id)).?;
    const state = self.entries.get(keys.keyFromParts(keys.pet_favor_state_group, id)).?;
    return decodePetFavor(self, id, identity, state);
}

pub fn decodePetFavor(self: *const WorldProgress, id: u32, identity: Entry, state: Entry) favor.State {
    const fruit = self.entries.get(keys.keyFromParts(keys.pet_favor_fruit_group, id)) orelse Entry{};
    return .{
        .level = identity.complete,
        .exp = @truncate(state.count),
        .daily_count = @truncate(state.count >> 16),
        .daily_timestamp = state.step,
        .caressed = state.complete != 0,
        .fruit_favor = @truncate(fruit.count),
    };
}

pub fn setPetFavor(self: *WorldProgress, gpa: Allocator, pet_guid: u64, state: favor.State) (Allocator.Error || error{InvalidProgress})!void {
    const config_id: u32 = @truncate(pet_guid);
    if (config_id == 0 or !state.valid()) return error.InvalidProgress;
    const id = petRecord(self, keys.pet_favor_identity_group, pet_guid) orelse try nextPetRecord(self, keys.pet_favor_identity_group);
    try self.entries.ensureUnusedCapacity(gpa, 3);
    self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_favor_identity_group, id), .{
        .count = config_id,
        .step = @truncate(pet_guid >> 32),
        .complete = state.level,
    });
    self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_favor_state_group, id), .{
        .count = (@as(u32, state.daily_count) << 16) | state.exp,
        .step = state.daily_timestamp,
        .complete = @intFromBool(state.caressed),
    });
    const fruit_key = keys.keyFromParts(keys.pet_favor_fruit_group, id);
    if (state.fruit_favor != 0) {
        self.entries.putAssumeCapacity(fruit_key, .{ .count = state.fruit_favor, .complete = 1 });
    } else _ = self.entries.swapRemove(fruit_key);
}

pub const max_gene_ordinal = std.math.maxInt(u32) / genes.slot_count;

pub fn petGenes(self: *const WorldProgress, guid: u64) genes.Loadout {
    var result: genes.Loadout = @splat(0);
    const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse return result;
    for (result[0..genes.fruit_slots], 0..) |*slot, index| {
        const key = keys.keyFromParts(keys.pet_gene_state_group, owner * genes.slot_count + @as(u32, @intCast(index)));
        if (self.entries.get(key)) |value| slot.* = value.count;
    }
    return result;
}

pub fn setPetGene(self: *WorldProgress, gpa: Allocator, guid: u64, slot: u32, gene_id: u32) !void {
    if (slot == 0 or slot > genes.fruit_slots) return error.InvalidGeneSlot;
    const loadout = self.petGenes(guid);
    const position = slot - 1;
    if (loadout[position] == gene_id) return;
    if (gene_id == 0) {
        for (loadout[slot..]) |gene| if (gene != 0) return error.InvalidGeneSlot;
        const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse return error.InvalidProgress;
        _ = self.entries.swapRemove(keys.keyFromParts(keys.pet_gene_state_group, owner * genes.slot_count + position));
        return;
    }
    if (genes.gene(gene_id) == null) return error.InvalidGene;
    const accepted = genes.placement(loadout, if (std.mem.indexOfScalar(u32, loadout[0..genes.fruit_slots], 0) == null) slot else 0, gene_id) orelse
        return error.InvalidGeneSlot;
    if (accepted != position) return error.InvalidGeneSlot;
    const owner = try reservePetTrainingIdentity(self, gpa, guid, 2);
    self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_gene_state_group, owner * genes.slot_count + position), .{ .count = gene_id, .complete = 1 });
}

pub fn petInnate(self: *const WorldProgress, guid: u64) ?u32 {
    const config_id: u32 = @truncate(guid);
    const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse return innates.default(config_id);
    const stored = self.entries.get(keys.keyFromParts(keys.pet_innate_group, owner)) orelse return innates.default(config_id);
    return stored.count;
}

pub fn setPetInnate(self: *WorldProgress, gpa: Allocator, guid: u64, innate_id: u32) !void {
    if (innate_id == 0) {
        const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse return;
        _ = self.entries.swapRemove(keys.keyFromParts(keys.pet_innate_group, owner));
        return;
    }
    if (!innates.legal(@truncate(guid), innate_id)) return error.InvalidInnate;
    const owner = try reservePetTrainingIdentity(self, gpa, guid, 2);
    self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_innate_group, owner), .{ .count = innate_id, .complete = 1 });
}

fn reservePetTrainingIdentity(self: *WorldProgress, gpa: Allocator, guid: u64, capacity: usize) !u32 {
    const config_id: u32 = @truncate(guid);
    if (config_id == 0) return error.InvalidProgress;
    const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse try nextPetRecord(self, keys.pet_gene_identity_group);
    if (owner > max_gene_ordinal) return error.InvalidProgress;
    try self.entries.ensureUnusedCapacity(gpa, capacity);
    self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_gene_identity_group, owner), .{
        .count = config_id,
        .step = @truncate(guid >> 32),
        .complete = 1,
    });
    return owner;
}

pub fn petMountSatiety(self: *const WorldProgress, guid: u64) u32 {
    const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse return mount_actions.max_balance;
    const value = self.entries.get(keys.keyFromParts(keys.pet_mount_satiety_group, owner)) orelse return mount_actions.max_balance;
    return value.count;
}

pub fn spendPetMountSatiety(
    self: *WorldProgress,
    gpa: Allocator,
    guid: u64,
    cost: u32,
) (Allocator.Error || error{ InvalidProgress, InsufficientSatiety })!u32 {
    const config_id: u32 = @truncate(guid);
    if (mount_actions.cost(config_id, .jump) == null) return error.InvalidProgress;
    const current = self.petMountSatiety(guid);
    if (current < cost) return error.InsufficientSatiety;
    if (cost == 0) return current;
    const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse try nextPetRecord(self, keys.pet_gene_identity_group);
    if (owner > max_gene_ordinal) return error.InvalidProgress;

    try self.entries.ensureUnusedCapacity(gpa, 2);
    self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_gene_identity_group, owner), .{
        .count = config_id,
        .step = @truncate(guid >> 32),
        .complete = 1,
    });
    const balance = current - cost;
    self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_mount_satiety_group, owner), .{ .count = balance, .complete = 1 });
    return balance;
}

pub fn applyGeneFruit(self: *WorldProgress, gpa: Allocator, guid: u64, item_id: u32, requested_slot: u32) (Allocator.Error || error{ InvalidProgress, InvalidFruit, InvalidGeneSlot, InsufficientMaterial })!Reward {
    const config_id: u32 = @truncate(guid);
    if (config_id == 0) return error.InvalidProgress;
    const fruit = genes.fruit(item_id) orelse return error.InvalidFruit;
    const loadout = self.petGenes(guid);
    const slot = genes.placement(loadout, requested_slot, fruit.gene_id) orelse return error.InvalidGeneSlot;
    const count = self.itemCount(3, item_id);
    if (count == 0) return error.InsufficientMaterial;
    const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse try nextPetRecord(self, keys.pet_gene_identity_group);
    if (owner > max_gene_ordinal) return error.InvalidProgress;

    try self.entries.ensureUnusedCapacity(gpa, 2);
    const material_key = keys.inventory_flag | keys.keyFromParts(3, item_id);
    if (count == 1) {
        _ = self.entries.swapRemove(material_key);
    } else self.entries.putAssumeCapacity(material_key, .{ .count = count - 1 });
    self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_gene_identity_group, owner), .{
        .count = config_id,
        .step = @truncate(guid >> 32),
        .complete = 1,
    });
    const state_key = keys.keyFromParts(keys.pet_gene_state_group, owner * genes.slot_count + @as(u32, @intCast(slot)));
    self.entries.putAssumeCapacity(state_key, .{ .count = fruit.gene_id, .complete = 1 });
    return .{ .item_type = 3, .item_id = item_id, .count = count - 1 };
}

pub fn petPotential(self: *const WorldProgress, guid: u64, enum_id: u8) u8 {
    if (enum_id == 0 or enum_id > potential.definitions.len) return 1;
    const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse return 1;
    const key = keys.keyFromParts(keys.pet_potential_group, owner * genes.slot_count + enum_id - 1);
    const stored = self.entries.get(key) orelse return 1;
    return stored.complete;
}

pub fn setPetPotential(self: *WorldProgress, gpa: Allocator, guid: u64, enum_id: u8, level: u8) !void {
    if (enum_id == 0 or enum_id > potential.definitions.len or level == 0 or level > potential.max_level or
        @import("../../tables.zig").pet_learningtalent.getByEnumIdAndLevel(enum_id, level) == null)
        return error.InvalidPotential;
    if (self.petPotential(guid, enum_id) == level) return;
    if (level == 1) {
        const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse return error.InvalidProgress;
        _ = self.entries.swapRemove(keys.keyFromParts(keys.pet_potential_group, owner * genes.slot_count + enum_id - 1));
        return;
    }
    const owner = try reservePetTrainingIdentity(self, gpa, guid, 2);
    self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_potential_group, owner * genes.slot_count + enum_id - 1), .{ .complete = level });
}

pub fn minimumPetPotential(self: *const WorldProgress, guid: u64) u8 {
    const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse return 1;
    var minimum = potential.max_level;
    for (0..potential.definitions.len) |index| {
        const key = keys.keyFromParts(keys.pet_potential_group, owner * genes.slot_count + @as(u32, @intCast(index)));
        const stored = self.entries.get(key) orelse return 1;
        minimum = @min(minimum, stored.complete);
    }
    return minimum;
}

pub fn applyPotentialFruit(self: *WorldProgress, gpa: Allocator, guid: u64, item_id: u32, count: u32) (Allocator.Error || error{ InvalidProgress, InvalidFruit, InvalidPotential, InsufficientMaterial })!Reward {
    const config_id: u32 = @truncate(guid);
    if (config_id == 0) return error.InvalidProgress;
    const fruit = potential.byFruit(item_id) orelse return error.InvalidFruit;
    const current = self.petPotential(guid, fruit.talent_id);
    const next = potential.nextLevel(current, count) orelse return error.InvalidPotential;
    const owned = self.itemCount(3, item_id);
    if (owned < count) return error.InsufficientMaterial;
    const owner = petRecord(self, keys.pet_gene_identity_group, guid) orelse try nextPetRecord(self, keys.pet_gene_identity_group);
    if (owner > max_gene_ordinal) return error.InvalidProgress;

    try self.entries.ensureUnusedCapacity(gpa, 2);
    const material_key = keys.inventory_flag | keys.keyFromParts(3, item_id);
    if (owned == count) {
        _ = self.entries.swapRemove(material_key);
    } else self.entries.putAssumeCapacity(material_key, .{ .count = owned - count });
    self.entries.putAssumeCapacity(keys.keyFromParts(keys.pet_gene_identity_group, owner), .{
        .count = config_id,
        .step = @truncate(guid >> 32),
        .complete = 1,
    });
    const state_key = keys.keyFromParts(keys.pet_potential_group, owner * genes.slot_count + fruit.talent_id - 1);
    self.entries.putAssumeCapacity(state_key, .{ .complete = next });
    return .{ .item_type = 3, .item_id = item_id, .count = owned - count };
}

pub fn validatePetStarSoulAtLevel(config_id: u32, pet_level: u32, index: u8) !void {
    _ = starsoul.row(config_id, index) orelse return error.InvalidProgress;
    for (0..index) |previous| {
        const entry = starsoul.row(config_id, @intCast(previous)) orelse return error.InvalidProgress;
        if (entry.gold == 0) return error.Maximum;
        if (pet_level < entry.minimum_level) return error.PetLevelTooLow;
    }
}

pub fn setPetStarSoul(self: *WorldProgress, gpa: Allocator, guid: u64, pet_level: u32, index: u8) !void {
    const config_id: u32 = @truncate(guid);
    try validatePetStarSoulAtLevel(config_id, pet_level, index);
    const existing = petStarSoulKey(self, guid);
    if (index == 0) {
        if (existing) |key| _ = self.entries.swapRemove(key);
        return;
    }
    const key = existing orelse keys.keyFromParts(keys.pet_progress_group, try nextPetRecord(self, keys.pet_progress_group));
    try self.entries.put(gpa, key, .{ .count = config_id, .step = @truncate(guid >> 32), .complete = index });
}

pub fn applyPetStarSoul(
    self: *WorldProgress,
    gpa: Allocator,
    pet_guid: u64,
    pet_level: u32,
    legacy_gold: u32,
) (Allocator.Error || starsoul.UpgradeError || error{InsufficientMaterial})!StarSoulChange {
    const existing = petStarSoulKey(self, pet_guid);
    const progress = if (existing) |key| self.entries.get(key).?.complete else 0;
    const config_id: u32 = @truncate(pet_guid);
    const upgrade = try starsoul.upgrade(config_id, progress, pet_level);
    const gold = self.goldBalance(legacy_gold);
    if (gold < upgrade.gold) return error.InsufficientMaterial;
    const retained_gold = std.math.cast(u32, gold - upgrade.gold) orelse return error.InvalidProgress;
    var change: StarSoulChange = .{
        .progress = upgrade.next,
        .gold = retained_gold,
        .materials = undefined,
    };
    for (upgrade.materials, &change.materials) |cost, *material| {
        const item_id = if (cost.count == 0) 0 else cost.id;
        const owned = self.itemCount(3, item_id);
        if (owned < cost.count) return error.InsufficientMaterial;
        material.* = .{ .item_type = 3, .item_id = item_id, .count = owned - cost.count };
    }
    const key = existing orelse keys.keyFromParts(keys.pet_progress_group, try nextPetRecord(self, keys.pet_progress_group));

    try self.entries.ensureUnusedCapacity(gpa, 2);
    for (upgrade.materials, change.materials) |cost, remaining| {
        if (cost.count == 0) continue;
        const material_key = keys.inventory_flag | keys.keyFromParts(3, cost.id);
        if (remaining.count == 0) {
            _ = self.entries.swapRemove(material_key);
        } else self.entries.putAssumeCapacity(material_key, .{ .count = remaining.count });
    }
    _ = self.entries.swapRemove(keys.inventory_flag | keys.keyFromParts(gold_type, gold_id));
    self.entries.putAssumeCapacity(keys.gold_key, .{ .count = retained_gold });
    self.entries.putAssumeCapacity(key, .{ .count = config_id, .step = @truncate(pet_guid >> 32), .complete = upgrade.next });
    return change;
}
