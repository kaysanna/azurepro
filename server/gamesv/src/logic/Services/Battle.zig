const log = std.log.scoped(.@"gamesv::logic::Services::Battle");

objects: MultiArrayList(Object),
free_list: Object.List,
modified_list: Object.List,
modified_count: u32,
hatred: Hatred,
map_config: ?*const Assets.WorldMaps.Entry,
world_map_id: ?u32,
world_difficulty: ?u32,
dungeon_id: ?u32,
pet_resources: [Lineup.Formation.HeroPos.count]?PetResources,
last_energy_sequence: ?u32,

pub const init: Battle = .{
    .objects = .empty,
    .free_list = .empty,
    .modified_list = .empty,
    .modified_count = 0,
    .hatred = .init,
    .map_config = null,
    .world_map_id = null,
    .world_difficulty = null,
    .dungeon_id = null,
    .pet_resources = @splat(null),
    .last_energy_sequence = null,
};

const PetResources = struct {
    guid: u64,
    owner: tables.hero.Id,
    max_hp: u32,
    hp: big_world.Hp,
    energy: Energy = .{ .hundredths = 0, .authoritative = true, .dirty = true },
    recovering: bool = false,
    last_report: ?u32 = null,
    send_knockdown: bool = false,
    send_recovery_hp: ?u32 = null,

    fn acceptReport(pet: *PetResources, sequence: u32, current: *[Lineup.Formation.HeroPos.count]?*PetResources) bool {
        if (std.mem.findScalar(?*PetResources, current, pet) != null) return true;
        if (pet.last_report) |last| {
            if (@as(i32, @bitCast(sequence -% last)) <= 0) return false;
        }
        const slot = std.mem.findScalar(?*PetResources, current, null).?;
        current[slot] = pet;
        pet.last_report = sequence;
        return true;
    }
};

pub const Hatred = enum(u32) {
    pub const init: Hatred = .reset_acknowledged;

    reset_pending = 0,
    reset_acknowledged = std.math.maxInt(u32),
    _,

    pub const Ack = enum {
        nothing,
        reset,
    };

    pub fn triggerMany(h: *Hatred, count: u32) void {
        h.* = switch (h.*) {
            .reset_pending, .reset_acknowledged => @enumFromInt(@min(std.math.maxInt(u32) - 1, count)),
            _ => |active| @enumFromInt(@min(std.math.maxInt(u32) - 1, @intFromEnum(active) +| count)),
        };
    }

    pub fn decrement(h: *Hatred) void {
        h.* = switch (h.*) {
            .reset_pending, .reset_acknowledged => |unchanged| unchanged,
            _ => @enumFromInt(@intFromEnum(h.*) -| 1),
        };
    }

    pub fn acknowledge(h: *Hatred) Ack {
        switch (h.*) {
            .reset_pending => {
                h.* = .reset_acknowledged;
                return .reset;
            },
            .reset_acknowledged, _ => return .nothing,
        }
    }
};

pub const Object = struct {
    uuid: Uuid,
    hp: big_world.Hp,
    sp: big_world.Sp,
    phases: ?EnemyPhases,
    hit_history: RecentHitIds,
    energy: Energy,
    engaged: bool,

    next: OptionalIndex,
    state: State,

    pub const State = enum { idle, free, modified };

    pub const OptionalIndex = enum(u32) {
        none = std.math.maxInt(u32),
        _,

        pub fn toInt(oi: OptionalIndex) u32 {
            debug.assert(oi != .none);
            return @intFromEnum(oi);
        }

        pub fn fromInt(int: u32) OptionalIndex {
            debug.assert(int != std.math.maxInt(u32));
            return @enumFromInt(int);
        }
    };

    pub const List = struct {
        pub const empty: List = .{ .head = .none };

        head: OptionalIndex,

        pub fn pop(list: *List, storage: []const OptionalIndex) OptionalIndex {
            const head = list.head;

            list.head = switch (head) {
                .none => .none,
                _ => storage[head.toInt()],
            };

            return head;
        }

        pub fn prepend(list: *List, storage: []OptionalIndex, index: u32) void {
            storage[index] = list.head;
            list.head = .fromInt(index);
        }
    };

    pub const Iterator = struct {
        list: *Object.List,
        storage: []OptionalIndex,
        state_list: []Object.State,

        pub fn next(it: Iterator) ?u32 {
            switch (it.list.pop(it.storage)) {
                .none => return null,
                _ => |i| {
                    const index = i.toInt();

                    it.state_list[index] = .idle;
                    return index;
                },
            }
        }
    };

    pub fn Batch(capacity: usize) type {
        return struct {
            pub const init: @This() = .{
                .uuid_list = undefined,
                .hp_list = undefined,
                .sp_list = undefined,
                .phase_list = undefined,
                .count = 0,
            };

            uuid_list: [capacity]Uuid,
            hp_list: [capacity]big_world.Hp,
            sp_list: [capacity]big_world.Sp,
            phase_list: [capacity]?EnemyPhases,
            count: u32,

            pub fn add(batch: *@This(), uuid: Uuid, hp: big_world.Hp, sp: big_world.Sp) void {
                debug.assert(batch.count < capacity);

                const i = batch.count;
                batch.uuid_list[i] = uuid;
                batch.hp_list[i] = hp;
                batch.sp_list[i] = sp;
                batch.phase_list[i] = null;

                batch.count += 1;
            }

            fn addEnemy(batch: *@This(), uuid: Uuid, resources: EnemyResources) void {
                batch.add(uuid, resources.hp, resources.sp);
                batch.phase_list[batch.count - 1] = resources.phases;
            }

            pub fn toSlices(batch: *const @This()) Slices {
                return .{
                    .count = batch.count,
                    .uuid = &batch.uuid_list,
                    .hp = &batch.hp_list,
                    .sp = &batch.sp_list,
                    .phases = &batch.phase_list,
                };
            }
        };
    }

    pub const Slices = struct {
        count: u32,
        uuid: [*]const Uuid,
        hp: [*]const big_world.Hp,
        sp: [*]const big_world.Sp,
        phases: [*]const ?EnemyPhases,
    };
};

