item_map: ItemMap,
pub const ItemMap = std.array_hash_map.Auto(u32, Item);
pub const init: Gear = .{ .item_map = .empty };
pub const LegacyItem = struct {
    config_id: u32,
    level: u32,
    hero_id: u64,
    locked: u8,
    main_group: u32,
    sub_keys: [4]u32,
    sub_values: [4]i32,
};
pub const Item = if (is_jp) struct {
    config_id: u32,
    level: u32,
    hero_id: u64,
    locked: u8,
    main_group: u32,
    sub_keys: [4]u32,
    sub_values: [4]i32,
    grade: u32 = 0,
    quality: u32 = 0,
} else LegacyItem;
pub const Error = error{ InvalidConfig, InvalidLevel, InvalidMain, InvalidSubstat, UnsupportedSubstats, InvalidSlot, GearNotFound, HeroNotFound, InventoryFull, GearLocked, GearEquipped };

pub fn deinit(self: *Gear, gpa: std.mem.Allocator) void {
    self.item_map.deinit(gpa);
}

pub fn validateItem(item: Item) Error!void {
    const config = catalog.getById(item.config_id) orelse return error.InvalidConfig;
    const level = catalog.getLevel(item.config_id, item.level) orelse return error.InvalidLevel;
    if (!catalog.validMain(config, item.main_group, item.level)) return error.InvalidMain;
    if (item.locked > 1) return error.InvalidConfig;
    if (is_jp) {
        if (item.grade > catalog.maxGrade(config.rarity) or catalog.qualityBonus(item.quality) == null) return error.InvalidConfig;
        for (item.sub_keys, item.sub_values) |key, value| {
            if (key != 0 or value != 0) return error.InvalidSubstat;
        }
    }
    for (item.sub_keys, item.sub_values, 0..) |key, value, index| {
        if (key == 0 and value == 0) continue;
        if (index >= level.slots) return error.InvalidSlot;
        const sub = catalog.getSubAt(config.sub_group, key, @intCast(index + 1)) orelse return error.InvalidSubstat;
        if (sub.slot != index + 1 or value < sub.min or value > sub.max) return error.InvalidSubstat;
    }
}

pub fn create(self: *Gear, gpa: std.mem.Allocator, config_id: u32, level: u32) (Error || std.mem.Allocator.Error)!u32 {
    const config = catalog.getById(config_id) orelse return error.InvalidConfig;
    const level_config = catalog.getLevel(config_id, level) orelse return error.InvalidLevel;
    if (level > config.max_level or config.main_groups.len == 0 or !catalog.validMain(config, config.main_groups[0], level)) return error.InvalidLevel;
    var guid: u32 = 1;
    for (self.item_map.keys()) |key| guid = @max(guid, std.math.add(u32, key, 1) catch return error.InventoryFull);
    try self.item_map.put(gpa, guid, .{
        .config_id = config_id,
        .level = level,
        .hero_id = 0,
        .locked = 0,
        .main_group = config.main_groups[0],
        .sub_keys = @splat(0),
        .sub_values = @splat(0),
    });
    const item = self.item_map.getPtr(guid).?;
    for (catalog.sub_values) |sub| if (sub.group == config.sub_group and sub.slot >= 1 and sub.slot <= level_config.slots) {
        item.sub_keys[sub.slot - 1] = sub.attribute;
        item.sub_values[sub.slot - 1] = sub.min;
    };
    return guid;
}

pub fn setLevel(self: *Gear, guid: u32, level: u32) Error!void {
    const item = self.item_map.getPtr(guid) orelse return error.GearNotFound;
    const config = catalog.getById(item.config_id) orelse return error.InvalidConfig;
    const level_config = catalog.getLevel(item.config_id, level) orelse return error.InvalidLevel;
    const old_level_config = catalog.getLevel(item.config_id, item.level) orelse return error.InvalidLevel;
    if (level > config.max_level or !catalog.validMain(config, item.main_group, level)) return error.InvalidLevel;
    item.level = level;
    for (level_config.slots..4) |slot| {
        item.sub_keys[slot] = 0;
        item.sub_values[slot] = 0;
    }
    if (level_config.slots > old_level_config.slots) {
        for (catalog.sub_values) |sub| if (sub.group == config.sub_group and sub.slot > old_level_config.slots and sub.slot <= level_config.slots) {
            item.sub_keys[sub.slot - 1] = sub.attribute;
            item.sub_values[sub.slot - 1] = sub.min;
        };
    }
}

