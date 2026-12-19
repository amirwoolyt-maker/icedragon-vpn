import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../core/core_controller.dart';
import '../l10n/app_localizations.dart';

/// ISO/IEC 18004 pure-Dart QR Code matrix encoder (Versions 1..20, Byte mode).
/// Zero external package dependencies so `--offline` Flutter builds stay clean.
class QrMatrix {
  QrMatrix._(this.size, this.modules);

  final int size;
  final List<List<bool>> modules;

  /// Encodes [text] as UTF-8 bytes using ECC-L (up to 1085 bytes) or ECC-M.
  static QrMatrix? tryEncode(String text, {bool mediumEcc = false}) {
    final raw = utf8.encode(text);
    final eccIdx = mediumEcc ? 1 : 0; // 0 = L (format 1), 1 = M (format 0)
    int version = 0;
    _RsSpec? spec;
    for (var v = 1; v <= 20; v++) {
      final s = _rsTable[v][eccIdx];
      final neededBits = 4 + _charCountBits(v) + raw.length * 8;
      if (neededBits <= s.totalDataBytes * 8) {
        version = v;
        spec = s;
        break;
      }
    }
    if (version == 0 || spec == null) return null;

    final capBits = spec.totalDataBytes * 8;
    final bits = <bool>[];
    void appendBits(int val, int count) {
      for (var i = count - 1; i >= 0; i--) {
        bits.add(((val >> i) & 1) != 0);
      }
    }

    appendBits(0x4, 4); // Byte mode
    appendBits(raw.length, _charCountBits(version));
    for (final b in raw) {
      appendBits(b, 8);
    }
    final term = math.min(4, capBits - bits.length);
    appendBits(0, term);
    while (bits.length % 8 != 0) {
      bits.add(false);
    }
    const pads = [0xec, 0x11];
    for (var p = 0; bits.length < capBits; p++) {
      appendBits(pads[p % 2], 8);
    }

    final dataBytes = Uint8List(spec.totalDataBytes);
    for (var i = 0; i < dataBytes.length; i++) {
      var b = 0;
      for (var k = 0; k < 8; k++) {
        if (bits[i * 8 + k]) b |= 1 << (7 - k);
      }
      dataBytes[i] = b;
    }

    final totalBlocks = spec.g1Blocks + spec.g2Blocks;
    final dataBlocks = <Uint8List>[];
    final ecBlocks = <Uint8List>[];
    var off = 0;
    for (var b = 0; b < totalBlocks; b++) {
      final dLen = b < spec.g1Blocks ? spec.g1Data : spec.g2Data;
      final chunk = Uint8List.sublistView(dataBytes, off, off + dLen);
      off += dLen;
      dataBlocks.add(chunk);
      ecBlocks.add(_rsEncode(chunk, spec.ecPerBlock));
    }

    final codewords = <int>[];
    final maxD = math.max(spec.g1Data, spec.g2Data);
    for (var i = 0; i < maxD; i++) {
      for (var b = 0; b < totalBlocks; b++) {
        if (i < dataBlocks[b].length) codewords.add(dataBlocks[b][i]);
      }
    }
    for (var i = 0; i < spec.ecPerBlock; i++) {
      for (var b = 0; b < totalBlocks; b++) {
        codewords.add(ecBlocks[b][i]);
      }
    }

    final dim = 17 + 4 * version;
    final isFunc = List.generate(dim, (_) => List<bool>.filled(dim, false));
    final base = List.generate(dim, (_) => List<bool>.filled(dim, false));
    _placeFunctionPatterns(version, dim, isFunc, base);

    var bitPos = 0;
    final totalCodeBits = codewords.length * 8;
    var upward = true;
    for (var col = dim - 1; col >= 1; col -= 2) {
      if (col == 6) col = 5;
      for (var step = 0; step < dim; step++) {
        final r = upward ? dim - 1 - step : step;
        for (var dx = 0; dx < 2; dx++) {
          final c = col - dx;
          if (isFunc[r][c]) continue;
          var bit = false;
          if (bitPos < totalCodeBits) {
            bit = ((codewords[bitPos >> 3] >> (7 - (bitPos & 7))) & 1) != 0;
          }
          base[r][c] = bit;
          bitPos++;
        }
      }
      upward = !upward;
    }

    var bestScore = 1 << 30;
    late List<List<bool>> bestGrid;
    for (var mask = 0; mask < 8; mask++) {
      final grid = List.generate(
        dim,
        (r) => List<bool>.generate(dim, (c) {
          var v = base[r][c];
          if (!isFunc[r][c] && _maskBit(mask, r, c)) v = !v;
          return v;
        }),
      );
      _applyFormatAndVersion(grid, version, eccIdx, mask);
      final score = _penaltyScore(grid);
      if (score < bestScore) {
        bestScore = score;
        bestGrid = grid;
      }
    }
    return QrMatrix._(dim, bestGrid);
  }