const RecentHitIds = struct {
    ids: [128]u32 = @splat(0),
    next: u7 = 0,

    fn accept(history: *RecentHitIds, damage_id: ?u32) bool {
        const id = damage_id orelse return true;
        if (id == 0 or id > 0x7fff_ffff) return true;
        if (std.mem.findScalar(u32, &history.ids, id) != null) return false;
        history.ids[history.next] = id;
        history.next +%= 1;
        return true;
    }
};

const Energy = struct {
    const scale = 100;
    const max = @intFromEnum(big_world.Sp.full) * scale;

    hundredths: u32,
    authoritative: bool = false,
    dirty: bool = false,

    fn init(sp: big_world.Sp) Energy {
        return .{ .hundredths = sp.toInt() * scale };
    }
};

const Frame = struct {
    participators: []const u64,

    pub fn fromReduce(message: *const pb.BattleInfoReduce) Frame {
        return .{ .participators = message.uint64_dic.items };
    }

    pub fn getParticipatorAt(frame: *const Frame, index: usize) ?Uuid {
        return if (index == 0 or frame.participators.len <= index - 1)
            null
        else
            @bitCast(frame.participators[index - 1]);
    }
};

pub const ReportSource = struct {
    player: logic.PlayerStore.ID,
    sequence: u32,
    summons: ?*@import("JpSummons.zig") = null,
};

pub fn deinit(battle: *Battle, gpa: Allocator) void {
    battle.objects.deinit(gpa);
}

pub fn trackVisibleHitTargets(
    battle: *Battle,
    gpa: Allocator,
    message: *const pb.BattleInfoReduce,
    visible: *const std.AutoHashMapUnmanaged(u64, logic.Services.WorldObject),
) Allocator.Error!void {
    const frame: Frame = .fromReduce(message);
    for (message.battle_info.items) |info| {
        const hurt = info.hurt_info orelse continue;
        if (comptime proto.is_jp) if (@import("JpWeakness.zig").isReport(hurt)) continue;
        const uuid = frame.getParticipatorAt(hurt.tar_id orelse 0) orelse continue;
        if (!uuid.isWorldEnemy() or !visible.contains(uuid.toInt())) continue;
        if (std.mem.findScalar(Uuid, battle.objects.items(.uuid), uuid) != null) continue;
        const resources = battle.enemyResources(uuid) orelse continue;
        var batch: Object.Batch(1) = .init;
        batch.addEnemy(uuid, resources);
        try battle.add(gpa, batch.toSlices());
    }
}