pub fn setGrade(self: *Gear, guid: u32, grade: u32) Error!void {
    if (!is_jp) return error.InvalidConfig;
    const item = self.item_map.getPtr(guid) orelse return error.GearNotFound;
    const config = catalog.getById(item.config_id) orelse return error.InvalidConfig;
    if (grade > catalog.maxGrade(config.rarity)) return error.InvalidLevel;
    item.grade = grade;
}

pub fn setQuality(self: *Gear, guid: u32, quality: u32) Error!void {
    if (!is_jp) return error.InvalidConfig;
    const item = self.item_map.getPtr(guid) orelse return error.GearNotFound;
    if (catalog.qualityBonus(quality) == null) return error.InvalidLevel;
    item.quality = quality;
}

pub fn setMain(self: *Gear, guid: u32, group: u32) Error!void {
    const item = self.item_map.getPtr(guid) orelse return error.GearNotFound;
    const config = catalog.getById(item.config_id) orelse return error.InvalidConfig;
    if (!catalog.validMain(config, group, item.level)) return error.InvalidMain;
    item.main_group = group;
}

pub fn setLock(self: *Gear, guid: u32, locked: bool) Error!void {
    const item = self.item_map.getPtr(guid) orelse return error.GearNotFound;
    item.locked = @intFromBool(locked);
}

pub fn remove(self: *Gear, guid: u32) Error!void {
    const item = self.item_map.get(guid) orelse return error.GearNotFound;
    if (item.locked != 0) return error.GearLocked;
    if (item.hero_id != 0) return error.GearEquipped;
    _ = self.item_map.orderedRemove(guid);
}

pub fn clone(self: *Gear, gpa: std.mem.Allocator, guid: u32) (Error || std.mem.Allocator.Error)!u32 {
    var copy = self.item_map.get(guid) orelse return error.GearNotFound;
    try validateItem(copy);
    const new_guid = try self.create(gpa, copy.config_id, copy.level);
    copy.hero_id = 0;
    copy.locked = 0;
    self.item_map.getPtr(new_guid).?.* = copy;
    return new_guid;
}

pub fn maximize(self: *Gear, guid: u32) Error!void {
    const config = catalog.getById((self.item_map.get(guid) orelse return error.GearNotFound).config_id) orelse return error.InvalidConfig;
    try self.setLevel(guid, config.max_level);
    const item = self.item_map.getPtr(guid).?;
    if (is_jp) {
        item.grade = catalog.maxGrade(config.rarity);
        item.quality = catalog.maxQuality();
    }
    const level = catalog.getLevel(config.id, item.level).?;
    for (catalog.sub_values) |sub| if (sub.group == config.sub_group and sub.slot >= 1 and sub.slot <= level.slots) {
        item.sub_keys[sub.slot - 1] = sub.attribute;
        item.sub_values[sub.slot - 1] = sub.max;
    };
}

pub fn setSub(self: *Gear, guid: u32, slot: u32, key: u32, value: i32) Error!void {
    if (is_jp) return error.UnsupportedSubstats;
    if (slot < 1 or slot > 4) return error.InvalidSlot;
    const item = self.item_map.getPtr(guid) orelse return error.GearNotFound;
    const config = catalog.getById(item.config_id) orelse return error.InvalidConfig;
    if (key == 0 and value == 0) {
        item.sub_keys[slot - 1] = 0;
        item.sub_values[slot - 1] = 0;
        return;
    }
    const level = catalog.getLevel(item.config_id, item.level) orelse return error.InvalidLevel;
    if (slot > level.slots) return error.InvalidSlot;
    const sub = catalog.getSubAt(config.sub_group, key, slot) orelse return error.InvalidSubstat;
    if (value < sub.min or value > sub.max or sub.slot != slot) return error.InvalidSubstat;
    item.sub_keys[slot - 1] = key;
    item.sub_values[slot - 1] = value;
}

pub fn equip(self: *Gear, player_id: PlayerStore.ID, heros: *PlayerStore.Hero, hero_id: PlayerStore.Hero.ID, guid: u32) Error!void {
    if (!heros.item_map.contains(hero_id)) return error.HeroNotFound;
    const target = self.item_map.getPtr(guid) orelse return error.GearNotFound;
    const config = catalog.getById(target.config_id) orelse return error.InvalidConfig;
    const uuid = logic.Uuid.hero(player_id, hero_id).toInt();
    self.unequip(player_id, hero_id, config.slot) catch unreachable;
    target.hero_id = uuid;
}