  static int _charCountBits(int version) => version <= 9 ? 8 : 16;

  static void _placeFunctionPatterns(
    int version,
    int dim,
    List<List<bool>> isFunc,
    List<List<bool>> base,
  ) {
    void finder(int r0, int c0) {
      for (var dr = -1; dr <= 7; dr++) {
        for (var dc = -1; dc <= 7; dc++) {
          final r = r0 + dr;
          final c = c0 + dc;
          if (r < 0 || r >= dim || c < 0 || c >= dim) continue;
          isFunc[r][c] = true;
          if (dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6) {
            base[r][c] = dr == 0 ||
                dr == 6 ||
                dc == 0 ||
                dc == 6 ||
                (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4);
          }
        }
      }
    }

    finder(0, 0);
    finder(0, dim - 7);
    finder(dim - 7, 0);

    for (var i = 8; i < dim - 8; i++) {
      isFunc[6][i] = true;
      base[6][i] = i.isEven;
      isFunc[i][6] = true;
      base[i][6] = i.isEven;
    }

    final pos = _alignmentPositions[version];
    if (pos != null) {
      for (final r in pos) {
        for (final c in pos) {
          if ((r <= 8 && c <= 8) ||
              (r <= 8 && c >= dim - 9) ||
              (r >= dim - 9 && c <= 8)) {
            continue;
          }
          for (var dr = -2; dr <= 2; dr++) {
            for (var dc = -2; dc <= 2; dc++) {
              isFunc[r + dr][c + dc] = true;
              final d = math.max(dr.abs(), dc.abs());
              base[r + dr][c + dc] = d == 0 || d == 2;
            }
          }
        }
      }
    }

    isFunc[4 * version + 9][8] = true;
    base[4 * version + 9][8] = true;
    for (var i = 0; i <= 8; i++) {
      if (i != 6) {
        isFunc[8][i] = true;
        isFunc[i][8] = true;
      }
      if (i < 8) {
        isFunc[8][dim - 1 - i] = true;
        isFunc[dim - 1 - i][8] = true;
      }
    }
    if (version >= 7) {
      for (var i = 0; i < 6; i++) {
        for (var j = 0; j < 3; j++) {
          isFunc[i][dim - 11 + j] = true;
          isFunc[dim - 11 + j][i] = true;
        }
      }
    }
  }

  static int _formatBCH(int eccIdx, int mask) {
    final eccBits = eccIdx == 0 ? 1 : 0; // L=1, M=0
    final data = (eccBits << 3) | (mask & 7);
    var rem = data << 10;
    for (var i = 14; i >= 10; i--) {
      if ((rem & (1 << i)) != 0) rem ^= 0x537 << (i - 10);
    }
    return ((data << 10) | rem) ^ 0x5412;
  }

  static int _versionBCH(int version) {
    var rem = version << 12;
    for (var i = 17; i >= 12; i--) {
      if ((rem & (1 << i)) != 0) rem ^= 0x1f25 << (i - 12);
    }
    return (version << 12) | rem;
  }