pub fn reduce(
    battle: *Battle,
    message: *const pb.BattleInfoReduce,
    confirmed_hurts: ?*std.ArrayList(pb.BattleInfoData),
    visible: ?*const std.AutoHashMapUnmanaged(u64, logic.Services.WorldObject),
    report_source: ?ReportSource,
) void {
    const frame: Frame = .fromReduce(message);
    const slice = battle.objects.slice();
    const hp_list = slice.items(.hp);
    const uuid_list = slice.items(.uuid);
    const phase_list = slice.items(.phases);
    var accepted_energy_sequence = false;
    var accepted_pet_reports: [Lineup.Formation.HeroPos.count]?*PetResources = @splat(null);

    for (message.battle_info.items) |info| if (info.hurt_info) |hurt| {
        if (comptime proto.is_jp) if (@import("JpWeakness.zig").isReport(hurt)) continue;
        const target_uuid = frame.getParticipatorAt(hurt.tar_id orelse 0);
        if (comptime proto.is_jp) if (target_uuid) |uuid| {
            if (isPetRecoverySnapshot(hurt)) {
                if (report_source) |source| if (battle.petResources(uuid.toInt())) |pet| {
                    if (pet.acceptReport(source.sequence, &accepted_pet_reports))
                        battle.completePetRecovery(pet, hurt.cur_hp.?, source.player);
                };
                continue;
            }
        };
        if (comptime proto.is_jp) if (hurt.delta_sp) |delta| {
            if (hurt.hp_change == null and hurt.dmg_inc_id == null and hurt.cur_hp == null and
                hurt.tar_sp == null and hurt.from_sp == null and hurt.tar_id == hurt.from_id and
                hurt.shield_chg.items.len == 0 and hurt.shield_cur.items.len == 0)
            {
                if (report_source) |source| {
                    if (target_uuid) |uuid| if (battle.ownedHeroIndex(uuid, source.player)) |index| {
                        if (accepted_energy_sequence or battle.acceptEnergySequence(source.sequence)) {
                            accepted_energy_sequence = true;
                            battle.applyEnergy(index, delta);
                        }
                    } else if (battle.petResources(uuid.toInt())) |pet| {
                        if (battle.ownedHeroIndex(.hero(source.player, pet.owner), source.player) != null and
                            !pet.recovering and pet.hp.aliveState() == .alive and
                            pet.acceptReport(source.sequence, &accepted_pet_reports))
                        {
                            applyPetEnergy(pet, delta);
                        }
                    };
                }
                continue;
            }
        };
        const target = if (target_uuid) |uuid| std.mem.findScalar(Uuid, uuid_list, uuid) else null;
        var accepted = false;
        if (target) |index| {
            const uuid = uuid_list[index];
            const engaged = slice.items(.engaged)[index];
            accepted = slice.items(.state)[index] != .free and
                (!uuid.isWorldEnemy() or visible == null or visible.?.contains(uuid.toInt()) or
                    (engaged and !uuid.isTaskMonster()));
            if (accepted) {
                const apply = if (phase_list[index]) |*phases|
                    phases.acceptDamage(hurt.dmg_inc_id) and phases.pending == null
                else
                    !proto.is_jp or slice.items(.hit_history)[index].accept(hurt.dmg_inc_id);
                if (apply) if (hurt.hp_change) |delta| {
                    const was_dead = hp_list[index].aliveState() == .dead;
                    _ = battle.markModified(@intCast(index));
                    hp_list[index].change(delta);
                    if (!was_dead and hp_list[index].aliveState() == .dead) {
                        if (phase_list[index] != null and phase_list[index].?.hasNext()) {
                            const source = frame.getParticipatorAt(hurt.from_id orelse 0);
                            phase_list[index].?.queueAdvance(if (source) |actor| actor.toInt() else null);
                        } else if (engaged) battle.hatred.decrement();
                    }
                };
                if (confirmed_hurts) |confirmed| {
                    var applied = hurt;
                    applied.cur_hp = hp_list[index].toInt();
                    applied.from_hp = null;
                    if (!apply) {
                        applied.hp_change = 0;
                        applied.shield_chg = .empty;
                    }
                    confirmed.appendAssumeCapacity(.{ .hurt_info = applied });
                }
                if (!apply and phase_list[index] == null) continue;
            }
        } else if (comptime proto.is_jp) {
            if (target_uuid) |uuid| {
                if (battle.petResources(uuid.toInt())) |pet| {
                    const fresh = if (report_source) |source| pet.acceptReport(source.sequence, &accepted_pet_reports) else true;
                    if (fresh) applyPetHit(pet, hurt, report_source != null);
                    accepted = true;
                    if (confirmed_hurts) |confirmed| {
                        var applied = hurt;
                        applied.cur_hp = pet.hp.toInt();
                        applied.from_hp = null;
                        if (!fresh) {
                            applied.hp_change = 0;
                            applied.shield_chg = .empty;
                        }
                        confirmed.appendAssumeCapacity(.{ .hurt_info = applied });
                    }
                } else if (report_source) |source| {
                    if (source.summons) |summons| {
                        if (summons.applyMonsterHit(uuid.toInt(), hurt)) |applied| {
                            accepted = true;
                            if (confirmed_hurts) |confirmed| confirmed.appendAssumeCapacity(.{ .hurt_info = applied });
                        }
                    }
                }
            }
        }
        if (comptime proto.is_jp) {
            if (accepted) battle.applySp(&frame, hurt.tar_id, hurt.tar_sp);
            battle.applySp(&frame, hurt.from_id, hurt.from_sp);
        } else {
            battle.applySp(&frame, hurt.from_id, hurt.from_sp);
            if (accepted) battle.applySp(&frame, hurt.tar_id, hurt.tar_sp);
        }
    };
}

