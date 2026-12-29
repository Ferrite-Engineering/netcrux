// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Recognising the SystemVerilog Yosys's built-in reader refuses, from the
// stderr of a failed run. The messages are Yosys 0.69's, captured on the
// eduBOS5 RV32I core (openPCIE) and on minimal reductions of it.

import 'package:crux_yosys/crux_yosys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/services/yosys/sv_frontend_gap.dart';

void main() {
  String? noSource(String path, int line) => null;

  test('a return in a function is recognised from the source line', () {
    const stderr =
        '/work/edubos5_pkg.sv:182: ERROR: syntax error, unexpected TOK_ID\n';
    expect(
      svFrontendGapIn(
        stderr,
        readLine: (path, line) {
          expect(path, '/work/edubos5_pkg.sv');
          expect(line, 182);
          return '    return y;';
        },
      ),
      SvFrontendGap.returnStatement,
    );
  });

  test('the same syntax error on any other line is not a gap', () {
    const stderr = '/work/top.sv:7: ERROR: syntax error, unexpected TOK_ID\n';
    expect(
      svFrontendGapIn(stderr, readLine: (_, _) => '  wire foo bar;'),
      isNull,
    );
    expect(svFrontendGapIn(stderr, readLine: noSource), isNull);
  });

  test('a package import in a module header or body', () {
    expect(
      svFrontendGapIn(
        '/work/edubos5_rf.sv:10: ERROR: syntax error, unexpected TOK_IMPORT, '
        "expecting '#' or '(' or ';'\n",
        readLine: noSource,
      ),
      SvFrontendGap.packageImport,
    );
    expect(
      svFrontendGapIn(
        '/work/cast.sv:5: ERROR: syntax error, unexpected TOK_IMPORT\n',
        readLine: noSource,
      ),
      SvFrontendGap.packageImport,
    );
  });

  test('a cast of a non-constant expression to a type', () {
    expect(
      svFrontendGapIn(
        '/work/edubos5.sv:258: ERROR: Static cast with non constant '
        'expression!\n',
        readLine: noSource,
      ),
      SvFrontendGap.nonConstantCast,
    );
  });

  test('only the first error counts, and other failures are not gaps', () {
    expect(
      svFrontendGapIn(
        'Warning: something\n'
        "/work/a.v:3: ERROR: Identifier `\\x' is implicitly declared.\n"
        '/work/b.sv:9: ERROR: syntax error, unexpected TOK_IMPORT\n',
        readLine: noSource,
      ),
      isNull,
    );
    expect(
      svFrontendGapIn(
        r"ERROR: Module `\sub' referenced in module `\top' is not part of "
        'the design.\n',
        readLine: noSource,
      ),
      isNull,
    );
    expect(svFrontendGapIn('', readLine: noSource), isNull);
  });

  // The first errors Yosys 0.70's built-in reader printed for the large
  // designs measured in lane netcrux-110 (OpenTitan uart, f4d1126): an
  // assignment pattern, which svFrontendGapIn does not recognise.
  group('builtInReaderStopped', () {
    const pkg = '/rtl/prim_alert_pkg.sv';
    const top = '/rtl/uart.sv';
    const stub = '/cache/liberty_stubs.v';
    const patternError = "$pkg:19: ERROR: syntax error, unexpected ':'\n";
    YosysRunRequest request({
      YosysFrontend frontend = YosysFrontend.verilog,
      List<YosysSourceFile> extra = const <YosysSourceFile>[],
    }) => YosysRunRequest(
      sources: <YosysSourceFile>[
        const YosysSourceFile.systemVerilog(pkg),
        const YosysSourceFile.systemVerilog(top),
        ...extra,
      ],
      frontend: frontend,
    );
    YosysRunFailure failure(
      String stderr, {
      YosysFailureKind kind = YosysFailureKind.nonZeroExit,
    }) => YosysRunFailure(exitCode: 1, stdout: '', stderr: stderr, kind: kind);

    test('holds for an error the built-in reader stops at in a listed '
        'source, recognised construct or not', () {
      expect(builtInReaderStopped(failure(patternError), request()), isTrue);
      expect(
        builtInReaderStopped(
          failure(patternError),
          request(frontend: YosysFrontend.verilogFormal),
        ),
        isTrue,
      );
      expect(
        builtInReaderStopped(
          failure('$top:3: ERROR: syntax error, unexpected TOK_IMPORT\n'),
          request(),
        ),
        isTrue,
      );
    });

    test('not for a yosys-slang read, which is not the built-in reader', () {
      expect(
        builtInReaderStopped(
          failure(patternError),
          request(frontend: YosysFrontend.slang),
        ),
        isFalse,
      );
    });

    test('not for an error in a generated source, an unlisted file or a '
        'VHDL source', () {
      expect(
        builtInReaderStopped(
          failure('$stub:4: ERROR: syntax error\n'),
          request(extra: const <YosysSourceFile>[YosysSourceFile(stub)]),
          generatedSources: const <String>[stub],
        ),
        isFalse,
      );
      expect(
        builtInReaderStopped(
          failure('/rtl/include/macros.svh:2: ERROR: syntax error\n'),
          request(),
        ),
        isFalse,
      );
      expect(
        builtInReaderStopped(
          failure('/rtl/core.vhd:2: ERROR: syntax error\n'),
          request(
            extra: const <YosysSourceFile>[
              YosysSourceFile.vhdl('/rtl/core.vhd'),
            ],
          ),
        ),
        isFalse,
      );
    });

    test('not for a failure that is not the reader stopping', () {
      // hierarchy -check, no file:line.
      expect(
        builtInReaderStopped(
          failure(
            r"ERROR: Module `\sub' referenced in module `\top' in cell "
            r"`\u1' is not part of the design.",
          ),
          request(),
        ),
        isFalse,
      );
      expect(
        builtInReaderStopped(
          failure(patternError, kind: YosysFailureKind.outputUnreadable),
          request(),
        ),
        isFalse,
      );
      expect(
        builtInReaderStopped(
          const YosysRunSuccess(rawJson: '{}', stdout: '', stderr: ''),
          request(),
        ),
        isFalse,
      );
      expect(builtInReaderStopped(failure(''), request()), isFalse);
    });

    test('the finding names the fix and is a Warning line', () {
      expect(missingSlangFinding, startsWith('Warning: '));
      expect(missingSlangFinding, contains('yosys-slang'));
      expect(missingSlangFinding, contains('OSS CAD Suite'));
      expect(
        missingSlangFinding,
        contains('Settings > Engines > Yosys binary path'),
      );
      expect(missingSlangFinding, isNot(contains('\n')));
      expect(missingSlangFinding, isNot(contains('—')));
    });
  });
}
