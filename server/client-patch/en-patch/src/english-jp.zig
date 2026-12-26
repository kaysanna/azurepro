//! Exact source-text replacements; unresolved strings retain the original text.
const std = @import("std");
const data = @embedFile("english-jp.bin");
const native_data = @embedFile("english-native-jp.bin");
const header_size = 12;
const entry_size = 24;

fn number(comptime T: type, catalog: []const u8, offset: usize) T {
    return std.mem.readInt(T, catalog[offset..][0..@sizeOf(T)], .little);
}

fn hash(bytes: []const u8) u64 {
    var value: u64 = 14695981039346656037;
    for (bytes) |byte| value = (value ^ byte) *% 1099511628211;
    return value;
}

pub fn lookup(source: []const u16) ?[]align(1) const u16 {
    return chsLookup(source, false);
}

pub fn lookupNative(source: []const u16) ?[]align(1) const u16 {
    return chsLookup(source, true);
}

pub fn isCloseLabel(source: []const u16) bool {
    return std.mem.eql(u16, source, std.unicode.utf8ToUtf16LeStringLiteral("关闭")) or
        std.mem.eql(u16, source, std.unicode.utf8ToUtf16LeStringLiteral("閉じる")) or
        std.mem.eql(u16, source, closeLabel(false));
}

pub fn closeLabel(is_off_caption: bool) []const u16 {
    return if (is_off_caption)
        std.unicode.utf8ToUtf16LeStringLiteral("Off")
    else
        std.unicode.utf8ToUtf16LeStringLiteral("Close");
}

pub fn lookupTable(group: []const u16, source: []const u16) ?[]align(1) const u16 {
    if (std.mem.eql(u16, group, std.unicode.utf8ToUtf16LeStringLiteral("optionData")) and
        isCloseLabel(source))
        return closeLabel(true);
    // A Kibo farm station's requirement joins size names and this word ("小型/中型体型"),
    // which needs a space in English: "Small/Medium Size". A label of the word alone is
    // static text, not table text, and keeps the catalog's "Body".
    if (std.mem.eql(u16, source, std.unicode.utf8ToUtf16LeStringLiteral("体型")))
        return std.unicode.utf8ToUtf16LeStringLiteral(" Size");
    return lookup(source);
}

/// Text the game assembles itself never equals a whole entry. Two shapes are resolved from
/// the entries that exist: parts joined by a literal "·" (how the game writes a middle dot
/// between a given and family name, or a Kibo's class and family), and numbers filled into a
/// "{0}" template. Returns null unless every part of the text is accounted for.
pub fn compose(source: []const u16, buffer: []u16) ?[]const u16 {
    if (source.len > 512) return null;
    if (chsWrapped(source, buffer)) |shown| return shown;
    if (chsUpgrade(source, buffer)) |shown| return shown;
    const dot = std.unicode.utf8ToUtf16LeStringLiteral("\\xB7");
    if (std.mem.indexOf(u16, source, dot) == null) return fillNumbers(source, buffer);
    var length: usize = 0;
    var parts = std.mem.splitSequence(u16, source, dot);
    var first = true;
    while (parts.next()) |part| {
        if (!first) {
            if (buffer.len - length < dot.len) return null;
            @memcpy(buffer[length..][0..dot.len], dot);
            length += dot.len;
        }
        first = false;
        const rest = buffer[length..];
        if (lookupNative(part)) |english| {
            if (rest.len < english.len) return null;
            @memcpy(rest[0..english.len], english);
            length += english.len;
        } else if (fillNumbers(part, rest)) |english| {
            length += english.len;
        } else return null;
    }
    return buffer[0..length];
}

fn isDigit(unit: u16) bool {
    return unit >= '0' and unit <= '9';
}