pub fn advanceEnemyPhases(battle: *Battle, arena: Allocator) Allocator.Error!pb.SCObjBattlePhaseInfoSync {
    const slice = battle.objects.slice();
    const phases = slice.items(.phases);
    var count: usize = 0;
    var next = battle.modified_list.head;
    while (next != .none) {
        const index = next.toInt();
        if (phases[index] != null and phases[index].?.pending != null) count += 1;
        next = slice.items(.next)[index];
    }
    if (count == 0) return .{};
    var infos: std.ArrayList(pb.ObjBattlePhaseInfo) = try .initCapacity(arena, count);
    next = battle.modified_list.head;
    while (next != .none) {
        const index = next.toInt();
        if (phases[index]) |*current| {
            if (current.advance(slice.items(.uuid)[index].toInt())) |info| {
                slice.items(.hp)[index] = @enumFromInt(info.max_hp.?);
                infos.appendAssumeCapacity(info);
            }
        }
        next = slice.items(.next)[index];
    }
    return .{ .infos = infos };
}

fn markModified(battle: *Battle, index: u32) bool {
    const slice = battle.objects.slice();
    const states = slice.items(.state);
    switch (states[index]) {
        .idle => {
            states[index] = .modified;
            battle.modified_list.prepend(slice.items(.next), index);
            battle.modified_count += 1;
        },
        .modified => {},
        .free => return false,
    }
    return true;
}

fn applySp(battle: *Battle, frame: *const Frame, participant: ?u64, value: ?i32) void {
    const raw = value orelse return;
    if (raw < 0) return;
    const uuid = frame.getParticipatorAt(participant orelse 0) orelse return;
    const slice = battle.objects.slice();
    const index = std.mem.findScalar(Uuid, slice.items(.uuid), uuid) orelse return;
    const energy = &slice.items(.energy)[index];
    if (energy.authoritative or !battle.markModified(@intCast(index))) return;
    energy.hundredths = @min(Energy.max, @as(u32, @intCast(raw)));
    slice.items(.sp)[index] = .fromInt(energy.hundredths / Energy.scale);
}

fn ownedHeroIndex(battle: *const Battle, uuid: Uuid, player: logic.PlayerStore.ID) ?u32 {
    const hero_id = std.enums.fromInt(tables.hero.Id, uuid.config_id) orelse return null;
    if (uuid != Uuid.hero(player, hero_id)) return null;
    const slice = battle.objects.slice();
    const index = std.mem.findScalar(Uuid, slice.items(.uuid), uuid) orelse return null;
    if (slice.items(.state)[index] == .free or slice.items(.hp)[index].aliveState() != .alive) return null;
    return @intCast(index);
}

fn acceptEnergySequence(battle: *Battle, seq: u32) bool {
    if (battle.last_energy_sequence) |last| {
        if (@as(i32, @bitCast(seq -% last)) <= 0) return false;
    }
    battle.last_energy_sequence = seq;
    return true;
}

fn applyEnergy(battle: *Battle, index: u32, delta: i32) void {
    const slice = battle.objects.slice();
    const energy = &slice.items(.energy)[index];
    energy.authoritative = true;
    const next: i64 = @as(i64, energy.hundredths) + delta;
    energy.hundredths = @intCast(std.math.clamp(next, 0, Energy.max));
    const next_display: big_world.Sp = .fromInt(energy.hundredths / Energy.scale);
    const display = &slice.items(.sp)[index];
    if (display.* == next_display) return;
    display.* = next_display;
    energy.dirty = true;
    _ = battle.markModified(index);
}

fn applyPetEnergy(pet: *PetResources, delta: i32) void {
    const previous = pet.energy.hundredths / Energy.scale;
    pet.energy.hundredths = @intCast(std.math.clamp(@as(i64, pet.energy.hundredths) + delta, 0, Energy.max));
    if (pet.energy.hundredths / Energy.scale != previous) pet.energy.dirty = true;
}

pub fn takePetEnergy(battle: *Battle, arena: Allocator) Allocator.Error!pb.SCObjBattleInfoSync {
    var infos: std.ArrayList(pb.ObjBattleInfo) = .empty;
    for (&battle.pet_resources) |*slot| if (slot.*) |*pet| {
        if (!pet.energy.dirty) continue;
        try infos.append(arena, .{ .uuid = pet.guid, .sp = pet.energy.hundredths / Energy.scale });
        pet.energy.dirty = false;
    };
    return .{ .infos = infos };
}

pub fn spendPetUltimateEnergy(battle: *Battle, guid: u64, source: ReportSource) bool {
    const pet = battle.petResources(guid) orelse return false;
    if (pet.recovering or pet.hp.aliveState() != .alive or pet.energy.hundredths < Energy.max or
        battle.ownedHeroIndex(.hero(source.player, pet.owner), source.player) == null) return false;
    if (pet.last_report) |last| if (@as(i32, @bitCast(source.sequence -% last)) <= 0) return false;
    pet.last_report = source.sequence;
    applyPetEnergy(pet, -@as(i32, Energy.max));
    return true;
}

pub fn takeEnergyChanged(battle: *Battle, index: u32) bool {
    const changed = &battle.objects.items(.energy)[index].dirty;
    const was_changed = changed.*;
    changed.* = false;
    return was_changed;
}

