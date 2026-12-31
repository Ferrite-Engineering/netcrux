// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// How serious a power and ground finding is.
enum PowerGroundSeverity {
  /// A supply pin that is certainly wrong: unconnected, shorted, or on a
  /// rail of the opposite class.
  error,

  /// A rail that may be wrong: nothing in the netlist powers it, but a source
  /// modelled outside the netlist (an analog macro read as a plain module) is
  /// possible.
  warning,

  /// Something the check could not judge and says so: untyped supply pins,
  /// cells hidden by a source module, or a reason it did not run.
  note,
}

/// The rules of the power and ground check, each with its stable rule id.
///
/// Four of them ([isNotRunState]) are not findings but the reason the check
/// gave no finding list: they replace it, so a clean result is never shown for
/// a check that did not run. They are evaluated in declaration order and the
/// first that holds wins.
enum PowerGroundFindingKind {
  /// The project lists no Liberty library.
  noLiberty('pg/no-liberty'),

  /// No cell of the loaded libraries declares a `pg_pin`.
  noSupplyPins('pg/no-supply-pins'),

  /// No instance's type resolves to a library cell that declares a `pg_pin`.
  noCheckedCells('pg/no-checked-cells'),

  /// Instances were checked, and every one of their supply pins is
  /// unconnected: the netlist was written without power.
  netlistUnpowered('pg/netlist-unpowered'),

  /// A supply pin left out, connected to nothing, or to an `x` or `z` bit,
  /// directly or through an open port of a parent.
  unconnectedSupplyPin('pg/unconnected-supply-pin'),

  /// A source-module instance whose checked supply pins are all unconnected,
  /// in a netlist that is otherwise powered. Reported at the outermost such
  /// instance; nothing inside it is reported.
  moduleUnpowered('pg/module-unpowered'),

  /// A net carries supply pins and nothing in the netlist can power it.
  supplyNetNotSourced('pg/supply-net-not-sourced'),

  /// One net carries both a power-class and a ground-class pin.
  powerGroundShort('pg/power-ground-short'),

  /// A ground-class or p-bias pin on constant 1, or a power-class or n-bias
  /// pin on constant 0.
  supplyPinOnOppositeConstant('pg/supply-pin-on-opposite-constant'),

  /// A bias pin on a rail of the opposite class: an n-bias pin on a ground
  /// rail, or a p-bias pin on a power rail.
  wellTieWrongRail('pg/well-tie-wrong-rail'),

  /// A net with no power or ground pin carries both an n-bias and a p-bias
  /// pin.
  wellBiasConflict('pg/well-bias-conflict'),

  /// A checked cell type declares `pg_pin`s without a usable `pg_type`;
  /// those pins are checked for connection only.
  untypedSupplyPins('pg/untyped-supply-pins'),

  /// Library cell types with `pg_pin`s hidden by a source module of the same
  /// name, whose instances are therefore not checked.
  cellsShadowedBySource('pg/cells-shadowed-by-source');

  const PowerGroundFindingKind(this.ruleId);

  /// The stable rule id, as the docs and the results name it.
  final String ruleId;

  /// Whether this is one of the four reasons the check gave no finding list.
  bool get isNotRunState => switch (this) {
    PowerGroundFindingKind.noLiberty ||
    PowerGroundFindingKind.noSupplyPins ||
    PowerGroundFindingKind.noCheckedCells ||
    PowerGroundFindingKind.netlistUnpowered => true,
    _ => false,
  };

  /// How serious a finding of this kind is.
  PowerGroundSeverity get severity => switch (this) {
    PowerGroundFindingKind.unconnectedSupplyPin ||
    PowerGroundFindingKind.moduleUnpowered ||
    PowerGroundFindingKind.powerGroundShort ||
    PowerGroundFindingKind.supplyPinOnOppositeConstant ||
    PowerGroundFindingKind.wellTieWrongRail ||
    PowerGroundFindingKind.wellBiasConflict => PowerGroundSeverity.error,
    PowerGroundFindingKind.supplyNetNotSourced => PowerGroundSeverity.warning,
    PowerGroundFindingKind.noLiberty ||
    PowerGroundFindingKind.noSupplyPins ||
    PowerGroundFindingKind.noCheckedCells ||
    PowerGroundFindingKind.netlistUnpowered ||
    PowerGroundFindingKind.untypedSupplyPins ||
    PowerGroundFindingKind.cellsShadowedBySource => PowerGroundSeverity.note,
  };

  /// The kind whose [ruleId] is [id], or `null`.
  static PowerGroundFindingKind? byRuleId(String id) {
    for (final kind in values) {
      if (kind.ruleId == id) return kind;
    }
    return null;
  }
}

/// The class a supply pin belongs to, read from its `pg_type` alone, never
/// from its name.
enum PowerGroundSupplyClass {
  /// `primary_power`, `backup_power`, `internal_power`, or constant 1.
  power,

  /// `primary_ground`, `backup_ground`, `internal_ground`, or constant 0.
  ground,

  /// `nwell`, `deepnwell`.
  nBias,

  /// `pwell`, `deeppwell`.
  pBias,

  /// No `pg_type`, or a value not listed above.
  untyped;

  /// The class [pgType] names; [untyped] for `null` or an unknown value.
  static PowerGroundSupplyClass ofPgType(String? pgType) => switch (pgType) {
    'primary_power' || 'backup_power' || 'internal_power' => power,
    'primary_ground' || 'backup_ground' || 'internal_ground' => ground,
    'nwell' || 'deepnwell' => nBias,
    'pwell' || 'deeppwell' => pBias,
    _ => untyped,
  };
}