/// Looks `source` up with each number replaced by "{0}", "{1}", ... and puts the numbers back
/// into the translation. Numbers inside rich-text tags, such as color codes, are left alone.
fn fillNumbers(source: []const u16, buffer: []u16) ?[]const u16 {
    var key: [600]u16 = undefined;
    var numbers: [10][]const u16 = undefined;
    var count: usize = 0;
    var length: usize = 0;
    var in_tag = false;
    var i: usize = 0;
    while (i < source.len) {
        const unit = source[i];
        if (unit == '<') in_tag = true;
        if (unit == '>') in_tag = false;
        if (in_tag or !isDigit(unit)) {
            if (length == key.len) return null;
            key[length] = unit;
            length += 1;
            i += 1;
            continue;
        }
        var end = i + 1;
        while (end < source.len and isDigit(source[end])) end += 1;
        if (end + 1 < source.len and source[end] == '.' and isDigit(source[end + 1])) {
            end += 2;
            while (end < source.len and isDigit(source[end])) end += 1;
        }
        if (count == numbers.len or key.len - length < 3) return null;
        key[length..][0..3].* = .{ '{', '0' + @as(u16, @intCast(count)), '}' };
        length += 3;
        numbers[count] = source[i..end];
        count += 1;
        i = end;
    }
    if (count == 0) return null;
    const template = lookupNative(key[0..length]) orelse return null;
    length = 0;
    i = 0;
    while (i < template.len) {
        var piece: []align(1) const u16 = template[i .. i + 1];
        var step: usize = 1;
        if (template[i] == '{' and i + 2 < template.len and isDigit(template[i + 1]) and template[i + 2] == '}') {
            const index = template[i + 1] - '0';
            if (index >= count) return null;
            piece = numbers[index];
            step = 3;
        }
        if (buffer.len - length < piece.len) return null;
        @memcpy(buffer[length..][0..piece.len], piece);
        length += piece.len;
        i += step;
    }
    return buffer[0..length];
}

/// Table text for display: `lookupTable`, then the narrow form of a shop tab name.
pub fn tableText(group: []const u16, source: []const u16, buffer: []u16) ?[]align(1) const u16 {
    const english = lookupTable(group, source) orelse return null;
    return tabLabel(group, english, buffer) orelse english;
}

/// The shop's bottom tabs draw the tab number and its ring a fixed distance left of the name's
/// centre, which suits a four-character Japanese name; an English name on one line is wide
/// enough to run over them. Names from that table are returned smaller, and on two lines when
/// long, which keeps them about as wide as the layout expects.
fn tabLabel(group: []const u16, name: []align(1) const u16, buffer: []u16) ?[]const u16 {
    const utf16 = std.unicode.utf8ToUtf16LeStringLiteral;
    if (!std.mem.eql(u16, group, utf16("mall_shop_group"))) return null;
    const style = utf16("<size=19><line-height=17>");
    if (name.len > 48 or buffer.len < style.len + name.len) return null;
    for (name) |unit| if (unit == '<' or unit == '\n' or unit >= 0x2e80) return null;
    @memcpy(buffer[0..style.len], style);
    const text = buffer[style.len..][0..name.len];
    @memcpy(text, name);
    if (name.len > 14) {
        // Break at the space that leaves the two lines closest in length.
        var best: ?usize = null;
        for (text, 0..) |unit, i| {
            if (unit != ' ') continue;
            if (best == null or @max(i, text.len - 1 - i) < @max(best.?, text.len - 1 - best.?)) best = i;
        }
        if (best) |i| text[i] = '\n';
    }
    return buffer[0 .. style.len + name.len];
}

const choice_line = 15;
const choice_limit = 30;

/// The game's choice buttons count characters: they force a line break after the fifteenth
/// and cut the text after the thirtieth, adding "...". That suits Japanese; English arrives
/// split in the middle of a word. Given text of that shape this returns it as it was before:
/// the break removed, and a cut text completed from the one translation that begins with what
/// is left of it. The text component then wraps it between words.
pub fn rejoinChoice(source: []const u16, buffer: []u16) ?[]const u16 {
    const dots = std.unicode.utf8ToUtf16LeStringLiteral("...");
    const cut = source.len == choice_limit + 1 + dots.len;
    if (source.len < choice_line + 2 or (source.len > choice_limit + 1 and !cut)) return null;
    if (source[choice_line] != '\n' or buffer.len < source.len) return null;
    if (cut and !std.mem.endsWith(u16, source, dots)) return null;
    for (source, 0..) |unit, i| {
        // Text that is still Japanese keeps the game's own layout.
        if (unit >= 0x2e80 or (unit == '\n' and i != choice_line)) return null;
    }
    @memcpy(buffer[0..choice_line], source[0..choice_line]);
    const rest = source[choice_line + 1 ..];
    @memcpy(buffer[choice_line..][0..rest.len], rest);
    const joined = buffer[0 .. source.len - 1];
    if (!cut) return joined;
    const whole = completion(joined[0..choice_limit]) orelse return joined;
    if (buffer.len < whole.len) return joined;
    @memcpy(buffer[0..whole.len], whole);
    return buffer[0..whole.len];
}