  static void _applyFormatAndVersion(
    List<List<bool>> mod,
    int version,
    int eccIdx,
    int mask,
  ) {
    final dim = mod.length;
    final fmt = _formatBCH(eccIdx, mask);
    for (var i = 0; i <= 5; i++) {
      mod[8][i] = ((fmt >> i) & 1) != 0;
    }
    for (var i = 0; i <= 6; i++) {
      mod[dim - 1 - i][8] = ((fmt >> i) & 1) != 0;
    }
    mod[8][7] = ((fmt >> 6) & 1) != 0;
    mod[8][8] = ((fmt >> 7) & 1) != 0;
    mod[7][8] = ((fmt >> 8) & 1) != 0;
    for (var i = 9; i < 15; i++) {
      mod[14 - i][8] = ((fmt >> i) & 1) != 0;
    }
    for (var i = 7; i < 15; i++) {
      mod[8][dim - 15 + i] = ((fmt >> i) & 1) != 0;
    }
    if (version >= 7) {
      final vBits = _versionBCH(version);
      for (var i = 0; i < 18; i++) {
        final bit = ((vBits >> i) & 1) != 0;
        final r = i ~/ 3;
        final c = dim - 11 + (i % 3);
        mod[r][c] = bit;
        mod[c][r] = bit;
      }
    }
  }

  static bool _maskBit(int mask, int r, int c) => switch (mask) {
        0 => (r + c) % 2 == 0,
        1 => r % 2 == 0,
        2 => c % 3 == 0,
        3 => (r + c) % 3 == 0,
        4 => ((r ~/ 2) + (c ~/ 3)) % 2 == 0,
        5 => (r * c) % 2 + (r * c) % 3 == 0,
        6 => ((r * c) % 2 + (r * c) % 3) % 2 == 0,
        7 => ((r + c) % 2 + (r * c) % 3) % 2 == 0,
        _ => false,
      };

  static int _penaltyScore(List<List<bool>> g) {
    final n = g.length;
    var score = 0;
    for (var r = 0; r < n; r++) {
      var run = 1;
      for (var c = 1; c < n; c++) {
        if (g[r][c] == g[r][c - 1]) {
          run++;
          if (run == 5) score += 3;
          if (run > 5) score++;
        } else {
          run = 1;
        }
      }
    }
    for (var c = 0; c < n; c++) {
      var run = 1;
      for (var r = 1; r < n; r++) {
        if (g[r][c] == g[r - 1][c]) {
          run++;
          if (run == 5) score += 3;
          if (run > 5) score++;
        } else {
          run = 1;
        }
      }
    }
    for (var r = 0; r < n - 1; r++) {
      for (var c = 0; c < n - 1; c++) {
        final v = g[r][c];
        if (g[r][c + 1] == v && g[r + 1][c] == v && g[r + 1][c + 1] == v) {
          score += 3;
        }
      }
    }
    var dark = 0;
    for (final row in g) {
      for (final v in row) {
        if (v) dark++;
      }
    }
    final pct = (dark * 100) ~/ (n * n);
    score += (((pct - 50).abs()) ~/ 5) * 10;
    return score;
  }

  static final _gf = _buildGf();

  static ({Uint8List exp, Int32List log}) _buildGf() {
    final exp = Uint8List(512);
    final log = Int32List(256);
    var x = 1;
    for (var i = 0; i < 255; i++) {
      exp[i] = x;
      exp[i + 255] = x;
      log[x] = i;
      x <<= 1;
      if (x >= 256) x ^= 0x11d;
    }
    return (exp: exp, log: log);
  }

  static int _gfMul(int a, int b) =>
      (a == 0 || b == 0) ? 0 : _gf.exp[_gf.log[a] + _gf.log[b]];

