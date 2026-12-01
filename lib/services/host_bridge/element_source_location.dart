// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/net.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/source_location.dart';

/// The source locations a Yosys `src` attribute names.
///
/// Yosys writes `file:line.col-line.col` for a span over several lines,
/// `file:line.col-col` for a span on one line, and `a.v:1.1-2.2|b.v:3.1-4.2`
/// when a node comes from several places. A location in a tool's own sources
/// (`proc_dff.cc:220`, Amaranth's `site-packages/amaranth/hdl/_dsl.py:486`,
/// the Python standard library's `contextlib.py:148`; see [isToolSourcePath])
/// says nothing about the design and is skipped, so the next location, or
/// none, is the answer. The returned locations keep the attribute's order.
List<SourceLocation> parseYosysSrc(String? src) {
  if (src == null || src.isEmpty) return const <SourceLocation>[];
  final out = <SourceLocation>[];
  for (final part in src.split('|')) {
    final match = _span.firstMatch(part.trim());
    if (match == null) continue;
    final file = match.group(1)!;
    if (isToolSourcePath(file)) continue;
    final line = int.tryParse(match.group(2)!);
    if (line == null || line < 1) continue;
    final column = int.tryParse(match.group(3) ?? '');
    out.add(
      SourceLocation(
        filePath: file,
        line: line,
        column: column != null && column >= 1 ? column : null,
      ),
    );
  }
  return out;
}

/// Whether [file], a path from a `src` attribute, is a source of a tool rather
/// than of the design, so a jump to it would open a library file:
///
/// - Yosys's own C++ sources (`proc_dff.cc`, `.cpp`, `.h`);
/// - an installed Python package, under a `site-packages` or `dist-packages`
///   directory (Amaranth's `amaranth/hdl/_dsl.py`);
/// - the Python standard library: a `python3.12`-style directory directly
///   under `lib` or `lib64`, or a `Lib` directory directly under a
///   `Python311`-style one on Windows;
/// - Yosys's techmap and simulation libraries, under `share/yosys` or
///   `techlibs`, or written with a scrubbed `<yosys-share>` prefix.
///
/// Both `/` and `\` separate directories. The last rule is the one crux_flow's
/// `isToolLibraryPath` applies; NetCrux does not depend on crux_flow, so it is
/// repeated here until both move into one shared filter.
bool isToolSourcePath(String file) {
  if (_yosysOwnSource.hasMatch(file)) return true;
  final segments = file.split(RegExp(r'[/\\]'));
  if (segments.isNotEmpty && segments.first == '<yosys-share>') return true;
  for (var i = 0; i < segments.length; i++) {
    final segment = segments[i];
    if (segment == 'site-packages' || segment == 'dist-packages') return true;
    if (segment == 'techlibs') return true;
    if (i + 1 >= segments.length) continue;
    final next = segments[i + 1];
    if (segment == 'share' && next == 'yosys') return true;
    if (_libDirectory.hasMatch(segment) &&
        _pythonVersionDirectory.hasMatch(next)) {
      return true;
    }
    if (_windowsPythonHome.hasMatch(segment) && next.toLowerCase() == 'lib') {
      return true;
    }
  }
  return false;
}

/// A file of Yosys's own sources (`proc_dff.cc:220`), which says nothing about
/// the design.
final RegExp _yosysOwnSource = RegExp(r'\.(cc|cpp|h)$');

/// The directory a Python standard library sits under on Unix.
final RegExp _libDirectory = RegExp(r'^lib(64)?$', caseSensitive: false);

/// The standard library's own directory on Unix: `python3`, `python3.12`.
final RegExp _pythonVersionDirectory = RegExp(
  r'^python\d+(\.\d+)?$',
  caseSensitive: false,
);

/// A Python installation on Windows (`Python27`, `Python311`), whose `Lib`
/// directory is the standard library. Two digits at least: the installer
/// names it by major and minor version, and a design's own `python3/lib`
/// directory is not one.
final RegExp _windowsPythonHome = RegExp(
  r'^python\d{2,}$',
  caseSensitive: false,
);

/// `file`, `line`, optional `.col`, optional `-endLine.endCol` or `-endCol`.
final RegExp _span = RegExp(r'^(.+):(\d+)(?:\.(\d+))?(?:-\d+(?:\.\d+)?)?$');

/// Where [element] of [module] comes from in the RTL, or null when the netlist
/// records no source for it.
///
/// A cell and a pin take the cell's `src`; a wire takes its net's; a boundary
/// port, which has no attributes of its own, takes the module's.
SourceLocation? sourceLocationOfElement(
  Module module,
  SelectedElement element,
) {
  final String? src;
  switch (element) {
    case SelectedElementNone():
      src = null;
    case SelectedElementCell(:final cellId):
      src = module.cells[cellId]?.attributes['src'];
    case SelectedElementPort(:final cellId):
      src = module.cells[cellId]?.attributes['src'];
    case SelectedElementBoundaryPort():
      src = module.attributes['src'];
    case SelectedElementWire(:final netId):
      src = _netOf(module, netId)?.attributes['src'];
  }
  return parseYosysSrc(src).firstOrNull;
}

Net? _netOf(Module module, int netId) {
  for (final net in module.nets.values) {
    for (final bit in net.bits) {
      final value = bit.toJson();
      if (value is int && value == netId) return net;
    }
  }
  return null;
}