/// A date the game filled into a template: its English puts a no-break space on each side of
/// the slash ("{day}\u{a0}/\u{a0}{month}"), which marks the date here and still reads as "1 / 7"
/// where no hook sees it. The game writes the day and month as plain numbers and a template
/// cannot pad them, so this returns the text with two digits in each part and the spaces gone
/// ("01/07"). An unset birthday, a question mark in each part, becomes "??/??". Null when
/// `source` holds no such date.
pub fn padDate(source: []const u16, buffer: []u16) ?[]const u16 {
    const mark = [_]u16{ 0xa0, '/', 0xa0 };
    const Unit = struct {
        fn digit(unit: u16) bool {
            return unit >= '0' and unit <= '9';
        }
        fn unknown(unit: u16) bool {
            return unit == '?' or unit == 0xff1f;
        }
    };
    const at = std.mem.indexOf(u16, source, &mark) orelse return null;
    const after = at + mark.len;
    // Each part is one question mark, or one or two digits with no third beside them (a
    // longer number is not a day or a month).
    var first = at;
    if (first > 0 and Unit.unknown(source[first - 1])) first -= 1 else {
        while (first > 0 and at - first < 2 and Unit.digit(source[first - 1])) first -= 1;
        if (first > 0 and Unit.digit(source[first - 1])) return null;
    }
    var last = after;
    if (last < source.len and Unit.unknown(source[last])) last += 1 else {
        while (last < source.len and last - after < 2 and Unit.digit(source[last])) last += 1;
        if (last < source.len and Unit.digit(source[last])) return null;
    }
    if (first == at or last == after) return null;
    if (source.len > buffer.len) return null;
    @memcpy(buffer[0..first], source[0..first]);
    var length = first;
    for ([2][]const u16{ source[first..at], source[after..last] }, 0..) |digits, index| {
        if (index == 1) {
            buffer[length] = '/';
            length += 1;
        }
        if (digits.len == 1) {
            buffer[length] = if (Unit.unknown(digits[0])) '?' else '0';
            length += 1;
        }
        for (digits) |unit| {
            buffer[length] = if (unit == 0xff1f) '?' else unit;
            length += 1;
        }
    }
    const rest = source[last..];
    @memcpy(buffer[length..][0..rest.len], rest);
    return buffer[0 .. length + rest.len];
}

/// The one longer translation that begins with `start`, or null when there is none or several.
fn completion(start: []const u16) ?[]align(1) const u16 {
    const wanted = std.mem.sliceAsBytes(start);
    const count = number(u32, data, 8);
    var found: ?[]const u8 = null;
    for (0..count) |i| {
        const entry = header_size + i * entry_size;
        const target_len = number(u32, data, entry + 20);
        if (target_len <= wanted.len) continue;
        const target = data[number(u32, data, entry + 16)..][0..target_len];
        if (!std.mem.startsWith(u8, target, wanted)) continue;
        if (found) |other| {
            if (!std.mem.eql(u8, other, target)) return null;
        } else found = target;
    }
    const bytes = found orelse return null;
    const text: [*]align(1) const u16 = @ptrCast(bytes.ptr);
    return text[0 .. bytes.len / 2];
}

fn find(catalog: []const u8, source: []const u16) ?[]align(1) const u16 {
    const bytes = std.mem.sliceAsBytes(source);
    const wanted = hash(bytes);
    const count = number(u32, catalog, 8);
    var lo: usize = 0;
    var hi: usize = count;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (number(u64, catalog, header_size + mid * entry_size) < wanted) lo = mid + 1 else hi = mid;
    }
    while (lo < count) : (lo += 1) {
        const entry = header_size + lo * entry_size;
        if (number(u64, catalog, entry) != wanted) break;
        const source_offset = number(u32, catalog, entry + 8);
        const source_len = number(u32, catalog, entry + 12);
        if (!std.mem.eql(u8, bytes, catalog[source_offset..][0..source_len])) continue;
        const target_offset = number(u32, catalog, entry + 16);
        const target_len = number(u32, catalog, entry + 20);
        const target: [*]align(1) const u16 = @ptrCast(catalog.ptr + target_offset);
        return target[0 .. target_len / 2];
    }
    return null;
}

// Required bilingual catalog shipped with the 1.1 patch.
const chs_data = @embedFile("english-chs.bin");
const chs_edits = @embedFile("edits.bin");
const chs_sep = 0x1f;

fn hasHan(source: []const u16) bool {
    for (source) |c| {
        if ((c >= 0x3400 and c <= 0x9fff) or (c >= 0xf900 and c <= 0xfaff)) return true;
    }
    return false;
}

fn chsLookup(source: []const u16, native: bool) ?[]align(1) const u16 {
    if (chs_edits.len > header_size) {
        if (find(chs_edits, source)) |result| return result;
    }
    if (native) {
        if (find(native_data, source)) |result| return result;
    }
    if (find(data, source)) |result| return result;
    if (!hasHan(source)) return null;
    return find(chs_data, source);
}