  static Uint8List _rsEncode(Uint8List data, int ecLen) {
    var gen = <int>[1];
    for (var i = 0; i < ecLen; i++) {
      final next = List<int>.filled(gen.length + 1, 0);
      final root = _gf.exp[i];
      for (var j = 0; j < gen.length; j++) {
        next[j] ^= gen[j];
        next[j + 1] ^= _gfMul(gen[j], root);
      }
      gen = next;
    }
    final rem = Uint8List(data.length + ecLen);
    rem.setRange(0, data.length, data);
    for (var i = 0; i < data.length; i++) {
      final coef = rem[i];
      if (coef == 0) continue;
      for (var j = 0; j < gen.length; j++) {
        rem[i + j] ^= _gfMul(gen[j], coef);
      }
    }
    return Uint8List.sublistView(rem, data.length);
  }
}

class _RsSpec {
  const _RsSpec(this.ecPerBlock, this.g1Blocks, this.g1Data, this.g2Blocks, this.g2Data);
  final int ecPerBlock, g1Blocks, g1Data, g2Blocks, g2Data;
  int get totalDataBytes => g1Blocks * g1Data + g2Blocks * g2Data;
}

const _alignmentPositions = <int, List<int>>{
  2: [6, 18],
  3: [6, 22],
  4: [6, 26],
  5: [6, 30],
  6: [6, 34],
  7: [6, 22, 38],
  8: [6, 24, 42],
  9: [6, 26, 46],
  10: [6, 28, 50],
  11: [6, 30, 54],
  12: [6, 32, 58],
  13: [6, 34, 62],
  14: [6, 26, 46, 66],
  15: [6, 26, 48, 70],
  16: [6, 26, 50, 74],
  17: [6, 30, 54, 78],
  18: [6, 30, 56, 82],
  19: [6, 30, 58, 86],
  20: [6, 34, 62, 90],
};

// Versions 1..20 [ECC-L, ECC-M] matching ISO/IEC 18004 Table 9
const _rsTable = <List<_RsSpec>>[
  [],
  [_RsSpec(7, 1, 19, 0, 0), _RsSpec(10, 1, 16, 0, 0)],
  [_RsSpec(10, 1, 34, 0, 0), _RsSpec(16, 1, 28, 0, 0)],
  [_RsSpec(15, 1, 55, 0, 0), _RsSpec(26, 1, 44, 0, 0)],
  [_RsSpec(20, 1, 80, 0, 0), _RsSpec(18, 2, 32, 0, 0)],
  [_RsSpec(26, 1, 108, 0, 0), _RsSpec(24, 2, 43, 0, 0)],
  [_RsSpec(18, 2, 68, 0, 0), _RsSpec(16, 4, 27, 0, 0)],
  [_RsSpec(20, 2, 78, 0, 0), _RsSpec(18, 4, 31, 0, 0)],
  [_RsSpec(24, 2, 97, 0, 0), _RsSpec(22, 2, 38, 2, 39)],
  [_RsSpec(30, 2, 116, 0, 0), _RsSpec(22, 3, 36, 2, 37)],
  [_RsSpec(18, 2, 68, 2, 69), _RsSpec(26, 4, 43, 1, 44)],
  [_RsSpec(20, 4, 81, 0, 0), _RsSpec(30, 1, 50, 4, 51)],
  [_RsSpec(24, 2, 92, 2, 93), _RsSpec(22, 6, 36, 2, 37)],
  [_RsSpec(26, 4, 107, 0, 0), _RsSpec(22, 8, 37, 1, 38)],
  [_RsSpec(30, 3, 115, 1, 116), _RsSpec(24, 4, 40, 5, 41)],
  [_RsSpec(22, 5, 87, 1, 88), _RsSpec(24, 5, 41, 5, 42)],
  [_RsSpec(24, 5, 98, 1, 99), _RsSpec(28, 7, 45, 3, 46)],
  [_RsSpec(28, 1, 107, 5, 108), _RsSpec(28, 10, 46, 1, 47)],
  [_RsSpec(30, 5, 120, 1, 121), _RsSpec(26, 9, 43, 4, 44)],
  [_RsSpec(28, 3, 113, 4, 114), _RsSpec(26, 3, 44, 11, 45)],
  [_RsSpec(28, 3, 107, 5, 108), _RsSpec(26, 3, 41, 13, 42)],
];

