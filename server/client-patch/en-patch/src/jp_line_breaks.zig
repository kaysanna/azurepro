//! Lets English skill descriptions break lines where English does.
//!
//! Two things the game does to this text suit Japanese and not English.
//!
//! 1. Where it builds a skill description, the game turns every space in it into a no-break
//!    space: in its Lua (`skillLevelTpl`, which the character skill pages use) and in
//!    TDSkillLevelTable.GetSkillDescribe and TDSkillEntryTable.BuildSkillDescribe. Japanese
//!    has few spaces and may break between any two characters, so nothing is lost. An
//!    English description becomes one unbreakable run. The text engine breaks such a run at
//!    a no-break space only as a last resort, and prefers any real break point, however
//!    early in the line it is.
//!
//! 2. Its hypertext label (LHyperText.ProcessImageTags) swaps each `<img .../>` tag for an
//!    invisible placeholder that it lays the picture over, and puts a zero-width space, a
//!    real break point, before and after the placeholder.
//!
//! Together: the only real break points in an English description were the ones around its
//!    icons, so a line ended at an icon with half the width unused, and with the icon on one
//!    line and the name it marks ("[icon]Fire Sigil") on the next.
//!
//! `fix` makes the no-break spaces ordinary spaces again, and the zero-width space after
//! each icon a word joiner, which is as invisible but is not a break point. A line may still
//! end before an icon, at the zero-width space the game puts there. Both changes keep the
//! length of the text, so the positions the label recorded for its pictures still hold.
//!
//! This file adds no hook. The text setter the patch already replaces for translation
//! (ui_english.zig) hands the engine a changed copy while English is shown; it sees the
//! text last, after the game has built it. It cannot be done in the translation itself: the
//! spaces are replaced after the translation is looked up, and a `<nobr>` tag around icon
//! and name does not hold, because the placeholder has a `<nobr>` of its own, the tag does
//! not nest, and so an outer one ends with it.
const std = @import("std");

const space = 0x20;
const no_break_space = 0xa0;
const zero_width_space = 0x200b;
const word_joiner = 0x2060;
/// How the game ends each icon placeholder; the zero-width space in question comes next.
const placeholder_end = std.unicode.utf8ToUtf16LeStringLiteral("</mspace></color></nobr>");

/// Whether the unit at `index` is the zero-width space that follows an icon placeholder.
fn followsIcon(text: []const u16, index: usize) bool {
    if (text[index] != zero_width_space or index < placeholder_end.len) return false;
    return std.mem.eql(u16, text[index - placeholder_end.len .. index], placeholder_end);
}

/// Whether `fix` has anything to change in `text`. Never for text with Japanese in it: a
/// description with no translation keeps what the game gave it.
pub fn needed(text: []const u16) bool {
    var found = false;
    for (text, 0..) |unit, index| {
        // Kana or a CJK ideograph.
        if ((unit >= 0x3040 and unit <= 0x30ff) or (unit >= 0x4e00 and unit <= 0x9fff)) return false;
        if (unit == no_break_space or followsIcon(text, index)) found = true;
    }
    return found;
}

/// Turns the no-break spaces of `text` into spaces and the zero-width space after each icon
/// placeholder into a word joiner. For text that `needed` accepted, in a copy the caller owns.
pub fn fix(text: []u16) void {
    for (text, 0..) |*unit, index| {
        if (unit.* == no_break_space) {
            unit.* = space;
        } else if (followsIcon(text, index)) {
            unit.* = word_joiner;
        }
    }
}