pub fn isAlive(battle: *const Battle, uuid: Uuid) bool {
    const index = std.mem.findScalar(Uuid, battle.objects.items(.uuid), uuid) orelse return false;
    return battle.objects.items(.state)[index] != .free and
        battle.objects.items(.hp)[index].aliveState() == .alive;
}

pub fn isEngagedEnemyAlive(battle: *const Battle, uuid: Uuid) bool {
    if (!uuid.isWorldEnemy()) return false;
    const index = std.mem.findScalar(Uuid, battle.objects.items(.uuid), uuid) orelse return false;
    return battle.objects.items(.engaged)[index] and
        battle.objects.items(.state)[index] != .free and
        battle.objects.items(.hp)[index].aliveState() == .alive;
}

pub fn setHeroResources(battle: *Battle, uuid: Uuid, hp: big_world.Hp, sp: big_world.Sp) void {
    if (uuid.object_type.toFightObjType() != .FO_Hero) return;
    const index = std.mem.findScalar(Uuid, battle.objects.items(.uuid), uuid) orelse return;
    if (!battle.markModified(@intCast(index))) return;
    battle.objects.items(.hp)[index] = @enumFromInt(@divFloor(hp.toInt(), 10_000));
    if (battle.objects.items(.sp)[index] != sp)
        battle.objects.items(.energy)[index] = .init(sp);
    battle.objects.items(.sp)[index] = sp;
}

pub fn prepareEndgameHero(battle: *Battle, uuid: Uuid, hp: big_world.Hp) void {
    battle.setHeroResources(uuid, hp, .full);
    const index = std.mem.findScalar(Uuid, battle.objects.items(.uuid), uuid) orelse return;
    battle.objects.items(.energy)[index] = .{ .hundredths = Energy.max, .authoritative = true };
}

pub fn prepareEndgamePets(battle: *Battle) void {
    for (&battle.pet_resources) |*slot| if (slot.*) |*pet| {
        pet.energy = .{ .hundredths = Energy.max, .authoritative = true, .dirty = true };
    };
}

pub fn reviveParty(battle: *Battle, player_store: *logic.PlayerStore) std.EnumSet(tables.hero.Id) {
    return battle.restorePartyHealth(player_store, true);
}

pub fn recoverParty(battle: *Battle, player_store: *logic.PlayerStore) std.EnumSet(tables.hero.Id) {
    return battle.restorePartyHealth(player_store, false);
}

fn restorePartyHealth(
    battle: *Battle,
    player_store: *const logic.PlayerStore,
    dead_only: bool,
) std.EnumSet(tables.hero.Id) {
    var restored: std.EnumSet(tables.hero.Id) = .initEmpty();
    const slice = battle.objects.slice();
    for (slice.items(.uuid), 0..) |uuid, index| {
        if (slice.items(.state)[index] == .free or
            uuid.player_id != player_store.id.toInt() or
            uuid.object_type.toFightObjType() != .FO_Hero) continue;
        const current = slice.items(.hp)[index];
        if (dead_only and current.aliveState() != .dead) continue;
        const hero_id = std.enums.fromInt(tables.hero.Id, uuid.config_id) orelse continue;
        if (!player_store.hero.item_map.contains(hero_id)) continue;
        const hp: big_world.Hp = @enumFromInt(big_world.getHeroMaxHp(player_store, hero_id));
        if (@divFloor(hp.toInt(), 10_000) <= current.toInt()) continue;
        battle.setHeroResources(uuid, hp, slice.items(.sp)[index]);
        restored.insert(hero_id);
    }
    return restored;
}

pub fn drainSp(battle: *Battle, uuid: Uuid) void {
    const slice = battle.objects.slice();
    const uuid_list = slice.items(.uuid);
    const state_list = slice.items(.state);
    const node_list = slice.items(.next);
    const sp_list = slice.items(.sp);

    const index: u32 = @intCast(std.mem.findScalar(Uuid, uuid_list, uuid) orelse return);

    modify: switch (state_list[index]) {
        .idle => {
            state_list[index] = .modified;
            battle.modified_list.prepend(node_list, index);
            battle.modified_count += 1;
            continue :modify .modified;
        },
        .modified => sp_list[index] = .exhausted,
        .free => {},
    }
}

pub fn spendUltimateEnergy(battle: *Battle, uuid: Uuid, source: ReportSource) bool {
    const index = battle.ownedHeroIndex(uuid, source.player) orelse return false;
    if (battle.objects.items(.energy)[index].hundredths < Energy.max) return false;
    if (!battle.acceptEnergySequence(source.sequence)) return false;
    battle.applyEnergy(index, -@as(i32, Energy.max));
    return true;
}

pub fn reset(
    battle: *Battle,
    gpa: Allocator,
    player_store: *logic.PlayerStore,
) Allocator.Error!void {
    const map_id = player_store.world.maps.get(player_store.world.attrs.active_kind).?.id;
    return battle.resetForMap(gpa, player_store, map_id, null);
}

