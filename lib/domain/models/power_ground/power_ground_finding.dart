// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/power_ground/power_ground_finding_kind.dart';

/// The most entries any list in a finding keeps; the rest are counted.
const int kPowerGroundListCap = 20;

/// A list kept to at most [kPowerGroundListCap] entries, in order, with the
/// number of entries it stands for: "and [more] more".
@immutable
class PowerGroundBoundedList<T> {
  /// Creates a list of [items] standing for [total] entries.
  PowerGroundBoundedList({required List<T> items, required this.total})
    : items = List<T>.unmodifiable(items),
      assert(total >= items.length, 'total counts every item');

  /// The entries kept, in order.
  final List<T> items;

  /// How many entries the list stands for.
  final int total;

  /// How many entries were not kept.
  int get more => total - items.length;

  @override
  bool operator ==(Object other) =>
      other is PowerGroundBoundedList<T> &&
      other.total == total &&
      _listEquals(other.items, items);

  @override
  int get hashCode => Object.hash(total, Object.hashAll(items));
}

/// One supply pin of a cell instance: the instance path, the pin name and its
/// `pg_type` as the library writes it (`null` when it declares none).
@immutable
class PowerGroundPin {
  /// Creates a pin reference.
  const PowerGroundPin({
    required this.instancePath,
    required this.pin,
    this.pgType,
  });

  /// The cell instance's hierarchical path (`top.u_leaf.u_inv`).
  final String instancePath;

  /// The pin name as the library spells it.
  final String pin;

  /// The pin's `pg_type`, untranslated, or `null`.
  final String? pgType;

  /// The results' JSON form.
  Map<String, Object?> toJson() => <String, Object?>{
    'path': instancePath,
    'pin': pin,
    'pgType': pgType,
  };

  @override
  bool operator ==(Object other) =>
      other is PowerGroundPin &&
      other.instancePath == instancePath &&
      other.pin == pin &&
      other.pgType == pgType;

  @override
  int get hashCode => Object.hash(instancePath, pin, pgType);

  @override
  String toString() => '$instancePath.$pin';
}

/// One side of a net finding: the pins of one supply class on the net, or
/// every supply pin on it when [supplyClass] is `null`.
@immutable
class PowerGroundPinSide {
  /// Creates a side.
  const PowerGroundPinSide({required this.supplyClass, required this.pins});

  /// The class the pins belong to, or `null` for every supply pin of the net.
  final PowerGroundSupplyClass? supplyClass;

  /// The pins, in path order, at most [kPowerGroundListCap] of them.
  final PowerGroundBoundedList<PowerGroundPin> pins;

  @override
  bool operator ==(Object other) =>
      other is PowerGroundPinSide &&
      other.supplyClass == supplyClass &&
      other.pins == pins;

  @override
  int get hashCode => Object.hash(supplyClass, pins);
}

/// A cell type and how many instances of it a note is about.
@immutable
class PowerGroundTypeCount {
  /// Creates an entry.
  const PowerGroundTypeCount({
    required this.cellType,
    required this.instances,
    required this.firstInstancePath,
  });

  /// The cell type.
  final String cellType;

  /// How many elaborated instances of it there are.
  final int instances;

  /// The first of them in path order.
  final String firstInstancePath;

  @override
  bool operator ==(Object other) =>
      other is PowerGroundTypeCount &&
      other.cellType == cellType &&
      other.instances == instances &&
      other.firstInstancePath == firstInstancePath;

  @override
  int get hashCode => Object.hash(cellType, instances, firstInstancePath);
}

/// A cell site: the cell instance named [cellName] inside the definition of
/// [moduleName]. Every elaborated instance of that module repeats it, so one
/// defective site is one finding however many times its module is used.
@immutable
class PowerGroundCellSite {
  /// Creates a site.
  const PowerGroundCellSite({required this.moduleName, required this.cellName});

  /// The module whose definition holds the cell.
  final String moduleName;

  /// The cell's instance name inside it.
  final String cellName;

  @override
  bool operator ==(Object other) =>
      other is PowerGroundCellSite &&
      other.moduleName == moduleName &&
      other.cellName == cellName;

  @override
  int get hashCode => Object.hash(moduleName, cellName);

  @override
  String toString() => '$moduleName.$cellName';
}

/// One finding of the power and ground check.
///
/// Which fields are set depends on [kind]:
///
/// - an instance finding (`unconnected-supply-pin`,
///   `supply-pin-on-opposite-constant`, `well-tie-wrong-rail`) has [site],
///   the [pinNames] involved, and the elaborated [instancePaths] of the site;
/// - `module-unpowered` has [moduleName] and the outermost unpowered
///   [instancePaths];
/// - a net finding (`supply-net-not-sourced`, `power-ground-short`,
///   `well-bias-conflict`) has [netPath] and its pins in [sides];
/// - `untyped-supply-pins` has [cellType], its untyped [pinNames] and
///   [instancePaths] (counted, the first in path order kept);
/// - `cells-shadowed-by-source` has [types].
@immutable
class PowerGroundFinding {
  /// Creates a finding.
  PowerGroundFinding({
    required this.kind,
    this.site,
    this.moduleName,
    this.netPath,
    this.cellType,
    List<String> pinNames = const <String>[],
    PowerGroundBoundedList<String>? instancePaths,
    List<PowerGroundPinSide> sides = const <PowerGroundPinSide>[],
    List<PowerGroundTypeCount> types = const <PowerGroundTypeCount>[],
  }) : pinNames = List<String>.unmodifiable(pinNames),
       instancePaths =
           instancePaths ??
           PowerGroundBoundedList<String>(items: const <String>[], total: 0),
       sides = List<PowerGroundPinSide>.unmodifiable(sides),
       types = List<PowerGroundTypeCount>.unmodifiable(types);