/// Renders [matrix] into a high-contrast black-on-white scannable QR card.
class QrCodeView extends StatelessWidget {
  const QrCodeView({
    super.key,
    required this.matrix,
    this.size = 220,
  });

  final QrMatrix matrix;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: CustomPaint(
        painter: _QrPainter(matrix),
        size: Size.square(size - 28),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.matrix);
  final QrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = Colors.white;
    canvas.drawRect(Offset.zero & size, bg);
    final fg = Paint()..color = Colors.black;
    final n = matrix.size;
    final cell = size.width / n;
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        if (!matrix.modules[r][c]) continue;
        canvas.drawRect(
          Rect.fromLTWH(c * cell, r * cell, cell + 0.15, cell + 0.15),
          fg,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.matrix != matrix;
}

/// Shows a clean modal with a scannable QR code, link preview, Copy, and Save PNG.
Future<void> showQrShareDialog(
  BuildContext context, {
  required String title,
  required String payload,
  String? subtitle,
}) async {
  final matrix = QrMatrix.tryEncode(payload);
  final key = GlobalKey();
  final isFa = Localizations.localeOf(context).languageCode == 'fa';

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.qr_code_2_rounded),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 310,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (subtitle != null && subtitle.isNotEmpty) ...[
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
              ],
              if (matrix != null)
                RepaintBoundary(
                  key: key,
                  child: QrCodeView(matrix: matrix, size: 224),
                )
              else
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    isFa
                        ? 'حجم کانفیگ برای QR بیش از حد بزرگ است؛ از کپی لینک استفاده کنید.'
                        : 'Config too large for QR; please copy the text below.',
                    textAlign: TextAlign.center,
                  ),
                ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SelectableText(
                  payload,
                  maxLines: 3,
                  style: const TextStyle(fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (matrix != null)
          TextButton.icon(
            onPressed: () async {
              try {
                final boundary = key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
                final image = await boundary?.toImage(pixelRatio: 3.0);
                final ByteData? data;
                try {
                  data = await image?.toByteData(format: ui.ImageByteFormat.png);
                } finally {
                  image?.dispose();
                }
                if (data == null) return;
                final loc = await getSaveLocation(
                  suggestedName: 'icedragon-qr.png',
                  acceptedTypeGroups: const [XTypeGroup(label: 'PNG Image', extensions: ['png'])],
                );
                if (loc != null) {
                  await XFile.fromData(
                    data.buffer.asUint8List(),
                    mimeType: 'image/png',
                    name: 'icedragon-qr.png',
                  ).saveTo(loc.path);
                }
              } on Exception {
                // Keep modal open cleanly on cancel/desktop limitations.
              }
            },
            icon: const Icon(Icons.download_rounded, size: 16),
            label: Text(isFa ? 'ذخیره تصویر' : 'Save PNG'),
          ),
        FilledButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: payload));
            Navigator.pop(ctx);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(AppLocalizations.of(context).saved)),
            );
          },
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: Text(isFa ? 'کپی لینک' : 'Copy'),
        ),
      ],
    ),
  );
}

/// Picks a QR code image (PNG/JPEG/GIF) from gallery or file and decodes it
/// via the Go core's `/api/qr/decode` endpoint.
Future<String?> pickAndDecodeQrImage(
  BuildContext context,
  CoreController core,
) async {
  const imageGroup = XTypeGroup(
    label: 'QR Images',
    extensions: ['png', 'jpg', 'jpeg', 'gif'],
    mimeTypes: ['image/png', 'image/jpeg', 'image/gif'],
  );
  final file = await openFile(acceptedTypeGroups: const [imageGroup]);
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  if (bytes.isEmpty) return null;
  final decoded = await core.decodeQrImage(bytes);
  return decoded.trim();
}