pub fn resetForMap(
    battle: *Battle,
    gpa: Allocator,
    player_store: *logic.PlayerStore,
    map_id: u32,
    dungeon_id: ?u32,
) Allocator.Error!void {
    battle.objects.clearRetainingCapacity();
    battle.free_list.head = .none;
    battle.modified_list.head = .none;
    battle.modified_count = 0;
    battle.hatred = .init;
    battle.pet_resources = @splat(null);
    if (comptime proto.is_jp) {
        battle.world_map_id = map_id;
        battle.world_difficulty = player_store.world.difficultyForMap(map_id);
        battle.dungeon_id = dungeon_id;
    }

    try battle.syncFormation(gpa, player_store);
}

pub fn syncFormation(
    battle: *Battle,
    gpa: Allocator,
    player_store: *const logic.PlayerStore,
) Allocator.Error!void {
    battle.syncPets(player_store);
    const formation_group = player_store.lineup.group_map.getPtrConst(.world).?;
    const heros = &formation_group.formation_heros[formation_group.cur_formation];
    const slice = battle.objects.slice();
    const uuids = slice.items(.uuid);

    var batch: Object.Batch(Lineup.Formation.HeroPos.count) = .init;
    var active_buffer: [Lineup.Formation.HeroPos.count]Uuid = undefined;
    var active: std.ArrayList(Uuid) = .initBuffer(&active_buffer);

    for (heros) |hero_pos| if (hero_pos.toHeroId()) |hero_id| {
        const hero = player_store.hero.item_map.get(hero_id) orelse continue;
        const uuid: Uuid = .hero(player_store.id, hero_id);
        if (std.mem.findScalar(Uuid, active.items, uuid) != null) continue;
        active.appendAssumeCapacity(uuid);
        if (std.mem.findScalar(Uuid, uuids, uuid) != null) continue;
        var saved_hp = hero.hp.toInt();
        if (comptime proto.is_jp) saved_hp = @min(saved_hp, big_world.getHeroMaxHp(player_store, hero_id));
        batch.add(uuid, @enumFromInt(@divFloor(saved_hp, 10_000)), hero.sp);
    };

    try battle.objects.ensureUnusedCapacity(gpa, batch.count);
    for (battle.objects.items(.uuid), 0..) |uuid, index| {
        if (uuid.player_id != player_store.id.toInt() or uuid.object_type.toFightObjType() != .FO_Hero) continue;
        if (std.mem.findScalar(Uuid, active.items, uuid) == null) {
            battle.freeObject(@intCast(index));
        } else {
            _ = battle.markModified(@intCast(index));
        }
    }
    try battle.add(gpa, batch.toSlices());
}

pub fn syncPets(battle: *Battle, player: *const logic.PlayerStore) void {
    if (comptime !proto.is_jp) return;
    const group = player.lineup.group_map.getPtrConst(.world) orelse return;
    var next: @TypeOf(battle.pet_resources) = @splat(null);
    for (group.formation_heros[group.cur_formation], &next) |pos, *slot| {
        const owner = pos.toHeroId() orelse continue;
        const hero = player.hero.item_map.get(owner) orelse continue;
        if (hero.pet_id == 0) continue;
        const id: logic.PlayerStore.Pet.ID = @bitCast(hero.pet_id);
        const pet = player.pet.item_map.get(id) orelse continue;
        if (pet_combat.boundHero(player, id, pet) != owner) continue;
        const max_hp = pet_combat.maxHp(player, id, pet) orelse continue;
        if (battle.petResources(hero.pet_id)) |previous| {
            if (previous.owner == owner) {
                slot.* = previous.*;
                slot.*.?.max_hp = max_hp;
                continue;
            }
        }
        slot.* = .{ .guid = hero.pet_id, .owner = owner, .max_hp = max_hp, .hp = @enumFromInt(max_hp) };
    }
    battle.pet_resources = next;
}

fn petResources(battle: *Battle, guid: u64) ?*PetResources {
    for (&battle.pet_resources) |*slot| {
        if (slot.*) |*pet| if (pet.guid == guid) return pet;
    }
    return null;
}

pub fn hasActivePet(battle: *Battle, guid: u64) bool {
    return battle.petResources(guid) != null;
}

pub fn isActivePetAlive(battle: *Battle, guid: u64) bool {
    const pet = battle.petResources(guid) orelse return false;
    return !pet.recovering and pet.hp.aliveState() == .alive;
}

fn applyPetHit(pet: *PetResources, hurt: pb.HurtInfo, notify: bool) void {
    const was_alive = pet.hp.aliveState() == .alive;
    if (hurt.cur_hp) |snapshot| {
        pet.hp = @enumFromInt(snapshot);
    } else if (hurt.hp_change) |delta| {
        const limit = @max(pet.max_hp, pet.hp.toInt());
        pet.hp.change(delta);
        pet.hp = @enumFromInt(@min(pet.hp.toInt(), limit));
    }
    if (notify and was_alive and hurt.cur_hp == 0 and !pet.recovering) {
        pet.recovering = true;
        pet.send_knockdown = true;
    }
}