pub fn unequip(self: *Gear, player_id: PlayerStore.ID, hero_id: PlayerStore.Hero.ID, slot: u32) Error!void {
    if (slot < 1 or slot > 5) return error.InvalidSlot;
    const uuid = logic.Uuid.hero(player_id, hero_id).toInt();
    for (self.item_map.values()) |*item| {
        const config = catalog.getById(item.config_id) orelse continue;
        if (item.hero_id == uuid and config.slot == slot) item.hero_id = 0;
    }
}

pub fn equipped(self: *const Gear, hero_guid: u64) [5]u32 {
    var result: [5]u32 = @splat(0);
    for (self.item_map.keys(), self.item_map.values()) |guid, item| {
        const config = catalog.getById(item.config_id) orelse continue;
        if (item.hero_id == hero_guid and config.slot >= 1 and config.slot <= 5) result[config.slot - 1] = guid;
    }
    return result;
}

pub fn setPieces(self: *const Gear, hero_guid: u64, set_id: u32) u32 {
    var count: u32 = 0;
    for (self.item_map.values()) |item| {
        if (item.hero_id != hero_guid) continue;
        const config = catalog.getById(item.config_id) orelse continue;
        if (config.set_id == set_id) count += 1;
    }
    return count;
}

pub const StarBonus = struct { level: u32 = 0, row: ?catalog.EntryLevel = null };

pub fn starBonuses(self: *const Gear, hero_guid: u64) [catalog.entries.len]StarBonus {
    var result: [catalog.entries.len]StarBonus = @splat(.{});
    if (!is_jp) return result;
    for (self.item_map.values()) |item| {
        if (item.hero_id != hero_guid) continue;
        const config = catalog.getById(item.config_id) orelse continue;
        for (catalog.star_entries) |star| {
            if (star.group != config.skill_group or !catalog.starEntryActive(star, item.grade)) continue;
            for (catalog.entries, &result) |entry, *bonus| if (entry.id == star.entry) {
                bonus.level += star.level;
            };
        }
    }
    for (catalog.entries, &result) |entry, *bonus| {
        if (bonus.level == 0) continue;
        bonus.level = @min(bonus.level, @as(u32, @intCast(entry.levels.len)));
        bonus.row = entry.levels[bonus.level - 1];
    }
    return result;
}

pub fn appendAttributes(self: *const Gear, hero_guid: u64, out: *logic.big_world.Attributes) void {
    const quality_scale = 10_000;
    var jp_scaled_totals: logic.big_world.Attributes = .init(.{});
    for (self.item_map.values()) |item| {
        if (item.hero_id != hero_guid) continue;
        if (is_jp) {
            const config = catalog.getById(item.config_id) orelse continue;
            const bonus = catalog.qualityBonus(item.quality) orelse continue;
            for (catalog.main_values) |main| {
                if (main.level != item.level) continue;
                if (!((main.kind == 1 and main.group == config.main_groups[0]) or
                    (main.kind == 2 and config.element_group != 0 and main.group == config.element_group))) continue;
                const value = @as(i64, main.value) * (quality_scale + @as(i64, bonus));
                addAttribute(&jp_scaled_totals, main.attribute, value);
            }
        } else {
            for (catalog.main_values) |main| if (main.group == item.main_group and main.level == item.level) addAttribute(out, main.attribute, main.value);
            for (item.sub_keys, item.sub_values) |key, value| if (key != 0) addAttribute(out, key, value);
        }
    }
    if (is_jp) {
        for (self.starBonuses(hero_guid)) |bonus| {
            const row = bonus.row orelse continue;
            for (row.attrs) |attr| addAttribute(&jp_scaled_totals, attr.key, @as(i64, attr.value) * quality_scale);
        }
        var totals = jp_scaled_totals.iterator();
        while (totals.next()) |entry| {
            const amount = if (logic.big_world.isWireScaled(entry.key)) entry.value.* else @divTrunc(entry.value.*, quality_scale);
            out.put(entry.key, (out.get(entry.key) orelse 0) + amount);
        }
        for (catalog.set_bonuses) |bonus| {
            if (bonus.attrs.len == 0 or self.setPieces(hero_guid, bonus.set_id) < bonus.pieces) continue;
            for (bonus.attrs) |attr| addAttribute(out, attr.key, attr.value);
        }
    }
}

fn addAttribute(out: *logic.big_world.Attributes, raw_key: u32, value: i64) void {
    const key = std.enums.fromInt(logic.big_world.EBattlePropertyType, raw_key) orelse return;
    out.put(key, (out.get(key) orelse 0) + value);
}

const catalog = @import("../../tables.zig").accessory;
const logic = @import("../../logic.zig");
const PlayerStore = @import("../PlayerStore.zig");
const std = @import("std");
const is_jp = @import("proto").is_jp;
const Gear = @This();
