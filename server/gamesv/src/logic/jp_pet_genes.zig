const std = @import("std");
const data = @import("jp_pet_genes_data.zig");

pub const slot_count = 8;
pub const Loadout = [slot_count]u32;
pub const max_genes = 8;
pub const innate_pos = 1;
pub const fruit_slots = max_genes - 1;
pub const open_slot_pairs = max_genes / 2;

pub fn wirePos(slot: usize) u32 {
    return @intCast(slot + innate_pos);
}

pub fn slotFromPos(pos: u32) ?u32 {
    if (pos == 0) return 0;
    if (pos <= innate_pos or pos > max_genes) return null;
    return pos - innate_pos;
}

pub fn fruit(item_id: u32) ?data.Fruit {
    for (data.fruits) |entry| if (entry.item_id == item_id) return entry;
    return null;
}

pub fn gene(gene_id: u32) ?data.Fruit {
    for (data.fruits) |entry| if (entry.gene_id == gene_id) return entry;
    return null;
}

pub fn placement(loadout: Loadout, requested_slot: u32, gene_id: u32) ?usize {
    const usable = loadout[0..fruit_slots];
    if (std.mem.indexOfScalar(u32, usable, gene_id) != null) return null;
    const vacant = std.mem.indexOfScalar(u32, usable, 0);
    if (requested_slot == 0) return vacant;
    if (requested_slot > usable.len or vacant != null) return null;
    return requested_slot - 1;
}