fn isPetRecoverySnapshot(hurt: pb.HurtInfo) bool {
    return hurt.from_id != null and hurt.from_id == hurt.tar_id and hurt.cur_hp != null and
        hurt.hp_change == null and hurt.from_hp == null and hurt.dmg_inc_id == null and
        hurt.from_sp == null and hurt.tar_sp == null and hurt.delta_sp == null and
        hurt.change_break_val == null and hurt.real_damage == null and hurt.is_break == null and
        hurt.skill_id == null and hurt.cur_phase == null and hurt.verify_info == null and
        hurt.element_tempId == null and hurt.element_uniqueId == null and hurt.hpLocked == null and
        hurt.dps_debug_info == null and hurt.shield_chg.items.len == 0 and hurt.shield_cur.items.len == 0;
}

fn completePetRecovery(battle: *Battle, pet: *PetResources, hp: u32, player: logic.PlayerStore.ID) void {
    if (!pet.recovering or pet.send_knockdown or hp == 0 or !battle.isAlive(Uuid.hero(player, pet.owner))) return;
    pet.hp = @enumFromInt(hp);
    pet.recovering = false;
    pet.send_recovery_hp = hp;
}

pub fn takePetTransitions(battle: *Battle, arena: Allocator, transition: enum { recovery, knockdown }) Allocator.Error!pb.SCObjBattleInfoSync {
    var infos: std.ArrayList(pb.ObjBattleInfo) = .empty;
    for (&battle.pet_resources) |*slot| if (slot.*) |*pet| {
        const hp, const alive_state = switch (transition) {
            .recovery => .{ pet.send_recovery_hp orelse continue, big_world.Hp.AliveState.alive },
            .knockdown => .{ if (pet.send_knockdown) @as(u32, 0) else continue, big_world.Hp.AliveState.dead },
        };
        try infos.append(arena, .{ .uuid = pet.guid, .hp = hp, .alive_state = alive_state.toAliveStateType() });
        switch (transition) {
            .recovery => pet.send_recovery_hp = null,
            .knockdown => pet.send_knockdown = false,
        }
    };
    return .{ .infos = infos };
}

pub fn modified(battle: *Battle) Object.Iterator {
    battle.modified_count = 0;

    const slice = battle.objects.slice();

    return .{
        .list = &battle.modified_list,
        .storage = slice.items(.next),
        .state_list = slice.items(.state),
    };
}

fn add(battle: *Battle, gpa: Allocator, slices: Object.Slices) Allocator.Error!void {
    var allocated: ?u32 = null;

    var i: u32 = 0;
    while (i < slices.count) : (i += 1) {
        const index: u32 = if (allocated) |allocated_index| allocated: {
            allocated = allocated_index + 1;
            break :allocated allocated_index;
        } else switch (battle.free_list.pop(battle.objects.items(.next))) {
            _ => |oi| oi.toInt(),
            .none => allocation: {
                const needed = slices.count - i;

                try battle.objects.ensureUnusedCapacity(gpa, needed);

                allocated = @truncate(battle.objects.len + 1);
                battle.objects.len += needed;

                break :allocation allocated.? - 1;
            },
        };

        battle.objects.set(index, .{
            .uuid = slices.uuid[i],
            .hp = slices.hp[i],
            .sp = slices.sp[i],
            .phases = slices.phases[i],
            .hit_history = .{},
            .energy = .init(slices.sp[i]),
            .engaged = false,
            .next = .none,
            .state = .modified,
        });

        battle.modified_list.prepend(battle.objects.items(.next), index);
    }

    battle.modified_count += slices.count;
}

pub fn instantiateEnemyGroup(battle: *Battle, gpa: Allocator, group: Uuid) Allocator.Error!void {
    if (!group.isWorldEnemy()) return;
    const id = group.player_id;
    const config = battle.map_config orelse return;
    const point = config.getPoint(id) orelse return;
    const enemy_group = tables.world_enemy_group.getById(point.config.expand_id) orelse return;
    if (battle.isEnemyGroupEngaged(group)) return;
    for (enemy_group.enemy_list) |pack_id| {
        const pack = tables.enemy_pack.getById(pack_id) orelse return;
        _ = tables.enemy.getById(pack.enemy_id) orelse return;
    }
    try battle.objects.ensureUnusedCapacity(gpa, enemy_group.enemy_list.len);

    log.debug("instantiating group {d} of {d} monsters", .{ id, enemy_group.enemy_list.len });

    const batch_size: usize = 12;
    var batch: Object.Batch(batch_size) = .init;

    var i: u24 = 0;
    while (i < enemy_group.enemy_list.len) : (i += 1) {
        const uuid: Uuid = .{ .player_id = id, .config_id = i, .object_type = group.object_type };
        if (std.mem.findScalar(Uuid, battle.objects.items(.uuid), uuid) != null) continue;
        const enemy_pack = tables.enemy_pack.getById(enemy_group.enemy_list[i]) orelse return;
        const enemy = tables.enemy.getById(enemy_pack.enemy_id) orelse return;

        batch.addEnemy(uuid, battle.initialEnemyResources(config, &point, &enemy_pack, &enemy));

        if (batch.count == batch_size) {
            try battle.add(gpa, batch.toSlices());
            batch.count = 0;
        }
    } else if (batch.count != 0)
        try battle.add(gpa, batch.toSlices());

    var alive_count: u32 = 0;
    const slice = battle.objects.slice();
    for (slice.items(.uuid), slice.items(.hp), slice.items(.engaged)) |uuid, hp, *engaged| {
        if (!uuid.sameEnemyGroup(group)) continue;
        engaged.* = true;
        if (hp.aliveState() == .alive) alive_count += 1;
    }
    battle.hatred.triggerMany(alive_count);
}

