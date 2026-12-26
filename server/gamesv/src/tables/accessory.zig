const is_jp = @import("proto").is_jp;
const data = if (is_jp) @import("accessory_jp_data.zig") else @import("accessory_data.zig");
pub const list = data.list;
pub const Config = data.Config;
pub const Main = data.Main;
pub const Sub = data.Sub;
pub const sub_values = data.sub_values;
pub const main_values = data.main_values;
pub const Level = data.Level;
pub const set_bonuses = data.set_bonuses;

pub fn getLevel(id: u32, level: u32) ?Level {
    for (data.levels) |entry| if (entry.id == id and entry.level == level) return entry;
    return null;
}

pub fn getById(id: u32) ?Config {
    for (list) |entry| if (entry.id == id) return entry;
    return null;
}

pub fn getMain(group: u32, level: u32) ?Main {
    for (data.main_values) |entry| if (entry.group == group and entry.level == level) return entry;
    return null;
}

pub fn getSub(group: u32, attribute: u32) ?Sub {
    for (data.sub_values) |entry| if (entry.group == group and entry.attribute == attribute) return entry;
    return null;
}

pub fn getSubAt(group: u32, attribute: u32, slot: u32) ?Sub {
    for (data.sub_values) |entry| if (entry.group == group and entry.attribute == attribute and entry.slot == slot) return entry;
    return null;
}

pub fn validMain(config: Config, group: u32, level: u32) bool {
    for (config.main_groups) |allowed| if (allowed == group) return getMain(group, level) != null;
    return false;
}

pub const StarEntry = if (is_jp) data.StarEntry else struct {};
pub const star_entries = if (is_jp) data.star_entries else &.{};
pub const EntryLevel = if (is_jp) data.EntryLevel else struct { skill: u32, attrs: []const struct { key: u32, value: i32 } };
pub const entries = if (is_jp) data.entries else &[_]struct { id: u32, levels: []const EntryLevel }{};

pub fn maxGrade(rarity: u32) u32 {
    if (!is_jp) return 0;
    var maximum: u32 = 0;
    for (data.grades) |entry| if (entry.rarity == rarity) {
        maximum = @max(maximum, entry.grade);
    };
    return maximum;
}

pub fn maxQuality() u32 {
    if (!is_jp) return 0;
    var maximum: u32 = 0;
    for (data.qualities) |entry| maximum = @max(maximum, entry.id);
    return maximum;
}

pub fn qualityBonus(id: u32) ?i32 {
    if (id == 0) return 0;
    if (!is_jp) return null;
    for (data.qualities) |entry| if (entry.id == id) return entry.value;
    return null;
}

pub fn starEntryActive(entry: StarEntry, grade: u32) bool {
    if (!is_jp) return false;
    if (entry.star > grade) return false;
    for (data.star_entries) |candidate| {
        if (candidate.group == entry.group and candidate.slot == entry.slot and
            candidate.star <= grade and candidate.star > entry.star) return false;
    }
    return true;
}