// A context entry is indexed by the group and signed language key, with the
// complete source string in its value. A changed source cannot inherit stale English.
fn chsRow(catalog: []const u8, row: []const u16, source: []const u16) ?[]align(1) const u16 {
    const stored = find(catalog, row) orelse return null;
    if (stored.len <= source.len + 1 or stored[source.len] != chs_sep) return null;
    if (!std.mem.eql(u8, std.mem.sliceAsBytes(stored[0..source.len]), std.mem.sliceAsBytes(source))) return null;
    return stored[source.len + 1 ..];
}

fn chsSpecific(group: []const u16, key: i64, source: []const u16) ?[]align(1) const u16 {
    if (group.len == 0 or group.len > 96 or !hasHan(source)) return null;
    const prefix = std.unicode.utf8ToUtf16LeStringLiteral("lang_");
    const name = if (std.mem.startsWith(u16, group, prefix)) group[prefix.len..] else group;
    var line: [120]u16 = undefined;
    line[0] = chs_sep;
    @memcpy(line[1..][0..name.len], name);
    var digits: [22]u8 = undefined;
    const formatted = std.fmt.bufPrint(&digits, "#{d}", .{key}) catch return null;
    for (formatted, 1 + name.len..) |c, i| line[i] = c;
    const row = line[0 .. 1 + name.len + formatted.len];
    if (chs_edits.len > header_size) {
        if (chsRow(chs_edits, row, source)) |en| return en;
        if (find(chs_edits, source)) |en| return en;
    }
    return chsRow(chs_data, row, source);
}

pub fn tableTextAt(group: []const u16, key: i64, source: []const u16, buffer: []u16) ?[]align(1) const u16 {
    // Keep the patch's context-dependent treatment of Off and farm size suffixes.
    const utf16 = std.unicode.utf8ToUtf16LeStringLiteral;
    if (std.mem.eql(u16, source, utf16("体型")) or
        (isCloseLabel(source) and std.mem.eql(u16, group, utf16("optionData"))))
        return tableText(group, source, buffer);
    if (chsSpecific(group, key, source)) |en| return tabLabel(group, en, buffer) orelse en;
    return tableText(group, source, buffer);
}

// The equipment panel appends a colored +level after translating item names.
fn chsUpgrade(source: []const u16, buffer: []u16) ?[]const u16 {
    const u = std.unicode.utf8ToUtf16LeStringLiteral;
    const color = u("<color=#");
    const end = u("</color>");
    if (!std.mem.endsWith(u16, source, end)) return null;
    const cut = std.mem.indexOfScalar(u16, source, '<') orelse return null;
    if (cut == 0 or !hasHan(source[0..cut])) return null;
    const suffix = source[cut..];
    if (!std.mem.startsWith(u16, suffix, color)) return null;
    const close = std.mem.indexOfScalar(u16, suffix, '>') orelse return null;
    if (close != color.len + 6 and close != color.len + 8) return null;
    for (suffix[color.len..close]) |c| {
        if (c > 127 or !std.ascii.isHex(@intCast(c))) return null;
    }
    if (close + 3 + end.len > suffix.len or suffix[close + 1] != '+') return null;
    for (suffix[close + 2 .. suffix.len - end.len]) |c| if (!isDigit(c)) return null;
    const name = lookupNative(source[0..cut]) orelse return null;
    const needed = name.len + suffix.len;
    if (needed > buffer.len) return null;
    @memcpy(buffer[0..name.len], name);
    @memcpy(buffer[name.len..needed], suffix);
    return buffer[0..needed];
}

// Some UI labels arrive decorated by the game (for example a Kibo's name).
// Only wrap an exact inner translation, never replace individual words inside prose.
fn chsWrapped(source: []const u16, buffer: []u16) ?[]const u16 {
    if (source.len < 10 or source[0] != '<' or !hasHan(source)) return null;
    const utf16 = std.unicode.utf8ToUtf16LeStringLiteral;
    const close: []const u16 = if (std.mem.startsWith(u16, source, utf16("<color=#")))
        utf16("</color>")
    else if (std.mem.startsWith(u16, source, utf16("<size=")))
        utf16("</size>")
    else
        return null;
    if (!std.mem.endsWith(u16, source, close)) return null;
    const cut = (std.mem.indexOfScalar(u16, source, '>') orelse return null) + 1;
    if (cut > 28 or cut + close.len >= source.len) return null;
    const inner = source[cut .. source.len - close.len];
    if (std.mem.indexOfAny(u16, inner, &.{ '<', '>' }) != null) return null;
    const en = lookupNative(inner) orelse return null;
    const needed = cut + en.len + close.len;
    if (needed > buffer.len) return null;
    @memcpy(buffer[0..cut], source[0..cut]);
    for (en, cut..) |c, i| buffer[i] = c;
    @memcpy(buffer[cut + en.len ..][0..close.len], close);
    return buffer[0..needed];
}
