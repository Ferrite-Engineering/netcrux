// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// American English in every English string NetCrux shows: "license",
// "color", "organization", "recognize", "canceled", "modeled" and the rest.
// The en ARB message values are UI; in the headless CLI every string literal
// is checked, since its help and errors reach a user; the agent instruction
// files are read by people and agents alike, so their prose is checked too
// (fenced code blocks and inline code spans are not prose). ARB descriptions
// and code comments are notes for translators and developers and are not
// checked.
//
// Wire codes and keys keep their spelling (`licence_error`,
// `licence.tier_required`, `engine.cancelled`): an identifier is not prose, so
// a form followed by `_` or `.` and a word character, or preceded by `_` or
// `.`, is not a finding.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final RegExp _british = RegExp(
  r'(?<![._])\b(licence|colour|organis|recognis|honour|behaviour|cancelled|centred|'
  r'centre\b|catalogue|neighbour|labelled|artefact|greyed|modelled|'
  r'modelling)(?![._]\w)',
  caseSensitive: false,
);

String _code(String source) => source
    .split('\n')
    .map((line) {
      final comment = line.indexOf('//');
      return comment < 0 ? line : line.substring(0, comment);
    })
    .join('\n');

void main() {
  test('the pattern keeps wire codes and catches prose', () {
    expect(_british.hasMatch('the licence_error code'), isFalse);
    expect(_british.hasMatch('licence.tier_required'), isFalse);
    expect(_british.hasMatch("'engine.cancelled'"), isFalse);
    expect(_british.hasMatch("The app theme's colours"), isTrue);
    expect(_british.hasMatch('A source modelled outside'), isTrue);
    expect(_british.hasMatch('A source modeled outside'), isFalse);
  });

  test('en: no user-visible string uses a British spelling', () {
    final arb =
        jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
            as Map<String, dynamic>;
    final offenders = <String>[
      for (final e in arb.entries)
        if (!e.key.startsWith('@') &&
            e.value is String &&
            _british.hasMatch(e.value as String))
          '${e.key}: ${_british.firstMatch(e.value as String)!.group(0)}',
    ];
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('headless: no CLI string literal uses a British spelling', () {
    final literal = RegExp(r'''('[^'\n]*'|"[^"\n]*")''');
    final offenders = <String>[];
    var scanned = 0;
    for (final entity in Directory('lib/headless').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      scanned++;
      final lines = _code(entity.readAsStringSync()).split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].trimLeft().startsWith('import ')) continue;
        for (final m in literal.allMatches(lines[i])) {
          final hit = _british.firstMatch(m.group(0)!);
          if (hit != null) {
            offenders.add(
              '${p.posix.joinAll(p.split(entity.path))}:${i + 1}: '
              '${hit.group(0)}',
            );
          }
        }
      }
    }
    expect(scanned, isPositive, reason: 'lib/headless holds no Dart file');
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('agent docs: no prose uses a British spelling', () {
    final docs = Directory('docs/agent')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.md'))
        .toList();
    expect(docs, isNotEmpty, reason: 'docs/agent holds no instruction file');
    final inlineCode = RegExp('`[^`]*`');
    final offenders = <String>[];
    for (final doc in docs) {
      final lines = doc.readAsStringSync().split('\n');
      var fenced = false;
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].trimLeft().startsWith('```')) {
          fenced = !fenced;
          continue;
        }
        if (fenced) continue;
        final hit = _british.firstMatch(lines[i].replaceAll(inlineCode, ''));
        if (hit != null) {
          offenders.add(
            '${p.posix.joinAll(p.split(doc.path))}:${i + 1}: ${hit.group(0)}',
          );
        }
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