  /// The rule that produced the finding.
  final PowerGroundFindingKind kind;

  /// The cell site of an instance finding.
  final PowerGroundCellSite? site;

  /// The module definition of a `module-unpowered` finding.
  final String? moduleName;

  /// The net of a net finding, as a hierarchical path from the root module
  /// (`top.VPWR`, `top.u_blk.vint`).
  final String? netPath;

  /// The cell type of an `untyped-supply-pins` note.
  final String? cellType;

  /// The supply pins the finding is about, by name, sorted.
  final List<String> pinNames;

  /// The elaborated instance paths, in path order, at most
  /// [kPowerGroundListCap] of them.
  final PowerGroundBoundedList<String> instancePaths;

  /// The pins of a net finding, one side per supply class it names.
  final List<PowerGroundPinSide> sides;

  /// The cell types of a `cells-shadowed-by-source` note.
  final List<PowerGroundTypeCount> types;

  /// How serious the finding is.
  PowerGroundSeverity get severity => kind.severity;

  /// The path the finding sorts and is anchored by: its net, its first
  /// instance path, or its first shadowed type's first instance.
  String get anchorPath =>
      netPath ??
      (instancePaths.items.isNotEmpty
          ? instancePaths.items.first
          : (types.isNotEmpty ? types.first.firstInstancePath : ''));

  /// A stable id, unique within one result.
  String get id => switch (kind) {
    PowerGroundFindingKind.moduleUnpowered => '${kind.ruleId}|$moduleName',
    PowerGroundFindingKind.supplyNetNotSourced ||
    PowerGroundFindingKind.powerGroundShort ||
    PowerGroundFindingKind.wellBiasConflict => '${kind.ruleId}|$netPath',
    PowerGroundFindingKind.untypedSupplyPins => '${kind.ruleId}|$cellType',
    _ =>
      '${kind.ruleId}|${site?.moduleName}|${site?.cellName}|'
          '${pinNames.join(',')}',
  };

  /// The results' JSON form: the fields the finding has, and no others.
  Map<String, Object?> toJson() => <String, Object?>{
    'rule': kind.ruleId,
    'severity': severity.name,
    if (site != null)
      'site': <String, Object?>{
        'module': site!.moduleName,
        'cell': site!.cellName,
      },
    if (moduleName != null) 'module': moduleName,
    if (netPath != null) 'net': netPath,
    if (cellType != null) 'cellType': cellType,
    if (pinNames.isNotEmpty) 'pins': pinNames,
    if (instancePaths.total > 0)
      'paths': <String, Object?>{
        'items': instancePaths.items,
        'total': instancePaths.total,
      },
    if (sides.isNotEmpty)
      'sides': <Object?>[
        for (final side in sides)
          <String, Object?>{
            'class': side.supplyClass?.name ?? 'all',
            'pins': <String, Object?>{
              'items': <Object?>[for (final p in side.pins.items) p.toJson()],
              'total': side.pins.total,
            },
          },
      ],
    if (types.isNotEmpty)
      'types': <Object?>[
        for (final t in types)
          <String, Object?>{
            'type': t.cellType,
            'instances': t.instances,
            'first': t.firstInstancePath,
          },
      ],
  };

  @override
  bool operator ==(Object other) =>
      other is PowerGroundFinding &&
      other.kind == kind &&
      other.site == site &&
      other.moduleName == moduleName &&
      other.netPath == netPath &&
      other.cellType == cellType &&
      _listEquals(other.pinNames, pinNames) &&
      other.instancePaths == instancePaths &&
      _listEquals(other.sides, sides) &&
      _listEquals(other.types, types);

  @override
  int get hashCode => Object.hash(
    kind,
    site,
    moduleName,
    netPath,
    cellType,
    Object.hashAll(pinNames),
    instancePaths,
    Object.hashAll(sides),
    Object.hashAll(types),
  );

  @override
  String toString() => 'PowerGroundFinding(${kind.ruleId} $anchorPath)';
}

/// Orders findings by severity, then rule id, then anchor path.
int comparePowerGroundFindings(PowerGroundFinding a, PowerGroundFinding b) {
  final bySeverity = a.severity.index.compareTo(b.severity.index);
  if (bySeverity != 0) return bySeverity;
  final byRule = a.kind.ruleId.compareTo(b.kind.ruleId);
  if (byRule != 0) return byRule;
  return a.anchorPath.compareTo(b.anchorPath);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