pub const EnemyResources = struct {
    hp: big_world.Hp,
    sp: big_world.Sp = .exhausted,
    phases: ?EnemyPhases = null,

    pub fn phaseSnapshot(resources: EnemyResources, uuid: Uuid) ?pb.ObjBattlePhaseInfo {
        const phases = resources.phases orelse return null;
        return phases.snapshot(uuid.toInt());
    }
};

const enemies = @import("BattleEnemies.zig");
const initialEnemyResources = enemies.initialEnemyResources;
pub const enemyResources = enemies.enemyResources;
pub const enemyLevel = enemies.enemyLevel;
pub const worldEnemySummonSource = enemies.worldEnemySummonSource;
pub const jpWeaknessProfile = enemies.jpWeaknessProfile;

pub fn resetEnemyGroup(battle: *Battle, group: Uuid) void {
    battle.removeEnemies(group);
}

pub fn resetHatred(battle: *Battle) void {
    battle.removeEnemies(null);
}

fn removeEnemies(battle: *Battle, group: ?Uuid) void {
    const slice = battle.objects.slice();
    const uuids = slice.items(.uuid);
    const states = slice.items(.state);
    for (uuids, 0..) |uuid, at| {
        if (states[at] == .free or !uuid.isWorldEnemy() or
            (group != null and !uuid.sameEnemyGroup(group.?))) continue;
        if (slice.items(.engaged)[at] and slice.items(.hp)[at].aliveState() != .dead) battle.hatred.decrement();
        battle.freeObject(@intCast(at));
    }
}

fn freeObject(battle: *Battle, index: u32) void {
    const slice = battle.objects.slice();
    const states = slice.items(.state);
    if (states[index] == .modified) battle.removeModified(index);
    slice.items(.uuid)[index] = .zero;
    states[index] = .free;
    battle.free_list.prepend(slice.items(.next), index);
}

fn removeModified(battle: *Battle, index: u32) void {
    const nodes = battle.objects.items(.next);
    var previous: ?u32 = null;
    var current = battle.modified_list.head;
    while (current != .none) {
        const at = current.toInt();
        if (at == index) {
            if (previous) |prev| nodes[prev] = nodes[at] else battle.modified_list.head = nodes[at];
            battle.modified_count -= 1;
            return;
        }
        previous = at;
        current = nodes[at];
    }
    unreachable;
}

fn isEnemyGroupEngaged(battle: *const Battle, group: Uuid) bool {
    for (battle.objects.items(.uuid), battle.objects.items(.engaged)) |uuid, engaged| {
        if (engaged and uuid.sameEnemyGroup(group)) return true;
    }
    return false;
}

pub fn syncHeroes(battle: *const Battle, player_store: *logic.PlayerStore) bool {
    var changed = false;
    const slice = battle.objects.slice();
    for (slice.items(.uuid), 0..) |uuid, index| {
        if (slice.items(.state)[index] == .free or uuid.player_id != player_store.id.toInt() or
            uuid.object_type.toFightObjType() != .FO_Hero) continue;
        const hero_id = std.enums.fromInt(tables.hero.Id, uuid.config_id) orelse continue;
        const hero = player_store.hero.item_map.getPtr(hero_id) orelse continue;
        const hp: big_world.Hp = @enumFromInt(slice.items(.hp)[index].toInt() *| @as(u32, 10_000));
        const sp = slice.items(.sp)[index];
        if (hero.hp != hp or hero.sp != sp) {
            hero.hp = hp;
            hero.sp = sp;
            changed = true;
        }
    }
    return changed;
}

const Uuid = logic.Uuid;
const EnemyPhases = @import("JpEnemyPhases.zig");
const Lineup = logic.PlayerStore.Lineup;

const Allocator = std.mem.Allocator;
const MultiArrayList = std.MultiArrayList;

const pb = proto.pb;
const big_world = logic.big_world;
const pet_combat = @import("../jp_pet_combat.zig");

const debug = std.debug;

const Assets = @import("../../Assets.zig");
const tables = @import("../../tables.zig");
const logic = @import("../../logic.zig");
const proto = @import("proto");
const std = @import("std");
const Battle = @This();
