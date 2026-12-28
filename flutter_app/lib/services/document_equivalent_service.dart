import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/models.dart';
import 'document_picker_service.dart';
import 'natural_language_parser.dart';

class DocumentEquivalentService {
  static const String _vpicBase = 'https://vpic.nhtsa.dot.gov/api/vehicles';

  static const Set<String> _geminiInlineMimeTypes = {
    'application/pdf',
    'image/png',
    'image/jpeg',
    'image/jpg',
    'image/webp',
    'image/heic',
    'image/heif',
    'image/gif',
    'text/plain',
    'text/csv',
    'text/html',
  };

  static const Map<String, int> _vinTransliteration = {
    'A': 1, 'B': 2, 'C': 3, 'D': 4, 'E': 5, 'F': 6, 'G': 7, 'H': 8,
    'J': 1, 'K': 2, 'L': 3, 'M': 4, 'N': 5, 'P': 7, 'R': 9,
    'S': 2, 'T': 3, 'U': 4, 'V': 5, 'W': 6, 'X': 7, 'Y': 8, 'Z': 9,
    '0': 0, '1': 1, '2': 2, '3': 3, '4': 4,
    '5': 5, '6': 6, '7': 7, '8': 8, '9': 9,
  };

  static const List<int> _vinWeights = [
    8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2,
  ];

  static const Map<String, int> _vinYearCodeMap = {
    'A': 2010, 'B': 2011, 'C': 2012, 'D': 2013, 'E': 2014,
    'F': 2015, 'G': 2016, 'H': 2017, 'J': 2018, 'K': 2019,
    'L': 2020, 'M': 2021, 'N': 2022, 'P': 2023, 'R': 2024,
    'S': 2025, 'T': 2026, 'V': 2027, 'W': 2028, 'X': 2029,
    'Y': 2030,
  };

  static const Map<String, String> _wmiMakeMap = {
    '1FA': 'Ford', '1FB': 'Ford', '1FC': 'Ford', '1FD': 'Ford',
    '1FM': 'Ford', '1FT': 'Ford', '1ZV': 'Ford', '2FA': 'Ford',
    '2FM': 'Ford', '2FT': 'Ford', '3FA': 'Ford', '3FM': 'Ford',
    '3FT': 'Ford', 'MAJ': 'Ford', 'NM0': 'Ford',
    '1LN': 'Lincoln', '2LM': 'Lincoln', '3LN': 'Lincoln', '5LM': 'Lincoln',
    '5LT': 'Lincoln', 'LJU': 'Lincoln',
    '5NM': 'Hyundai', '5NP': 'Hyundai', '5NT': 'Hyundai', 'KM8': 'Hyundai',
    'KMH': 'Hyundai', 'KMX': 'Hyundai',
    '1YV': 'Mazda', '3MZ': 'Mazda', '4F2': 'Mazda', '4F4': 'Mazda',
    'JM1': 'Mazda', 'JM3': 'Mazda',
    '1N4': 'Nissan', '1N6': 'Nissan', '3N1': 'Nissan', '3N6': 'Nissan',
    '5N1': 'Nissan', 'JN1': 'Nissan', 'JN6': 'Nissan', 'JN8': 'Nissan',
    '1G1': 'Chevrolet', '1GC': 'Chevrolet', '1GN': 'Chevrolet',
    '2G1': 'Chevrolet', '2GC': 'Chevrolet', '2GN': 'Chevrolet',
    '3G1': 'Chevrolet', '3GC': 'Chevrolet', '3GN': 'Chevrolet',
    'KL7': 'Chevrolet',
    '1GK': 'GMC', '1GT': 'GMC', '2GK': 'GMC', '2GT': 'GMC',
    '3GK': 'GMC', '3GT': 'GMC',
    '1C4': 'Jeep', '1J4': 'Jeep', '1J8': 'Jeep', 'ZAC': 'Jeep',
    '1C6': 'Ram', '3C6': 'Ram', '3C7': 'Ram',
    '2T1': 'Toyota', '2T2': 'Toyota', '2T3': 'Toyota', '3TM': 'Toyota',
    '3TY': 'Toyota', '4T1': 'Toyota', '4T3': 'Toyota', '4T4': 'Toyota',
    '5TD': 'Toyota', '5TF': 'Toyota', '5YF': 'Toyota', 'JTD': 'Toyota',
    'JTE': 'Toyota', 'JTM': 'Toyota', 'JT3': 'Toyota',
    '19X': 'Honda', '1HG': 'Honda', '2HG': 'Honda', '2HK': 'Honda',
    '2HJ': 'Honda', '3CZ': 'Honda', '3HG': 'Honda', '5FN': 'Honda',
    '5FP': 'Honda', '5J6': 'Honda', 'JHL': 'Honda', 'JHM': 'Honda',
    '4S3': 'Subaru', '4S4': 'Subaru', 'JF1': 'Subaru', 'JF2': 'Subaru',
    '5XX': 'Kia', '5XY': 'Kia', 'KNA': 'Kia', 'KND': 'Kia', '3KP': 'Kia',
    '1G4': 'Buick', '2G4': 'Buick', '3G5': 'Buick', 'KL4': 'Buick',
    '1G6': 'Cadillac', '1GY': 'Cadillac',
  };

  @visibleForTesting
  static Future<DocumentEquivalentSearchResult> Function({
    required PickedDocumentFile document,
    String extraNotes,
  })? mockSearchHandler;

  static bool get hasMockSearchHandler => mockSearchHandler != null;

  static String _pickNonEmpty(Object? preferred, String fallback) {
    final s = (preferred?.toString() ?? '').trim();
    return s.isNotEmpty ? s : fallback.trim();
  }

  static String inferMimeType(String fileName, String rawMimeType) {
    final cleanMime = rawMimeType.trim().toLowerCase();
    if (cleanMime.isNotEmpty && cleanMime != 'application/octet-stream') {
      return cleanMime == 'image/jpg' ? 'image/jpeg' : cleanMime;
    }
    final dotIdx = fileName.lastIndexOf('.');
    final ext =
        dotIdx >= 0 ? fileName.substring(dotIdx + 1).toLowerCase() : '';
    switch (ext) {
      case 'pdf':
        return 'application/pdf';
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'webp':
        return 'image/webp';
      case 'heic':
        return 'image/heic';
      case 'gif':
        return 'image/gif';
      case 'csv':
        return 'text/csv';
      case 'html':
      case 'htm':
        return 'text/html';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'txt':
      case 'md':
      case 'tsv':
      case 'json':
      case 'xml':
        return 'text/plain';
      default:
        return cleanMime.isNotEmpty ? cleanMime : 'application/octet-stream';
    }
  }

  static String _decodeUtf16BeHex(String hexStr) {
    final clean = hexStr.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '');
    if (clean.length < 2) return '';
    final padded = clean.length.isOdd ? '0$clean' : clean;
    final codeUnits = <int>[];
    if (padded.length == 2) {
      codeUnits.add(int.parse(padded, radix: 16));
    } else {
      for (int i = 0; i + 3 < padded.length; i += 4) {
        codeUnits.add(int.parse(padded.substring(i, i + 4), radix: 16));
      }
    }
    return String.fromCharCodes(codeUnits);
  }

  static Map<int, String> _parsePdfToUnicodeCMap(String cmapText) {
    final cmap = <int, String>{};
    for (final blockMatch in RegExp(
      r'beginbfchar([\s\S]*?)endbfchar',
    ).allMatches(cmapText)) {
      final block = blockMatch.group(1) ?? '';
      for (final m in RegExp(
        r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>',
      ).allMatches(block)) {
        final cid = int.tryParse(m.group(1) ?? '', radix: 16);
        final dst = _decodeUtf16BeHex(m.group(2) ?? '');
        if (cid != null && dst.isNotEmpty) {
          cmap[cid] = dst;
        }
      }
    }

    for (final blockMatch in RegExp(
      r'beginbfrange([\s\S]*?)endbfrange',
    ).allMatches(cmapText)) {
      final block = blockMatch.group(1) ?? '';
      for (final m in RegExp(
        r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(?:<([0-9A-Fa-f]+)>|\[([^\]]*)\])',
      ).allMatches(block)) {
        final start = int.tryParse(m.group(1) ?? '', radix: 16);
        final end = int.tryParse(m.group(2) ?? '', radix: 16);
        if (start == null || end == null || end < start || (end - start) > 4096) {
          continue;
        }
        final baseHex = m.group(3);
        final arrBody = m.group(4);
        if (baseHex != null) {
          final baseVal = int.tryParse(baseHex, radix: 16);
          if (baseVal == null) continue;
          final hexWidth = baseHex.length < 4 ? 4 : baseHex.length;
          for (int idx = 0; start + idx <= end; idx++) {
            final nextHex =
                (baseVal + idx).toRadixString(16).padLeft(hexWidth, '0');
            final dst = _decodeUtf16BeHex(nextHex);
            if (dst.isNotEmpty) cmap[start + idx] = dst;
          }
        } else if (arrBody != null) {
          int idx = 0;
          for (final hm
              in RegExp(r'<([0-9A-Fa-f]+)>').allMatches(arrBody)) {
            if (start + idx > end) break;
            final dst = _decodeUtf16BeHex(hm.group(1) ?? '');
            if (dst.isNotEmpty) cmap[start + idx] = dst;
            idx++;
          }
        }
      }
    }
    return cmap;
  }

  static Uint8List _unescapePdfLiteralBytes(String literal) {
    final out = <int>[];
    int i = 0;
    while (i < literal.length) {
      final ch = literal.codeUnitAt(i);
      if (ch == 0x5C && i + 1 < literal.length) {
        final nxt = literal.codeUnitAt(i + 1);
        if (nxt == 0x6E) {
          out.add(0x0A);
          i += 2;
        } else if (nxt == 0x72) {
          out.add(0x0D);
          i += 2;
        } else if (nxt == 0x74) {
          out.add(0x09);
          i += 2;
        } else if (nxt == 0x62) {
          out.add(0x08);
          i += 2;
        } else if (nxt == 0x66) {
          out.add(0x0C);
          i += 2;
        } else if (nxt == 0x28 || nxt == 0x29 || nxt == 0x5C) {
          out.add(nxt);
          i += 2;
        } else if (nxt >= 0x30 && nxt <= 0x37) {
          int octVal = 0;
          int consumed = 0;
          while (consumed < 3 &&
              (i + 1 + consumed) < literal.length &&
              literal.codeUnitAt(i + 1 + consumed) >= 0x30 &&
              literal.codeUnitAt(i + 1 + consumed) <= 0x37) {
            octVal = (octVal << 3) |
                (literal.codeUnitAt(i + 1 + consumed) - 0x30);
            consumed++;
          }
          out.add(octVal & 0xFF);
          i += 1 + consumed;
        } else if (nxt == 0x0D || nxt == 0x0A) {
          i += 2;
          if (nxt == 0x0D &&
              i < literal.length &&
              literal.codeUnitAt(i) == 0x0A) {
            i++;
          }
        } else {
          out.add(nxt & 0xFF);
          i += 2;
        }
      } else {
        out.add(ch & 0xFF);
        i++;
      }
    }
    return Uint8List.fromList(out);
  }

  static Uint8List _hexToBytes(String rawHex) {
    final clean = rawHex.replaceAll(RegExp(r'\s+'), '');
    if (clean.isEmpty) return Uint8List(0);
    final padded = clean.length.isOdd ? '${clean}0' : clean;
    final out = Uint8List(padded.length ~/ 2);
    for (int i = 0; i < out.length; i++) {
      out[i] = int.tryParse(padded.substring(i * 2, i * 2 + 2), radix: 16) ?? 0;
    }
    return out;
  }

  static List<Uint8List> _extractPdfStreams(Uint8List pdfBytes) {
    final latin = latin1.decode(pdfBytes, allowInvalid: true);
    final streams = <Uint8List>[];
    const zlibDecoder = ZLibDecoder();
    int searchFrom = 0;

    while (searchFrom < latin.length) {
      final sIdx = latin.indexOf('stream', searchFrom);
      if (sIdx < 0) break;
      // Ensure 'stream' is not the tail of 'endstream'
      if (sIdx >= 3 && latin.substring(sIdx - 3, sIdx) == 'end') {
        searchFrom = sIdx + 6;
        continue;
      }
      int dataStart = sIdx + 6;
      if (dataStart < pdfBytes.length && pdfBytes[dataStart] == 0x0D) {
        dataStart++;
      }
      if (dataStart < pdfBytes.length && pdfBytes[dataStart] == 0x0A) {
        dataStart++;
      } else if (dataStart == sIdx + 6) {
        searchFrom = sIdx + 6;
        continue;
      }

      final endIdx = latin.indexOf('endstream', dataStart);
      if (endIdx < 0) break;
      int dataEnd = endIdx;
      if (dataEnd > dataStart && pdfBytes[dataEnd - 1] == 0x0A) dataEnd--;
      if (dataEnd > dataStart && pdfBytes[dataEnd - 1] == 0x0D) dataEnd--;

      if (dataEnd > dataStart) {
        final winStart = sIdx > 1024 ? sIdx - 1024 : 0;
        final win = latin.substring(winStart, sIdx);
        final lastEndObj = win.lastIndexOf('endobj');
        final dictHeader =
            lastEndObj >= 0 ? win.substring(lastEndObj + 6) : win;
        final isBinaryImageOrFont = RegExp(
          r'/Subtype\s*/Image\b|/(?:DCTDecode|JPXDecode|CCITTFaxDecode|JBIG2Decode|Length1)\b',
        ).hasMatch(dictHeader);
        if (!isBinaryImageOrFont) {
          final rawSlice = pdfBytes.sublist(dataStart, dataEnd);
          if (dictHeader.contains('FlateDecode')) {
            if (rawSlice.length > 2 && (rawSlice[0] & 0x0F) == 8) {
              try {
                final dec = zlibDecoder.decodeBytes(rawSlice);
                if (dec.isNotEmpty) {
                  streams.add(Uint8List.fromList(dec));
                }
              } catch (_) {}
            }
          } else {
            streams.add(rawSlice);
          }
        }
      }
      searchFrom = endIdx + 9;
    }
    return streams;
  }

  /// Linear O(N) scanner extracting literal `(...)` and hex `<...>` byte tokens inside a PDF `BT..ET` block.
  /// Eliminates all regex backtracking on escaped or nested parentheses.
  static List<Uint8List> _scanPdfBtTokensLinear(String btBlock) {
    final tokens = <Uint8List>[];
    final len = btBlock.length;
    int i = 0;
    while (i < len) {
      final ch = btBlock.codeUnitAt(i);
      if (ch == 0x28) {
        // Literal string (...) supporting balanced nested parens and backslash escapes
        int depth = 1;
        i++;
        final start = i;
        while (i < len && depth > 0) {
          final c = btBlock.codeUnitAt(i);
          if (c == 0x5C) {
            i += 2;
            continue;
          }
          if (c == 0x28) {
            depth++;
          } else if (c == 0x29) {
            depth--;
            if (depth == 0) break;
          }
          i++;
        }
        if (i > start) {
          final raw = _unescapePdfLiteralBytes(btBlock.substring(start, i));
          if (raw.isNotEmpty) tokens.add(raw);
        }
        i++;
      } else if (ch == 0x3C) {
        // Hex string <...> (skip << dictionary delimiters)
        if (i + 1 < len && btBlock.codeUnitAt(i + 1) == 0x3C) {
          i += 2;
          continue;
        }
        i++;
        final start = i;
        bool validHex = true;
        while (i < len && btBlock.codeUnitAt(i) != 0x3E) {
          final c = btBlock.codeUnitAt(i);
          final isHexOrSpace = (c >= 0x30 && c <= 0x39) ||
              (c >= 0x41 && c <= 0x46) ||
              (c >= 0x61 && c <= 0x66) ||
              c == 0x20 ||
              c == 0x09 ||
              c == 0x0A ||
              c == 0x0D;
          if (!isHexOrSpace) validHex = false;
          i++;
        }
        if (validHex && i > start && i < len) {
          final raw = _hexToBytes(btBlock.substring(start, i));
          if (raw.isNotEmpty) tokens.add(raw);
        }
        i++;
      } else {
        i++;
      }
    }
    return tokens;
  }

  static bool _isBoundaryChar(String s, int idx) {
    if (idx < 0 || idx >= s.length) return true;
    final c = s.codeUnitAt(idx);
    final isAlphaNum = (c >= 0x30 && c <= 0x39) ||
        (c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A) ||
        c == 0x5F;
    return !isAlphaNum;
  }

  static int _indexOfPdfOperator(String s, String op, int fromIndex) {
    int idx = fromIndex;
    while (idx < s.length) {
      final found = s.indexOf(op, idx);
      if (found < 0) return -1;
      if (_isBoundaryChar(s, found - 1) &&
          _isBoundaryChar(s, found + op.length)) {
        return found;
      }
      idx = found + op.length;
    }
    return -1;
  }

  static String _extractPdfReadableText(Uint8List bytes) {
    final streams = _extractPdfStreams(bytes);
    final mergedCmap = <int, String>{};
    final decodedTexts = <String>[];

    for (final st in streams) {
      final txt = latin1.decode(st, allowInvalid: true);
      decodedTexts.add(txt);
      if (txt.contains('begincmap') &&
          (txt.contains('beginbfchar') || txt.contains('beginbfrange'))) {
        mergedCmap.addAll(_parsePdfToUnicodeCMap(txt));
      }
    }

    final pieces = <String>[];

    for (final txt in decodedTexts) {
      if (txt.contains('begincmap') || !txt.contains('BT')) continue;
      int cursor = 0;
      while (cursor < txt.length) {
        final btIdx = _indexOfPdfOperator(txt, 'BT', cursor);
        if (btIdx < 0) break;
        final etIdx = _indexOfPdfOperator(txt, 'ET', btIdx + 2);
        if (etIdx < 0) break;
        final btBlock = txt.substring(btIdx + 2, etIdx);
        cursor = etIdx + 2;

        if (_indexOfPdfOperator(btBlock, 'Tj', 0) < 0 &&
            _indexOfPdfOperator(btBlock, 'TJ', 0) < 0) {
          continue;
        }

        for (final rawBytes in _scanPdfBtTokensLinear(btBlock)) {
          String word = '';
          if (rawBytes.length >= 4 &&
              rawBytes[0] == 0xFE &&
              rawBytes[1] == 0xFF &&
              rawBytes.length.isEven) {
            final units = <int>[];
            for (int j = 2; j + 1 < rawBytes.length; j += 2) {
              units.add((rawBytes[j] << 8) | rawBytes[j + 1]);
            }
            word = String.fromCharCodes(units);
          } else if (mergedCmap.isNotEmpty &&
              rawBytes.length >= 2 &&
              rawBytes.length.isEven &&
              _looksLikeTwoByteCidStream(rawBytes, mergedCmap)) {
            final sb = StringBuffer();
            for (int j = 0; j + 1 < rawBytes.length; j += 2) {
              final cid = (rawBytes[j] << 8) | rawBytes[j + 1];
              final mapped = mergedCmap[cid];
              if (mapped != null) {
                sb.write(mapped);
              }
            }
            word = sb.toString();
          } else {
            final sb = StringBuffer();
            for (final b in rawBytes) {
              if (mergedCmap.containsKey(b) && b < 0x20) {
                sb.write(mergedCmap[b]);
              } else if (b >= 0x20 && b <= 0x7E) {
                sb.writeCharCode(b);
              } else if (b == 0x09 || b == 0x0A || b == 0x0D) {
                sb.write(' ');
              }
            }
            word = sb.toString();
          }

          final trimmed = word.replaceAll(RegExp(r'\s+'), ' ').trim();
          if (trimmed.isNotEmpty) {
            pieces.add(trimmed);
          }
        }
      }
    }

    // Fallback for simple uncompressed PDFs without BT..ET streams
    if (pieces.length < 5) {
      final latin = latin1.decode(bytes, allowInvalid: true);
      final runs = RegExp(r'\(([^\x00-\x1f\\()]{3,120})\)')
          .allMatches(latin)
          .map((m) => (m.group(1) ?? '').trim())
          .where((s) => RegExp(r'[A-Za-z0-9]').hasMatch(s))
          .take(400);
      pieces.addAll(runs);
    }

    final joined = pieces.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return joined.length > 16000 ? joined.substring(0, 16000) : joined;
  }

  static bool _looksLikeTwoByteCidStream(
    Uint8List rawBytes,
    Map<int, String> cmap,
  ) {
    int hits = 0;
    int pairs = 0;
    for (int j = 0; j + 1 < rawBytes.length; j += 2) {
      pairs++;
      final cid = (rawBytes[j] << 8) | rawBytes[j + 1];
      if (cmap.containsKey(cid) || rawBytes[j] <= 0x02) {
        hits++;
      }
    }
    return pairs > 0 && (hits * 2 >= pairs);
  }

  static String _extractDocxReadableText(Uint8List bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      for (final file in archive) {
        if (file.name == 'word/document.xml' && file.isFile) {
          final content = file.content as List<int>;
          final xml = utf8.decode(content, allowMalformed: true);
          final cleaned = xml
              .replaceAll(RegExp(r'</w:p>', caseSensitive: false), '\n')
              .replaceAll(RegExp(r'<[^>]+>'), ' ')
              .replaceAll('&amp;', '&')
              .replaceAll('&lt;', '<')
              .replaceAll('&gt;', '>')
              .replaceAll('&quot;', '"')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
          return cleaned.length > 14000 ? cleaned.substring(0, 14000) : cleaned;
        }
      }
    } catch (_) {}
    return '';
  }

  static String extractReadableTextFromBytes(
    Uint8List bytes,
    String fileName,
    String mimeType,
  ) {
    if (bytes.isEmpty) return '';
    final dotIdx = fileName.lastIndexOf('.');
    final ext =
        dotIdx >= 0 ? fileName.substring(dotIdx + 1).toLowerCase() : '';

    if (ext == 'docx' ||
        mimeType ==
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document') {
      return _extractDocxReadableText(bytes);
    }

    if (mimeType.startsWith('text/') ||
        const ['txt', 'csv', 'tsv', 'md', 'json', 'html', 'htm', 'xml']
            .contains(ext)) {
      final raw = utf8.decode(bytes, allowMalformed: true);
      final cleaned = raw
          .replaceAll(
            RegExp(r'<script[\s\S]*?</script>', caseSensitive: false),
            ' ',
          )
          .replaceAll(
            RegExp(r'<style[\s\S]*?</style>', caseSensitive: false),
            ' ',
          )
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      return cleaned.length > 14000 ? cleaned.substring(0, 14000) : cleaned;
    }

    if (mimeType == 'application/pdf' || ext == 'pdf') {
      return _extractPdfReadableText(bytes);
    }

    return '';
  }

  /// Validates the ISO 3779 / NHTSA position-9 Modulo-11 check digit on a 17-character VIN.
  static bool isIso3779ValidVin(String rawVin) {
    final vin = rawVin.trim().toUpperCase();
    if (!RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(vin)) return false;
    int sum = 0;
    for (int i = 0; i < 17; i++) {
      final val = _vinTransliteration[vin[i]];
      if (val == null) return false;
      sum += val * _vinWeights[i];
    }
    final rem = sum % 11;
    final expected = rem == 10 ? 'X' : '$rem';
    return vin[8] == expected;
  }

  /// Decodes WMI make and 10th-character model year locally from an ISO-3779 VIN.
  static Map<String, dynamic>? decodeVinLocally(String rawVin) {
    final vin = rawVin.trim().toUpperCase();
    if (!RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(vin)) return null;
    final wmi3 = vin.substring(0, 3);
    final make = _wmiMakeMap[wmi3] ?? '';
    final year = _vinYearCodeMap[vin[9]];
    if (make.isEmpty && year == null) return null;
    return <String, dynamic>{
      'vin': vin,
      'year': ?year,
      if (make.isNotEmpty) 'make': make,
    };
  }

  static String extractFirstValidVinFromText(String text) {
    final upper = text.toUpperCase();
    final candidates = <String>[];

    for (final m in RegExp(r'\b[A-HJ-NPR-Z0-9]{17}\b').allMatches(upper)) {
      final c = m.group(0) ?? '';
      if (c.isNotEmpty) candidates.add(c);
    }
    // Also detect split 9+8 window-sticker header VINs (e.g. "1FMUK8DHX VGB03592")
    for (final m in RegExp(
      r'\b([A-HJ-NPR-Z0-9]{9})\s+([A-HJ-NPR-Z0-9]{8})\b',
    ).allMatches(upper)) {
      candidates.add('${m.group(1)}${m.group(2)}');
    }

    // Tier 1: Passes ISO-3779 Modulo-11 check digit AND ends in 4+ plant serial digits
    for (final cand in candidates) {
      if (isIso3779ValidVin(cand) && RegExp(r'\d{4}$').hasMatch(cand)) {
        return cand;
      }
    }
    // Tier 2: Passes ISO-3779 Modulo-11 check digit
    for (final cand in candidates) {
      if (isIso3779ValidVin(cand)) {
        return cand;
      }
    }
    // Tier 3: Known automotive WMI or ends in 5+ sequential serial digits (filters PDF417 barcode noise)
    for (final cand in candidates) {
      final digitCount = RegExp(r'\d').allMatches(cand).length;
      if (digitCount >= 4 &&
          (_wmiMakeMap.containsKey(cand.substring(0, 3)) ||
              RegExp(r'\d{5}$').hasMatch(cand))) {
        return cand;
      }
    }
    return '';
  }

  static Future<Map<String, dynamic>?> _decodeVinHint(String vin) async {
    if (vin.isEmpty) return null;
    final localHint = decodeVinLocally(vin);
    try {
      final res = await http
          .get(
            Uri.parse(
              '$_vpicBase/DecodeVinValues/${Uri.encodeComponent(vin)}?format=json',
            ),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return localHint;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final results = data['Results'] as List<dynamic>? ?? const [];
      if (results.isEmpty || results.first is! Map) return localHint;
      final row = Map<String, dynamic>.from(results.first as Map);
      final rawMake = (row['Make']?.toString() ?? '').trim();
      final make = rawMake.isNotEmpty
          ? _normalizeTitleCaseMake(rawMake)
          : (localHint?['make']?.toString() ?? '');
      final yr = int.tryParse(row['ModelYear']?.toString() ?? '') ??
          (localHint?['year'] as int?);
      if (make.isEmpty && yr == null) return localHint;
      final disp = double.tryParse(row['DisplacementL']?.toString() ?? '');
      return <String, dynamic>{
        'vin': vin,
        'year': yr,
        'make': make,
        'model': (row['Model']?.toString() ?? '').trim(),
        'trim': (row['Trim'] ?? row['Series'] ?? '').toString().trim(),
        'bodyClass': (row['BodyClass']?.toString() ?? '').trim(),
        'driveType': (row['DriveType']?.toString() ?? '').trim(),
        'doors': (row['Doors']?.toString() ?? '').trim(),
        'fuelType': [
          row['FuelTypePrimary']?.toString() ?? '',
          row['ElectrificationLevel']?.toString() ?? '',
        ].map((s) => s.trim()).where((s) => s.isNotEmpty).join(' • '),
        'displacementL': disp != null ? '${disp.toStringAsFixed(1)}L' : '',
      };
    } catch (_) {
      return localHint;
    }
  }

  static String _normalizeTitleCaseMake(String rawMake) {
    final clean = rawMake.trim();
    if (clean.isEmpty) return '';
    final upper = clean.toUpperCase();
    if (upper == 'GMC' || upper == 'BMW' || upper == 'RAM') return upper == 'RAM' ? 'Ram' : upper;
    return clean
        .split(RegExp(r'[\s\-]+'))
        .map((w) => w.isEmpty
            ? ''
            : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
        .join(clean.contains('-') ? '-' : ' ');
  }

  /// Strips standard EPA Fuel Economy & Warranty boilerplate phrases so `$2,000` fuel cost,
  /// `$8,000 to fuel over 5 years`, `15,000 miles per year`, `3YR/36,000`, and
  /// `"average new vehicle"` never pollute target price, max mileage, or condition.
  static String _stripWindowStickerBoilerplate(String text) {
    if (text.isEmpty) return '';
    return text
        .replaceAll(
          RegExp(
            r'You\s+spend\s+\$[\d,]+(?:\.\d+)?\s+more\s+in\s+fuel\s+costs[\s\S]{0,120}?new\s+vehicle\.?',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'Annual\s+fuel\s+cost\s*\$[\d,]+(?:\.\d+)?',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\$2,000\s*\$2,000',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'The\s+average\s+new\s+vehicle\s+gets[\s\S]{0,180}?per\s+gallon\.?',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'based\s+on\s+15,000\s+miles\s+per\s+year',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\b\d+YR/\d{2,3},\d{3}\b',
            caseSensitive: false,
          ),
          ' ',
        );
  }

  /// Extracts target vehicle MSRP / Sale Price accurately from OEM Window Stickers and quotes.
  static double? extractDocumentTargetPrice(
    String rawText, {
    String extraNotes = '',
  }) {
    if (extraNotes.trim().isNotEmpty) {
      final notesBounds =
          NaturalLanguageVehicleParser.extractPriceBoundsFromText(extraNotes);
      if (notesBounds.maxPrice != null && notesBounds.maxPrice! >= 5000) {
        return notesBounds.maxPrice;
      }
    }

    if (rawText.trim().isEmpty) return null;

    // 1. Explicit Window Sticker "TOTAL MSRP $47,410.00" (handles SOLD TO / SHIP TO box interleaved in stream)
    final totalMsrpMatch = RegExp(
      r'TOTAL\s+MSRP(?:\s*[:\-])?[\s\S]{0,280}?\$\s*(\d{2,3},\d{3}(?:\.\d{2})?)',
      caseSensitive: false,
    ).firstMatch(rawText);
    if (totalMsrpMatch != null) {
      final val = double.tryParse(
        (totalMsrpMatch.group(1) ?? '').replaceAll(',', ''),
      );
      if (val != null && val >= 10000 && val <= 300000) return val;
    }

    // 2. Explicit labeled Sale / Internet / Selling / Total / MSRP price
    final labeledMatch = RegExp(
      r'\b(?:Internet\s+Price|Sale\s+Price|Selling\s+Price|Preston\s+Price|Your\s+Price|Net\s+Price|Final\s+Price|Asking\s+Price|Total\s+Price|MSRP)\s*[:\-]?\s*\$\s*(\d{2,3},\d{3}(?:\.\d{2})?)',
      caseSensitive: false,
    ).firstMatch(rawText);
    if (labeledMatch != null) {
      final val = double.tryParse(
        (labeledMatch.group(1) ?? '').replaceAll(',', ''),
      );
      if (val != null && val >= 10000 && val <= 300000) return val;
    }

    final cleaned = _stripWindowStickerBoilerplate(rawText);
    final nlBounds =
        NaturalLanguageVehicleParser.extractPriceBoundsFromText(cleaned);
    if (nlBounds.maxPrice != null &&
        nlBounds.maxPrice! >= 10000 &&
        nlBounds.maxPrice! <= 300000) {
      // Check if multiple realistic vehicle totals exist (e.g., BASE PRICE vs TOTAL MSRP)
      final allRealistic = RegExp(r'\$\s*(\d{2,3},\d{3}(?:\.\d{2})?)\b')
          .allMatches(cleaned)
          .map((m) => double.tryParse((m.group(1) ?? '').replaceAll(',', '')))
          .whereType<double>()
          .where((n) => n >= 12000 && n <= 250000)
          .toList();
      if (allRealistic.length <= 1) {
        return nlBounds.maxPrice;
      }
      allRealistic.sort();
      return allRealistic.last;
    }

    final prices = RegExp(r'\$\s*(\d{2,3},\d{3}(?:\.\d{2})?|\d{5,6})\b')
        .allMatches(cleaned)
        .map((m) => double.tryParse((m.group(1) ?? '').replaceAll(',', '')))
        .whereType<double>()
        .where((n) => n >= 10000 && n <= 250000)
        .toList();
    if (prices.isNotEmpty) {
      prices.sort();
      return prices.last;
    }
    return null;
  }

  /// Extracts explicit `<Year> <Make?> <Model>` vehicle header year (e.g. `2027 EXPLORER ACTIVE 4WD`)
  /// so address numbers or blend dates never override the vehicle's model year.
  static int? _extractExplicitHeaderYear(String text, String model) {
    if (text.trim().isEmpty) return null;
    if (model.trim().isNotEmpty) {
      final escapedModel = RegExp.escape(model.trim())
          .replaceAll(RegExp(r'[\s\\-]+'), r'[\s\-]+');
      final m = RegExp(
        '\\b(20[12]\\d|2030)\\s+(?:[A-Za-z\\-]+\\s+)?$escapedModel\\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (m != null) {
        return int.tryParse(m.group(1) ?? '');
      }
    }
    final descMatch = RegExp(
      r'VEHICLE\s+DESCRIPTION[\s\S]{0,80}?\b(20[12]\d|2030)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (descMatch != null) {
      return int.tryParse(descMatch.group(1) ?? '');
    }
    return null;
  }

  static String _extractExplicitHeaderTrim(
    String text,
    String make,
    String model,
  ) {
    if (text.trim().isEmpty || model.trim().isEmpty) return '';
    final escapedModel = RegExp.escape(model.trim())
        .replaceAll(RegExp(r'[\s\\-]+'), r'[\s\-]+');
    final m = RegExp(
      '\\b(?:20[12]\\d|2030)\\s+(?:[A-Za-z\\-]+\\s+)?$escapedModel\\s+([A-Za-z0-9\\-\\s]{2,28}?)(?=\\s+(?:4WD|AWD|FWD|RWD|4X4|4X2|EXTERIOR|INTERIOR|\\d{2,3}"\\s*WHEELBASE)\\b|\\n|\$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (m != null) {
      final clause = (m.group(1) ?? '').trim();
      final extracted = NaturalLanguageVehicleParser.extractTrimFromText(
        clause,
        currentModel: model,
        currentMake: make,
      );
      if (extracted.isNotEmpty) return extracted;
    }
    return '';
  }

  static String _extractLabeledExteriorColor(String text) {
    final m = RegExp(
      r'\bEXTERIOR(?:\s+COLOR)?\s*[:\-]?\s*(?:1\d{2}"\s*WHEELBASE\s+)?([A-Z][A-Z0-9\s\-/]{2,36}?)(?=\s+(?:INTERIOR|2\.\dL|3\.\dL|5\.\dL|\d+-SPEED|ENGINE|TRANSMISSION)\b|\n|$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (m != null) {
      final clause = (m.group(1) ?? '').trim();
      final parsed = NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': clause,
      });
      final c = (parsed['exteriorColor']?.toString() ?? '').trim();
      if (c.isNotEmpty) return c;
    }
    return '';
  }

  static String classifyBodyCategory(String text) {
    final s = text.toLowerCase();
    if (RegExp(
      r'\b(?:f-?150|f-?250|f-?350|f-?450|super\s*duty|ranger|maverick|silverado|sierra|colorado|canyon|ram\s*1500|ram\s*2500|ram\s*3500|tundra|tacoma|frontier|titan|santa\s*cruz|gladiator|ridgeline|pickup|truck|crew\s*cab|supercab|regular\s*cab)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Pickup Truck';
    }
    if (RegExp(
      r'\b(?:transit|savana|express|sprinter|promaster|cargo\s*van|passenger\s*van|minivan|odyssey|sienna|pacifica|carnival)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Van / Minivan';
    }
    if (RegExp(
      r'\b(?:expedition|navigator|tahoe|suburban|yukon|escalade|wagoneer|sequoia|armada|qx80)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Full-Size 3-Row SUV';
    }
    if (RegExp(
      r'\b(?:explorer|aviator|palisade|telluride|cx-?90|cx-?9|highlander|grand\s*highlander|pilot|pathfinder|traverse|enclave|acadia|atlas|ascent|mdx|3rd[\s\-]*row|three[\s\-]*row|7[\s\-]*passenger|8[\s\-]*passenger)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return '3-Row SUV';
    }
    if (RegExp(
      r'\b(?:nautilus|corsair|gv70|gv80|rx\s*350|nx\s*350|x3|x5|q5|q7|glc|gle|xt5|xt6|xc60|xc90|rdx|luxury\s*suv)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Luxury SUV';
    }
    if (RegExp(
      r'\b(?:bronco(?!\s*sport)|wrangler|4runner|land\s*cruiser|defender)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Off-Road SUV';
    }
    if (RegExp(
      r'\b(?:santa\s*fe|cx-?70|murano|edge|blazer|passport|outback|grand\s*cherokee|crown\s*signia|venza|midsize\s*suv)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Midsize SUV';
    }
    if (RegExp(
      r'\b(?:escape|bronco\s*sport|tucson|kona|venue|cx-?50|cx-?5|cx-?30|rogue|kicks|equinox|trailblazer|trax|rav4|cr-?v|hr-?v|forester|crosstrek|sportage|seltos|compass|cherokee|terrain|encore|compact\s*suv|suv|crossover|sport\s*utility)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Compact / Midsize SUV';
    }
    if (RegExp(
      r'\b(?:mustang(?!\s*mach)|corvette|camaro|challenger|miata|mx-?5|supra|brz|gr86|coupe|convertible)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Sports Car / Coupe';
    }
    if (RegExp(
      r'\b(?:elantra|sonata|mazda3|altima|sentra|versa|malibu|camry|corolla|accord|civic|prius|jetta|k4|k5|sedan|hatchback)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Sedan / Hatchback';
    }
    return 'SUV / Crossover';
  }

  static String _classifyTrimTier(String trim) {
    final s = trim.toLowerCase();
    if (s.isEmpty) return '';
    if (RegExp(
      r'\b(?:black\s*label|platinum|king\s*ranch|limited|calligraphy|signature|turbo\s*s|turbo\s*premium\s*plus|high\s*country|premier|premiere|denali|reserve|summit|overland|autobiography|touring|prestige)\b',
    ).hasMatch(s)) {
      return 'luxury';
    }
    if (RegExp(
      r'\b(?:active|lariat|st-?line|st|xlt|sel|preferred|lt|rst|z71|tremor|badlands|outer\s*banks|big\s*bend|rock\s*creek|carbon\s*edition|n\s*line|sv|ex-?l|ex|sport)\b',
    ).hasMatch(s)) {
      return 'mid';
    }
    if (RegExp(r'\b(?:xl|se|s|base|wt|work\s*truck|ls|lx|le|select)\b')
        .hasMatch(s)) {
      return 'entry';
    }
    return 'mid';
  }

  static List<Map<String, String>> _defaultCrossBrandEquivalents(
    String make,
    String model,
    String bodyCategory,
    String powertrain,
  ) {
    final key = '$make $model'.toLowerCase();
    final isHyb =
        RegExp(r'hybrid|hev|phev', caseSensitive: false).hasMatch(powertrain);
    if (RegExp(r'explorer|highlander|pilot|telluride|atlas|ascent|traverse|mdx')
            .hasMatch(key) ||
        bodyCategory == '3-Row SUV') {
      return [
        {'make': 'Ford', 'model': 'Explorer'},
        {'make': 'Hyundai', 'model': isHyb ? 'Santa Fe' : 'Palisade'},
        {'make': 'Mazda', 'model': 'CX-90'},
        {'make': 'Lincoln', 'model': 'Aviator'},
        {'make': 'Chevrolet', 'model': 'Traverse'},
        {'make': 'Nissan', 'model': 'Pathfinder'},
      ];
    }
    if (RegExp(r'nautilus|rx|x5|gle|q7|gv80|xc90|mdx|xt5|xt6').hasMatch(key) ||
        bodyCategory == 'Luxury SUV') {
      return [
        {'make': 'Lincoln', 'model': 'Nautilus'},
        {'make': 'Lincoln', 'model': 'Aviator'},
        {'make': 'Lincoln', 'model': 'Corsair'},
        {'make': 'Mazda', 'model': 'CX-70'},
        {'make': 'Mazda', 'model': 'CX-90'},
        {'make': 'Hyundai', 'model': 'Palisade'},
      ];
    }
    if (RegExp(
            r'outback|santa\s*fe|passport|murano|edge|blazer|grand\s*cherokee|cx-?70|crown\s*signia|venza')
        .hasMatch(key) ||
        bodyCategory == 'Midsize SUV') {
      return [
        {'make': 'Mazda', 'model': 'CX-70'},
        {'make': 'Mazda', 'model': 'CX-50'},
        {'make': 'Hyundai', 'model': 'Santa Fe'},
        {'make': 'Ford', 'model': 'Explorer'},
        {'make': 'Nissan', 'model': 'Murano'},
        {'make': 'Chevrolet', 'model': 'Blazer'},
      ];
    }
    if (RegExp(r'rav4|cr-?v|forester|sportage|rogue|tucson|cx-?5|equinox|escape')
        .hasMatch(key)) {
      return [
        {'make': 'Mazda', 'model': 'CX-50'},
        {'make': 'Mazda', 'model': 'CX-5'},
        {'make': 'Hyundai', 'model': 'Tucson'},
        {'make': 'Ford', 'model': 'Escape'},
        {'make': 'Ford', 'model': 'Bronco Sport'},
        {'make': 'Chevrolet', 'model': 'Equinox'},
        {'make': 'Nissan', 'model': 'Rogue'},
      ];
    }
    if (bodyCategory == 'Pickup Truck') {
      if (RegExp(r'2500|3500|f-?250|f-?350|hd').hasMatch(key)) {
        return [
          {'make': 'Ford', 'model': 'F-250'},
          {'make': 'Ford', 'model': 'F-350'},
          {'make': 'Chevrolet', 'model': 'Silverado 2500HD'},
        ];
      }
      if (RegExp(r'tacoma|colorado|canyon|frontier|ranger|maverick')
          .hasMatch(key)) {
        return [
          {'make': 'Ford', 'model': 'Ranger'},
          {'make': 'Ford', 'model': 'Maverick'},
          {'make': 'Chevrolet', 'model': 'Colorado'},
          {'make': 'Nissan', 'model': 'Frontier'},
        ];
      }
      return [
        {'make': 'Ford', 'model': 'F-150'},
        {'make': 'Chevrolet', 'model': 'Silverado 1500'},
        {'make': 'Ram', 'model': '1500'},
        {'make': 'GMC', 'model': 'Sierra 1500'},
      ];
    }
    if (bodyCategory == 'Full-Size 3-Row SUV') {
      return [
        {'make': 'Ford', 'model': 'Expedition'},
        {'make': 'Lincoln', 'model': 'Navigator'},
        {'make': 'Chevrolet', 'model': 'Tahoe'},
        {'make': 'Chevrolet', 'model': 'Suburban'},
      ];
    }
    if (bodyCategory == 'Sedan / Hatchback') {
      return [
        {'make': 'Hyundai', 'model': 'Sonata'},
        {'make': 'Hyundai', 'model': 'Elantra'},
        {'make': 'Mazda', 'model': 'Mazda3'},
        {'make': 'Nissan', 'model': 'Altima'},
        {'make': 'Nissan', 'model': 'Sentra'},
      ];
    }
    return const [];
  }

  static ({
    String documentSummary,
    String extractedGuestName,
    DocumentExtractedVehicleProfile profile,
  }) buildFallbackProfile({
    required String fileName,
    required String readableText,
    Map<String, dynamic>? vinDecoded,
    String extraNotes = '',
  }) {
    final cleanedDocText = _stripWindowStickerBoilerplate(readableText);
    final combinedText = [cleanedDocText, extraNotes]
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .join('\n');

    final nlParsed = NaturalLanguageVehicleParser.parseCriteriaMap({
      'make': vinDecoded?['make']?.toString() ?? '',
      'model': vinDecoded?['model']?.toString() ?? '',
      'trim': vinDecoded?['trim']?.toString() ?? '',
      'doors': vinDecoded?['doors']?.toString() ?? '',
      'minYear': vinDecoded?['year'],
      'maxYear': vinDecoded?['year'],
      'notes': combinedText,
    });

    final make = _pickNonEmpty(nlParsed['make'], vinDecoded?['make']?.toString() ?? '');
    final model = _pickNonEmpty(nlParsed['model'], vinDecoded?['model']?.toString() ?? '');
    final headerTrim = _extractExplicitHeaderTrim(combinedText, make, model);
    String trim = headerTrim.isNotEmpty
        ? headerTrim
        : _pickNonEmpty(nlParsed['trim'], vinDecoded?['trim']?.toString() ?? '');
    if (trim.isEmpty && combinedText.isNotEmpty) {
      trim = NaturalLanguageVehicleParser.extractTrimFromText(
        combinedText,
        currentModel: model,
        currentMake: make,
      );
    }

    final headerYear = _extractExplicitHeaderYear(combinedText, model);
    final year = (vinDecoded?['year'] as num?)?.toInt() ??
        headerYear ??
        (nlParsed['minYear'] as num?)?.toInt() ??
        (nlParsed['maxYear'] as num?)?.toInt();

    final powertrainText =
        '$combinedText ${vinDecoded?['fuelType'] ?? ''} ${nlParsed['engineSpec'] ?? ''}';
    String powertrain = 'Any';
    if (RegExp(r'plug[\s\-]*in|\bphev\b', caseSensitive: false)
        .hasMatch(powertrainText)) {
      powertrain = 'Plug-In Hybrid';
    } else if (RegExp(r'\bhybrid\b|\bfhev\b|\bhev\b', caseSensitive: false)
        .hasMatch(powertrainText)) {
      powertrain = 'Hybrid';
    } else if (RegExp(
      r'\belectric\b|\bbev\b|\blightning\b|\bmach-?e\b|\bioniq\b',
      caseSensitive: false,
    ).hasMatch(powertrainText)) {
      powertrain = 'Electric';
    } else if (RegExp(r'\bdiesel\b|power\s*stroke|duramax', caseSensitive: false)
        .hasMatch(powertrainText)) {
      powertrain = 'Diesel';
    } else if (RegExp(r'\bv8\b|5\.0l|7\.3l|6\.2l', caseSensitive: false)
        .hasMatch(powertrainText)) {
      powertrain = 'V8';
    } else if (RegExp(r'ecoboost|turbo', caseSensitive: false)
        .hasMatch(powertrainText)) {
      powertrain = 'Turbo / EcoBoost';
    }

    final bodyCategory = classifyBodyCategory(
      '$make $model $trim ${vinDecoded?['bodyClass'] ?? ''} $combinedText',
    );

    final targetPrice = extractDocumentTargetPrice(
      readableText,
      extraNotes: extraNotes,
    );

    String drivetrain = (nlParsed['drivetrain']?.toString() ?? 'Any').trim();
    final vinDt = (vinDecoded?['driveType']?.toString() ?? '').toLowerCase();
    if (drivetrain == 'Any' && vinDt.isNotEmpty) {
      if (RegExp(r'4wd|4x4|four').hasMatch(vinDt)) {
        drivetrain = '4WD';
      } else if (RegExp(r'awd|all').hasMatch(vinDt)) {
        drivetrain = 'AWD';
      } else if (RegExp(r'fwd|front').hasMatch(vinDt)) {
        drivetrain = 'FWD';
      } else if (RegExp(r'rwd|rear').hasMatch(vinDt)) {
        drivetrain = 'RWD';
      }
    }

    final labeledColor = _extractLabeledExteriorColor(readableText);
    final exteriorColor = labeledColor.isNotEmpty
        ? labeledColor
        : (nlParsed['exteriorColor']?.toString() ?? '').trim();

    // Only keep maxMileage when explicitly stated in salesperson notes or odometer field
    int? maxMileage;
    if (extraNotes.trim().isNotEmpty) {
      final notesParsed = NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': extraNotes,
      });
      maxMileage = (notesParsed['maxMileage'] as num?)?.toInt();
    }

    final keyFeatures = <String>[
      ...((nlParsed['features'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())),
      ...((nlParsed['strictPackages'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())),
    ];
    final featChecks = <(String, RegExp)>[
      ('Leather Seats', RegExp(r'\bleather\b', caseSensitive: false)),
      (
        'Sunroof/Moonroof',
        RegExp(r'\b(?:sunroof|moonroof|panoramic|vista\s*roof)\b',
            caseSensitive: false)
      ),
      (
        'Navigation System',
        RegExp(r'\b(?:navigation|nav|google\s+maps)\b', caseSensitive: false)
      ),
      ('Apple CarPlay', RegExp(r'\bcarplay\b', caseSensitive: false)),
      ('Android Auto', RegExp(r'\bandroid\s*auto\b', caseSensitive: false)),
      (
        'Blind Spot Monitor',
        RegExp(r'\b(?:blind\s*spot|blis|co-?pilot360)\b', caseSensitive: false)
      ),
      (
        'Heated Seats',
        RegExp(
          r'\b(?:heated\s*(?:front\s*)?seats|front\s+row\s+heated\s+seats|heated\s+steering)\b',
          caseSensitive: false,
        )
      ),
      (
        '3rd Row Seating',
        RegExp(
          r'\b(?:3rd[\s\-]*row|third[\s\-]*row|2nd\s+row\s+captain|7[\s\-]*passenger|8[\s\-]*passenger)\b',
          caseSensitive: false,
        )
      ),
      (
        'Tow Hitch',
        RegExp(
          r'\b(?:tow\s*(?:package|hitch|haul|pkg)|trailer\s+tow|max\s*trailer)\b',
          caseSensitive: false,
        )
      ),
      (
        '360 Camera',
        RegExp(r'\b(?:360[\s°\-]*camera|surround\s*view)\b',
            caseSensitive: false)
      ),
      ('Remote Start', RegExp(r'\bremote\s*start\b', caseSensitive: false)),
    ];
    for (final entry in featChecks) {
      if (entry.$2.hasMatch(combinedText) && !keyFeatures.contains(entry.$1)) {
        keyFeatures.add(entry.$1);
      }
    }

    final isOemMonroneySticker = RegExp(
      r'STANDARD\s+EQUIPMENT\s+INCLUDED|GOVERNMENT\s+5-STAR\s+SAFETY|TOTAL\s+MSRP',
      caseSensitive: false,
    ).hasMatch(readableText);
    final rawCond = (nlParsed['condition']?.toString() ?? 'Any').trim();
    final cond = isOemMonroneySticker && rawCond == 'Any'
        ? 'New'
        : (rawCond.isNotEmpty ? rawCond : 'Any');

    final labelParts = <String>[
      if (cond.isNotEmpty && cond != 'Any') cond,
      if (year != null) '$year',
      if (make.isNotEmpty) make,
      if (model.isNotEmpty) model,
      if (trim.isNotEmpty) trim,
      if (drivetrain != 'Any') drivetrain,
      if (powertrain != 'Any' &&
          !RegExp(r'hybrid', caseSensitive: false).hasMatch('$model $trim'))
        powertrain,
    ];
    final label = labelParts.join(' ');
    final summary = label.isNotEmpty
        ? 'Extracted target specifications from "$fileName": $label${targetPrice != null ? ' (~\$${targetPrice.toStringAsFixed(0)})' : ''}.'
        : 'Analyzed "$fileName" for vehicle class ($bodyCategory), budget, and equipment preferences.';

    return (
      documentSummary: summary,
      extractedGuestName: '',
      profile: DocumentExtractedVehicleProfile(
        condition: cond,
        year: year,
        minYear: year != null
            ? year - 2
            : (nlParsed['minYear'] as num?)?.toInt(),
        maxYear: year != null
            ? year + 1
            : (nlParsed['maxYear'] as num?)?.toInt(),
        make: make,
        model: model,
        trim: trim,
        bodyCategory: bodyCategory,
        doors: _pickNonEmpty(nlParsed['doors'], vinDecoded?['doors']?.toString() ?? ''),
        cabStyle: (nlParsed['cabStyle']?.toString() ?? '').trim(),
        bedLength: (nlParsed['bedLength']?.toString() ?? '')
            .replaceAll("'", '')
            .trim(),
        drivetrain: drivetrain,
        powertrain: powertrain,
        engineSpec: _pickNonEmpty(
          nlParsed['engineSpec'],
          vinDecoded?['displacementL']?.toString() ?? '',
        ),
        targetPrice: targetPrice,
        maxMileage: maxMileage,
        exteriorColor: exteriorColor,
        keyFeatures: keyFeatures.take(10).toList(),
        equivalentPrestonModels: _defaultCrossBrandEquivalents(
          make,
          model,
          bodyCategory,
          powertrain,
        ),
      ),
    );
  }

  /// Scores and ranks EVERY vehicle in the entire `prestonmotor.com` catalog using the strict
  /// priority hierarchy: **1) Make & Model → 2) Model Year → 3) Price → 4) Trim/Drivetrain/Features**.
  static List<EquivalentVehicleMatch> scoreInventoryEquivalence(
    DocumentExtractedVehicleProfile ref,
    List<Map<String, dynamic>> catalogVehicles,
  ) {
    final refMake = ref.make.trim().toLowerCase();
    final refModel = ref.model.trim();
    final refTrim = ref.trim.trim();
    final refTrimTier = _classifyTrimTier(refTrim);
    final refBody = ref.bodyCategory.trim().isNotEmpty
        ? ref.bodyCategory.trim()
        : classifyBodyCategory('${ref.make} ${ref.model} ${ref.trim}');
    final refPowertrain = ref.powertrain.trim().toLowerCase();
    final refDt = ref.drivetrain.trim().toUpperCase();
    final refPrice =
        (ref.targetPrice != null && ref.targetPrice! > 0) ? ref.targetPrice : null;
    final refYear = ref.year;
    final refCond = ref.condition.trim().toLowerCase();
    final refColor = ref.exteriorColor.trim();
    final refBed = ref.bedLength.replaceAll("'", '').trim();
    final refCab = ref.cabStyle.trim().toLowerCase();
    final refDoors = ref.doors.trim();

    final scored = <({
      int makeModelTier,
      int yearDistance,
      double priceDistance,
      int rawPoints,
      EquivalentVehicleMatch match,
    })>[];

    for (final v in catalogVehicles) {
      int points = 30;
      final matchingHighlights = <String>[];
      final keyDifferences = <String>[];

      final vMake = (v['make']?.toString() ?? '').trim();
      final vModel = (v['model']?.toString() ?? '').trim();
      final vTrim = (v['trim']?.toString() ?? '').trim();
      final vCond = (v['condition']?.toString() ?? '').trim();
      final vTitle = (v['title']?.toString() ?? '').trim();
      final vLocation =
          (v['location']?.toString() ?? 'Preston Automotive Group').trim();

      final vMakeLower = vMake.toLowerCase();
      final sameModel = refModel.isNotEmpty &&
          NaturalLanguageVehicleParser.doesVehicleMatchModel(refModel, v);
      final sameMake = (refMake.isNotEmpty &&
              (vMakeLower == refMake ||
                  (vMakeLower.isEmpty &&
                      vTitle.toLowerCase().contains(refMake)))) ||
          (refMake.isEmpty && sameModel);
      final isExactMakeAndModel =
          (sameMake && sameModel) || (refModel.isNotEmpty && sameModel && vMakeLower.isEmpty);

      final isSuggestedEquivModel = !isExactMakeAndModel &&
          ref.equivalentPrestonModels.any((em) {
            final emMake = (em['make'] ?? '').trim().toLowerCase();
            final emModel = (em['model'] ?? '').trim();
            return (emMake.isEmpty || emMake == vMakeLower) &&
                emModel.isNotEmpty &&
                NaturalLanguageVehicleParser.doesVehicleMatchModel(emModel, v);
          });

      final vBody = classifyBodyCategory(
        '$vMake $vModel $vTrim ${v['bodyStyle'] ?? ''} ${v['bodyType'] ?? ''} ${v['commentsSummary'] ?? ''}',
      );

      // 1. PRIORITY #1: Make & Model Hierarchy
      int makeModelTier = 0;
      String matchTier = 'Closest Segment Alternative';
      if (isExactMakeAndModel) {
        makeModelTier = 4;
        points += 52;
        matchingHighlights.add(
          'Same ${vMake.isNotEmpty ? vMake : ref.make} ${vModel.isNotEmpty ? vModel : refModel} Make & Model',
        );
        matchTier = 'Same Make & Model • Closest Spec';
      } else if (isSuggestedEquivModel) {
        makeModelTier = 3;
        points += 24;
        matchingHighlights.add('Direct $refBody Equivalent ($vMake $vModel)');
        if (refMake.isNotEmpty && refModel.isNotEmpty) {
          keyDifferences.add('$vMake $vModel equivalent to ${ref.make} $refModel');
        }
        matchTier = 'Closest Cross-Brand Equivalent';
      } else if (sameMake && vBody == refBody) {
        makeModelTier = 3;
        points += 22;
        matchingHighlights.add('Same $vMake Brand • $vBody');
        if (refModel.isNotEmpty) {
          keyDifferences.add('$vMake $vModel vs. ${ref.make} $refModel');
        }
        matchTier = 'Same Brand • Closest Segment';
      } else if (vBody == refBody) {
        makeModelTier = 2;
        points += 15;
        matchingHighlights.add('Matching $vBody Segment');
        if (refMake.isNotEmpty && refModel.isNotEmpty) {
          keyDifferences.add('$vMake $vModel in same $vBody class');
        }
        matchTier =
            sameMake ? 'Same Brand • Closest Segment' : 'Closest Cross-Brand Equivalent';
      } else if (refBody.contains('SUV') && vBody.contains('SUV')) {
        makeModelTier = 1;
        points += 6;
        keyDifferences.add('$vBody vs. $refBody');
      } else {
        makeModelTier = 0;
        points -= 28;
        keyDifferences.add('$vBody body style');
      }

      // 2. PRIORITY #2: Model Year Closeness
      final vYear = (v['year'] as num?)?.toInt();
      int yearDistance = 99;
      if (refYear != null && vYear != null) {
        final yrDiff = (vYear - refYear).abs();
        yearDistance = yrDiff;
        if (yrDiff == 0) {
          points += 24;
          matchingHighlights.add('Exact $vYear Model Year');
        } else if (yrDiff == 1) {
          points += 20;
          matchingHighlights.add('Closest $vYear Model Year');
          if (isExactMakeAndModel) {
            keyDifferences.add('$vYear model year vs. $refYear');
          }
        } else if (yrDiff == 2) {
          points += 15;
          keyDifferences.add('$vYear model year vs. $refYear');
        } else if (yrDiff == 3) {
          points += 10;
          keyDifferences.add('$vYear model year vs. $refYear');
        } else if (yrDiff == 4) {
          points += 5;
          keyDifferences.add('$vYear model year vs. $refYear');
        } else {
          points -= ((yrDiff - 4) * 3).clamp(3, 15);
          keyDifferences.add('$vYear model year vs. $refYear');
        }
      } else if (refYear == null) {
        yearDistance = 0;
      }

      // 3. PRIORITY #3: Price Closeness
      final pr = (v['price'] as num?)?.toDouble();
      final msrp = (v['msrp'] as num?)?.toDouble();
      final effectivePrice = (pr != null && pr > 0)
          ? pr
          : ((msrp != null && msrp > 0) ? msrp : null);
      double priceDistance = double.maxFinite;
      if (refPrice != null && effectivePrice != null) {
        final diff = effectivePrice - refPrice;
        priceDistance = diff.abs();
        final pctDiff = priceDistance / refPrice;
        if (pctDiff <= 0.05) {
          points += 18;
          matchingHighlights.add(
            diff <= 0
                ? '\$${effectivePrice.toStringAsFixed(0)} (\$${diff.abs().toStringAsFixed(0)} under target)'
                : '\$${effectivePrice.toStringAsFixed(0)} (Within 5% of target)',
          );
        } else if (pctDiff <= 0.10) {
          points += 15;
          matchingHighlights.add(
            diff <= 0
                ? '\$${effectivePrice.toStringAsFixed(0)} (\$${diff.abs().toStringAsFixed(0)} under target)'
                : '\$${effectivePrice.toStringAsFixed(0)} (Within 10% of target)',
          );
        } else if (pctDiff <= 0.18) {
          points += 11;
          if (diff < 0) {
            matchingHighlights.add(
              '\$${diff.abs().toStringAsFixed(0)} below target price',
            );
          } else {
            keyDifferences.add(
              '\$${diff.toStringAsFixed(0)} above document price',
            );
          }
        } else if (pctDiff <= 0.28) {
          points += 5;
          keyDifferences.add(
            diff > 0
                ? '\$${diff.toStringAsFixed(0)} higher price tier'
                : '\$${diff.abs().toStringAsFixed(0)} lower price tier',
          );
        } else {
          final penalty = ((pctDiff - 0.28) * 28).round().clamp(1, 16);
          points -= penalty;
          keyDifferences.add(
            diff > 0
                ? '\$${diff.toStringAsFixed(0)} higher price tier'
                : '\$${diff.abs().toStringAsFixed(0)} lower price tier',
          );
        }
      } else if (refPrice == null) {
        priceDistance = 0;
      }

      // 4. Secondary Tie-Breakers: Trim, Powertrain, Drivetrain, Condition, Color, Features
      if (refTrim.isNotEmpty &&
          NaturalLanguageVehicleParser.doesVehicleMatchTrim(refTrim, v)) {
        points += 8;
        matchingHighlights.add('${vTrim.isNotEmpty ? vTrim : refTrim} Trim');
        if (isExactMakeAndModel && yearDistance <= 1) {
          matchTier = 'Exact / Near-Identical Match';
        }
      } else if (refTrimTier.isNotEmpty &&
          vTrim.isNotEmpty &&
          _classifyTrimTier(vTrim) == refTrimTier) {
        points += 4;
        matchingHighlights.add('Comparable $vTrim Equipment Tier');
        if (refTrim.isNotEmpty && isExactMakeAndModel) {
          keyDifferences.add('$vTrim trim vs. $refTrim');
        }
      } else if (refTrim.isNotEmpty && vTrim.isNotEmpty && isExactMakeAndModel) {
        keyDifferences.add('$vTrim trim vs. $refTrim');
      }

      final vPowerText =
          '${v['fuelType'] ?? ''} ${v['engine'] ?? ''} $vTitle ${v['commentsSummary'] ?? ''}'
              .toLowerCase();
      final vIsHybrid =
          RegExp(r'hybrid|\bfhev\b|\bhev\b|gas/electric').hasMatch(vPowerText);
      final vIsPhev = RegExp(r'plug[\s\-]*in|\bphev\b').hasMatch(vPowerText);
      final vIsElectric =
          RegExp(r'\belectric\b|\bbev\b|\blightning\b|\bmach-?e\b|\bioniq\b')
                  .hasMatch(vPowerText) &&
              !vIsHybrid;
      final vIsDiesel =
          RegExp(r'\bdiesel\b|power\s*stroke|duramax').hasMatch(vPowerText);

      if (refPowertrain.isNotEmpty && refPowertrain != 'any') {
        if (refPowertrain.contains('plug') && vIsPhev) {
          points += 6;
          matchingHighlights.add('Plug-In Hybrid Powertrain');
        } else if (refPowertrain.contains('hybrid') && (vIsHybrid || vIsPhev)) {
          points += 6;
          matchingHighlights.add('Hybrid Powertrain');
        } else if (refPowertrain.contains('electric') && vIsElectric) {
          points += 6;
          matchingHighlights.add('All-Electric Powertrain');
        } else if (refPowertrain.contains('diesel') && vIsDiesel) {
          points += 6;
          matchingHighlights.add('Diesel Powertrain');
        } else if (refPowertrain.contains('v8') &&
            RegExp(r'\bv8\b|5\.0l|7\.3l|6\.2l').hasMatch(vPowerText)) {
          points += 5;
          matchingHighlights.add('${v['engine'] ?? 'V8'} Engine');
        } else if (refPowertrain.contains('turbo') &&
            RegExp(r'ecoboost|turbo').hasMatch(vPowerText)) {
          points += 5;
          matchingHighlights.add('Turbocharged Engine');
        } else if (refPowertrain.contains('gas') &&
            !vIsElectric &&
            !vIsDiesel) {
          points += 3;
        } else if (refPowertrain.contains('hybrid') && !vIsHybrid) {
          points -= 3;
          keyDifferences.add('${v['fuelType'] ?? 'Gasoline'} vs. Hybrid');
        }
      }

      final vDt = (v['drivetrain']?.toString() ?? '').toUpperCase();
      if (refDt.isNotEmpty && refDt != 'ANY') {
        if (vDt.contains(refDt)) {
          points += 6;
          matchingHighlights.add('${v['drivetrain'] ?? refDt} Drivetrain');
        } else if ((refDt == '4WD' && vDt.contains('AWD')) ||
            (refDt == 'AWD' && vDt.contains('4WD'))) {
          points += 5;
          matchingHighlights.add('${v['drivetrain']} All-Weather Traction');
        } else if (vDt.isNotEmpty) {
          points -= 3;
          keyDifferences.add('${v['drivetrain']} vs. $refDt');
        }
      } else if (vDt.isNotEmpty) {
        matchingHighlights.add('${v['drivetrain']} Drivetrain');
      }

      final vcLower = vCond.toLowerCase();
      if (refCond.isNotEmpty && refCond != 'any') {
        if ((refCond == 'new' && vcLower.contains('new')) ||
            (refCond == 'cpo' && vcLower.contains('certified')) ||
            (refCond == 'pre-owned' && !vcLower.contains('new'))) {
          points += 3;
        } else if (vCond.isNotEmpty) {
          keyDifferences.add('$vCond condition');
        }
      }

      if (refBed.isNotEmpty) {
        final vBed = NaturalLanguageVehicleParser.extractBedLengthFromVehicle(
          v,
          fullCommentsClean:
              (v['fullCommentsSearchText'] ?? v['commentsSummary'] ?? '')
                  .toString(),
        ).replaceAll("'", '').trim();
        if (vBed.isNotEmpty && vBed == refBed) {
          points += 5;
          matchingHighlights.add(
            NaturalLanguageVehicleParser.formatBedLengthLabel(vBed),
          );
        } else if (vBed.isNotEmpty) {
          keyDifferences.add(
            '${NaturalLanguageVehicleParser.formatBedLengthLabel(vBed)} vs. ${NaturalLanguageVehicleParser.formatBedLengthLabel(refBed)}',
          );
        }
      }

      final vCab = (v['cabStyle']?.toString() ?? '').trim();
      if (refCab.isNotEmpty && vCab.isNotEmpty) {
        if (vCab.toLowerCase() == refCab) {
          points += 4;
          matchingHighlights.add(vCab);
        } else {
          keyDifferences.add('$vCab vs. ${ref.cabStyle}');
        }
      }

      if (refDoors.isNotEmpty && (v['doors']?.toString() ?? '') == refDoors) {
        points += 2;
      }

      final vColor = (v['exteriorColor']?.toString() ?? '').trim();
      if (refColor.isNotEmpty && vColor.isNotEmpty) {
        if (NaturalLanguageVehicleParser.doesVehicleMatchColor(refColor, v)) {
          points += 3;
          matchingHighlights.add('$vColor Exterior');
        } else {
          keyDifferences.add('$vColor exterior');
        }
      }

      final vHighlights = (v['highlights'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList();
      final fullHay =
          '${vHighlights.join(' | ')} | ${v['engine'] ?? ''} | $vColor | ${v['interiorColor'] ?? ''} | ${v['fullCommentsSearchText'] ?? v['commentsSummary'] ?? ''}'
              .toLowerCase();

      int featHits = 0;
      for (final feat in ref.keyFeatures) {
        final words = feat
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
            .split(RegExp(r'\s+'))
            .where((w) => w.length >= 3)
            .toList();
        if (words.isNotEmpty && words.any((w) => fullHay.contains(w))) {
          featHits++;
          if (matchingHighlights.length < 6) {
            matchingHighlights.add(feat);
          }
        }
      }
      points += (featHits * 1).clamp(0, 6);

      if (matchingHighlights.length < 4) {
        for (final h in vHighlights.take(4)) {
          if (!matchingHighlights
              .any((mh) => mh.toLowerCase().contains(h.toLowerCase()))) {
            matchingHighlights.add(h);
          }
          if (matchingHighlights.length >= 5) break;
        }
      }

      final (int minBand, int maxBand) = switch (makeModelTier) {
        4 => (86, 99),
        3 => (70, 84),
        2 => (58, 77),
        1 => (46, 66),
        _ => (35, 52),
      };
      final similarityScore = points.clamp(minBand, maxBand);
      final priceLabel = effectivePrice != null
          ? '\$${effectivePrice.toStringAsFixed(0)}'
          : 'Call for Price';

      final whyEquivalent = isExactMakeAndModel
          ? 'In-stock $vCond $vTitle at $vLocation ($priceLabel) matches your ${ref.make} ${ref.model} make & model${vYear != null ? ' ($vYear)' : ''}${keyDifferences.isNotEmpty ? ' (${keyDifferences.take(2).join('; ')})' : ''}.'
          : 'Closest ${vBody.toLowerCase()} equivalent at $vLocation: $vCond $vTitle ($priceLabel) aligns on ${matchingHighlights.take(3).join(', ')}.';

      scored.add((
        makeModelTier: makeModelTier,
        yearDistance: yearDistance,
        priceDistance: priceDistance,
        rawPoints: points,
        match: EquivalentVehicleMatch(
          vin: v['vin']?.toString() ?? '',
          stockNumber: v['stockNumber']?.toString() ?? '',
          title: vTitle,
          year: vYear,
          make: vMake,
          model: vModel,
          trim: vTrim,
          condition: vCond,
          price: pr,
          msrp: msrp,
          location: vLocation,
          mileage: (v['mileage'] as num?)?.toInt() ?? 0,
          drivetrain: v['drivetrain']?.toString() ?? '',
          engine: v['engine']?.toString() ?? '',
          fuelType: v['fuelType']?.toString() ?? '',
          exteriorColor: vColor,
          interiorColor: v['interiorColor']?.toString() ?? '',
          photoUrl: v['photoUrl']?.toString() ?? '',
          listingUrl:
              v['listingUrl']?.toString() ?? 'https://www.prestonmotor.com',
          similarityScore: similarityScore,
          matchTier: matchTier,
          whyEquivalent: whyEquivalent,
          matchingHighlights: matchingHighlights.toSet().take(6).toList(),
          keyDifferences: keyDifferences.toSet().take(3).toList(),
        ),
      ));
    }

    // Strict Priority Sort: 1) Make & Model -> 2) Year Closeness -> 3) Price Closeness -> 4) Spec Points
    scored.sort((a, b) {
      final tierCmp = b.makeModelTier.compareTo(a.makeModelTier);
      if (tierCmp != 0) return tierCmp;

      if (refYear != null) {
        final yrCmp = a.yearDistance.compareTo(b.yearDistance);
        if (yrCmp != 0) return yrCmp;
      }

      if (refPrice != null) {
        final prCmp = a.priceDistance.compareTo(b.priceDistance);
        if (prCmp != 0) return prCmp;
      }

      final rawCmp = b.rawPoints.compareTo(a.rawPoints);
      if (rawCmp != 0) return rawCmp;

      final pa = a.match.price ?? a.match.msrp ?? double.maxFinite;
      final pb = b.match.price ?? b.match.msrp ?? double.maxFinite;
      return pa.compareTo(pb);
    });

    // Calibrate display similarityScore monotonically down the strictly ranked list
    final calibrated = <EquivalentVehicleMatch>[];
    int ceiling = 99;
    for (final entry in scored) {
      final minFloor = switch (entry.makeModelTier) {
        4 => 86,
        3 => 70,
        2 => 58,
        1 => 46,
        _ => 35,
      };
      final adjusted = entry.match.similarityScore > ceiling
          ? ceiling
          : entry.match.similarityScore;
      final finalScore = adjusted < minFloor ? minFloor : adjusted;
      ceiling = finalScore;
      if (finalScore == entry.match.similarityScore) {
        calibrated.add(entry.match);
      } else {
        calibrated.add(
          EquivalentVehicleMatch(
            vin: entry.match.vin,
            stockNumber: entry.match.stockNumber,
            title: entry.match.title,
            year: entry.match.year,
            make: entry.match.make,
            model: entry.match.model,
            trim: entry.match.trim,
            condition: entry.match.condition,
            price: entry.match.price,
            msrp: entry.match.msrp,
            location: entry.match.location,
            mileage: entry.match.mileage,
            drivetrain: entry.match.drivetrain,
            engine: entry.match.engine,
            fuelType: entry.match.fuelType,
            exteriorColor: entry.match.exteriorColor,
            interiorColor: entry.match.interiorColor,
            photoUrl: entry.match.photoUrl,
            listingUrl: entry.match.listingUrl,
            similarityScore: finalScore,
            matchTier: entry.match.matchTier,
            whyEquivalent: entry.match.whyEquivalent,
            matchingHighlights: entry.match.matchingHighlights,
            keyDifferences: entry.match.keyDifferences,
          ),
        );
      }
    }

    return calibrated;
  }

  /// Full on-device pipeline: extracts specs from [document] (PDF FlateDecode/ToUnicode CMap,
  /// ISO-3779 VIN decode, and Gemini), evaluates [entireCatalog] across all Preston stores,
  /// and ranks the closest equivalents prioritizing Make & Model -> Year -> Price.
  static Future<DocumentEquivalentSearchResult> findClosestEquivalents({
    required PickedDocumentFile document,
    required List<Map<String, dynamic>> entireCatalog,
    String geminiApiKey = '',
    String geminiModel = 'gemini-2.5-flash',
    String extraNotes = '',
  }) async {
    if (mockSearchHandler != null) {
      return mockSearchHandler!(document: document, extraNotes: extraNotes);
    }

    final cleanB64 = document.base64Data
        .replaceFirst(RegExp(r'^data:[^;]+;base64,'), '')
        .replaceAll(RegExp(r'\s+'), '');
    final resolvedMime = inferMimeType(document.fileName, document.mimeType);
    Uint8List bytes = Uint8List(0);
    try {
      if (cleanB64.isNotEmpty) {
        bytes = base64Decode(cleanB64);
      }
    } catch (_) {}

    final readableText =
        extractReadableTextFromBytes(bytes, document.fileName, resolvedMime);
    final detectedVin =
        extractFirstValidVinFromText('$readableText $extraNotes');
    final vinDecoded =
        detectedVin.isNotEmpty ? await _decodeVinHint(detectedVin) : null;

    final fallback = buildFallbackProfile(
      fileName: document.fileName,
      readableText: readableText,
      vinDecoded: vinDecoded,
      extraNotes: extraNotes,
    );

    final cleanKey = geminiApiKey.trim();
    final cleanModel =
        geminiModel.trim().isNotEmpty ? geminiModel.trim() : 'gemini-2.5-flash';

    String docSummary = fallback.documentSummary;
    String extractedGuestName = fallback.extractedGuestName;
    DocumentExtractedVehicleProfile refProfile = fallback.profile;

    if (cleanKey.isNotEmpty) {
      final endpoint = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/${Uri.encodeComponent(cleanModel)}:generateContent?key=${Uri.encodeComponent(cleanKey)}',
      );

      final userParts = <Map<String, dynamic>>[];
      if (cleanB64.isNotEmpty && _geminiInlineMimeTypes.contains(resolvedMime)) {
        userParts.add({
          'inlineData': {
            'mimeType': resolvedMime,
            'data': cleanB64,
          },
        });
      }
      userParts.add({
        'text':
            'Inspect this uploaded guest/vehicle document ("${document.fileName}") and extract the exact vehicle Make, Model, Year, Total MSRP / Target Price, Trim, Drivetrain, Color, and key equipment, plus 3 to 6 closest equivalent Preston Automotive Group models (Ford, Lincoln, Hyundai, Mazda, Nissan, Chevrolet, GMC, Jeep, Ram, Toyota, Honda) in case an identical vehicle is not in stock.\n'
            'IMPORTANT: For targetPrice on a Window Sticker, extract TOTAL MSRP (not fuel cost estimates or option subtotals).\n\nContext:\n${jsonEncode({
                  'uploadedFileName': document.fileName,
                  'decodedVinFromDocumentIfFound': vinDecoded,
                  if (readableText.isNotEmpty)
                    'extractedReadableTextPreview': readableText.length > 10000
                        ? readableText.substring(0, 10000)
                        : readableText,
                  if (extraNotes.trim().isNotEmpty)
                    'salespersonExtraNotes': extraNotes.trim(),
                })}',
      });

      try {
        final res1 = await http
            .post(
              endpoint,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'systemInstruction': {
                  'parts': [
                    {
                      'text':
                          'You are the Preston Automotive Group Gemini Document & Window-Sticker Analyst. Accurately extract Make, Model, Year, Total MSRP / Price, Trim, and suggest 3-6 closest equivalent Preston models.'
                    }
                  ],
                },
                'contents': [
                  {'role': 'user', 'parts': userParts}
                ],
                'generationConfig': {
                  'temperature': 0.1,
                  'responseMimeType': 'application/json',
                  'responseSchema': {
                    'type': 'OBJECT',
                    'properties': {
                      'documentSummary': {'type': 'STRING'},
                      'extractedGuestName': {'type': 'STRING'},
                      'condition': {'type': 'STRING'},
                      'year': {'type': 'INTEGER', 'nullable': true},
                      'make': {'type': 'STRING'},
                      'model': {'type': 'STRING'},
                      'trim': {'type': 'STRING'},
                      'bodyCategory': {'type': 'STRING'},
                      'doors': {'type': 'STRING'},
                      'cabStyle': {'type': 'STRING'},
                      'bedLength': {'type': 'STRING'},
                      'drivetrain': {'type': 'STRING'},
                      'powertrain': {'type': 'STRING'},
                      'engineSpec': {'type': 'STRING'},
                      'targetPrice': {'type': 'NUMBER', 'nullable': true},
                      'maxMileage': {'type': 'INTEGER', 'nullable': true},
                      'exteriorColor': {'type': 'STRING'},
                      'interiorColor': {'type': 'STRING'},
                      'keyFeatures': {
                        'type': 'ARRAY',
                        'items': {'type': 'STRING'}
                      },
                      'equivalentPrestonModels': {
                        'type': 'ARRAY',
                        'items': {
                          'type': 'OBJECT',
                          'properties': {
                            'make': {'type': 'STRING'},
                            'model': {'type': 'STRING'},
                          },
                          'required': ['make', 'model'],
                        },
                      },
                    },
                    'required': [
                      'documentSummary',
                      'condition',
                      'make',
                      'model',
                      'trim',
                      'bodyCategory',
                      'drivetrain',
                      'powertrain',
                      'keyFeatures',
                      'equivalentPrestonModels',
                    ],
                  },
                },
              }),
            )
            .timeout(const Duration(seconds: 30));

        if (res1.statusCode == 200) {
          final d1 = jsonDecode(res1.body) as Map<String, dynamic>;
          final raw1 = (((d1['candidates'] as List?)?.firstOrNull
                          as Map?)?['content']?['parts'] as List?)
                      ?.firstOrNull?['text']
                      ?.toString() ??
                  '{}';
          final parsed = jsonDecode(raw1) as Map<String, dynamic>;
          final parsedYr = (parsed['year'] as num?)?.toInt();
          final yr = (vinDecoded?['year'] as num?)?.toInt() ??
              ((parsedYr != null && parsedYr >= 1990 && parsedYr <= 2032)
                  ? parsedYr
                  : refProfile.year);
          final parsedCond = (parsed['condition']?.toString() ?? '').trim();
          final parsedDt =
              (parsed['drivetrain']?.toString() ?? '').trim().toUpperCase();
          final mergedEquiv = <Map<String, String>>[
            ...((parsed['equivalentPrestonModels'] as List<dynamic>? ?? const [])
                .whereType<Map>()
                .map(
                  (m) => {
                    'make': (m['make']?.toString() ?? '').trim(),
                    'model': (m['model']?.toString() ?? '').trim(),
                  },
                )
                .where((m) => m['make']!.isNotEmpty && m['model']!.isNotEmpty)),
            ...refProfile.equivalentPrestonModels,
          ];

          final resolvedMake = _pickNonEmpty(
            vinDecoded?['make'],
            _pickNonEmpty(parsed['make'], refProfile.make),
          );
          final resolvedModel = _pickNonEmpty(
            parsed['model'],
            refProfile.model,
          );
          final resolvedTrim = _pickNonEmpty(
            parsed['trim'],
            refProfile.trim,
          );
          final parsedPrice = (parsed['targetPrice'] as num?)?.toDouble();
          final hasExplicitTotalMsrp = RegExp(
                r'TOTAL\s+MSRP',
                caseSensitive: false,
              ).hasMatch(readableText) &&
              refProfile.targetPrice != null &&
              refProfile.targetPrice! >= 10000;
          // Guard against EPA $2,000 / $8,000 fuel cost or base-price-only extraction when TOTAL MSRP is present
          final resolvedPrice = hasExplicitTotalMsrp
              ? refProfile.targetPrice
              : ((parsedPrice != null && parsedPrice >= 10000)
                  ? parsedPrice
                  : refProfile.targetPrice);

          docSummary = _pickNonEmpty(parsed['documentSummary'], docSummary);
          extractedGuestName =
              (parsed['extractedGuestName']?.toString() ?? '').trim();
          refProfile = DocumentExtractedVehicleProfile(
            condition: const ['New', 'Pre-Owned', 'CPO', 'Any']
                    .contains(parsedCond)
                ? parsedCond
                : refProfile.condition,
            year: yr,
            minYear: yr != null ? yr - 2 : refProfile.minYear,
            maxYear: yr != null ? yr + 1 : refProfile.maxYear,
            make: resolvedMake,
            model: resolvedModel,
            trim: resolvedTrim,
            bodyCategory: _pickNonEmpty(
              parsed['bodyCategory'],
              classifyBodyCategory('$resolvedMake $resolvedModel $resolvedTrim'),
            ),
            doors: _pickNonEmpty(parsed['doors'], refProfile.doors)
                .replaceAll(RegExp(r'[^0-9]'), ''),
            cabStyle: _pickNonEmpty(parsed['cabStyle'], refProfile.cabStyle),
            bedLength: _pickNonEmpty(parsed['bedLength'], refProfile.bedLength)
                .replaceAll(RegExp(r'[^0-9.]'), '')
                .trim(),
            drivetrain: const ['4WD', 'AWD', 'FWD', 'RWD', 'ANY']
                    .contains(parsedDt)
                ? (parsedDt == 'ANY' ? 'Any' : parsedDt)
                : refProfile.drivetrain,
            powertrain:
                _pickNonEmpty(parsed['powertrain'], refProfile.powertrain),
            engineSpec:
                _pickNonEmpty(parsed['engineSpec'], refProfile.engineSpec),
            targetPrice: resolvedPrice,
            maxMileage: refProfile.maxMileage,
            exteriorColor: _pickNonEmpty(
              parsed['exteriorColor'],
              refProfile.exteriorColor,
            ),
            interiorColor: (parsed['interiorColor']?.toString() ?? '').trim(),
            keyFeatures: <String>{
              ...((parsed['keyFeatures'] as List<dynamic>? ?? const [])
                  .map((e) => e.toString().trim())
                  .where((s) => s.isNotEmpty)),
              ...refProfile.keyFeatures,
            }.take(10).toList(),
            equivalentPrestonModels: mergedEquiv.take(8).toList(),
          );
        }
      } catch (_) {}
    }

    final rankedAll = scoreInventoryEquivalence(refProfile, entireCatalog);
    final topShortlist = rankedAll.take(32).toList();
    List<EquivalentVehicleMatch> finalEquivalents = rankedAll.take(15).toList();
    String overallSummary = docSummary;
    String agentMode =
        cleanKey.isNotEmpty ? 'gemini ($cleanModel)' : 'smart-equivalence-engine';

    if (cleanKey.isNotEmpty && topShortlist.isNotEmpty) {
      final endpoint = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/${Uri.encodeComponent(cleanModel)}:generateContent?key=${Uri.encodeComponent(cleanKey)}',
      );
      try {
        final res2 = await http
            .post(
              endpoint,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'systemInstruction': {
                  'parts': [
                    {
                      'text':
                          'You are the Preston Automotive Group Gemini Equivalent-Vehicle Matchmaker. '
                          'Select and annotate the 10 to 15 CLOSEST EQUIVALENT vehicles on prestonmotor.com to the guest\'s uploaded document. '
                          'STRICT RANKING PRIORITY: 1) Make & Model FIRST (every in-stock vehicle matching the document\'s Make & Model MUST be included and ranked at the top), '
                          '2) Closest Model Year SECOND, 3) Closest Price THIRD, followed by trim, drivetrain, and features.'
                    }
                  ],
                },
                'contents': [
                  {
                    'role': 'user',
                    'parts': [
                      {
                        'text': jsonEncode({
                          'documentSummary': docSummary,
                          'targetReferenceVehicle': refProfile.toJson(),
                          'totalPrestonInventoryScanned': entireCatalog.length,
                          'shortlistedCandidatesInPriorityOrder': topShortlist
                              .map(
                                (m) => {
                                  'vin': m.vin,
                                  'title': m.title,
                                  'year': m.year,
                                  'make': m.make,
                                  'model': m.model,
                                  'trim': m.trim,
                                  'condition': m.condition,
                                  'price': m.price,
                                  'msrp': m.msrp,
                                  'location': m.location,
                                  'mileage': m.mileage,
                                  'drivetrain': m.drivetrain,
                                  'engine': m.engine,
                                  'fuelType': m.fuelType,
                                  'exteriorColor': m.exteriorColor,
                                  'baselineScore': m.similarityScore,
                                },
                              )
                              .toList(),
                        }),
                      }
                    ],
                  }
                ],
                'generationConfig': {
                  'temperature': 0.1,
                  'responseMimeType': 'application/json',
                  'responseSchema': {
                    'type': 'OBJECT',
                    'properties': {
                      'overallSummary': {'type': 'STRING'},
                      'equivalents': {
                        'type': 'ARRAY',
                        'items': {
                          'type': 'OBJECT',
                          'properties': {
                            'vin': {'type': 'STRING'},
                            'similarityScore': {'type': 'INTEGER'},
                            'matchTier': {'type': 'STRING'},
                            'whyEquivalent': {'type': 'STRING'},
                            'matchingHighlights': {
                              'type': 'ARRAY',
                              'items': {'type': 'STRING'}
                            },
                            'keyDifferences': {
                              'type': 'ARRAY',
                              'items': {'type': 'STRING'}
                            },
                          },
                          'required': [
                            'vin',
                            'similarityScore',
                            'matchTier',
                            'whyEquivalent',
                            'matchingHighlights',
                            'keyDifferences',
                          ],
                        },
                      },
                    },
                    'required': ['overallSummary', 'equivalents'],
                  },
                },
              }),
            )
            .timeout(const Duration(seconds: 30));

        if (res2.statusCode == 200) {
          final d2 = jsonDecode(res2.body) as Map<String, dynamic>;
          final raw2 = (((d2['candidates'] as List?)?.firstOrNull
                          as Map?)?['content']?['parts'] as List?)
                      ?.firstOrNull?['text']
                      ?.toString() ??
                  '{}';
          final parsed2 = jsonDecode(raw2) as Map<String, dynamic>;
          final geminiAnnotationsByVin = <String, Map<String, dynamic>>{};
          for (final rawEq
              in (parsed2['equivalents'] as List<dynamic>? ?? const [])) {
            if (rawEq is! Map) continue;
            final vinKey = (rawEq['vin']?.toString() ?? '').trim();
            if (vinKey.isNotEmpty) {
              geminiAnnotationsByVin[vinKey] =
                  Map<String, dynamic>.from(rawEq);
            }
          }

          // Preserve strict deterministic Make & Model -> Year -> Price priority order
          // from topShortlist (top 15) while enriching each card with Gemini's explanations!
          if (geminiAnnotationsByVin.isNotEmpty) {
            finalEquivalents = rankedAll.take(15).map((base) {
              final ann = geminiAnnotationsByVin[base.vin];
              if (ann == null) return base;
              return EquivalentVehicleMatch(
                vin: base.vin,
                stockNumber: base.stockNumber,
                title: base.title,
                year: base.year,
                make: base.make,
                model: base.model,
                trim: base.trim,
                condition: base.condition,
                price: base.price,
                msrp: base.msrp,
                location: base.location,
                mileage: base.mileage,
                drivetrain: base.drivetrain,
                engine: base.engine,
                fuelType: base.fuelType,
                exteriorColor: base.exteriorColor,
                interiorColor: base.interiorColor,
                photoUrl: base.photoUrl,
                listingUrl: base.listingUrl,
                similarityScore: base.similarityScore,
                matchTier: _pickNonEmpty(ann['matchTier'], base.matchTier),
                whyEquivalent:
                    _pickNonEmpty(ann['whyEquivalent'], base.whyEquivalent),
                matchingHighlights: <String>{
                  ...((ann['matchingHighlights'] as List<dynamic>? ?? const [])
                      .map((e) => e.toString())
                      .where((s) => s.isNotEmpty)),
                  ...base.matchingHighlights,
                }.take(6).toList(),
                keyDifferences: <String>{
                  ...((ann['keyDifferences'] as List<dynamic>? ?? const [])
                      .map((e) => e.toString())
                      .where((s) => s.isNotEmpty)),
                  ...base.keyDifferences,
                }.take(3).toList(),
              );
            }).toList();
            final s = (parsed2['overallSummary']?.toString() ?? '').trim();
            if (s.isNotEmpty) overallSummary = s;
          }
        }
      } catch (_) {
        agentMode = 'gemini-fallback ($cleanModel)';
      }
    } else {
      final locCount = finalEquivalents.map((e) => e.location).toSet().length;
      overallSummary =
          '$docSummary Scanned all ${entireCatalog.length} live prestonmotor.com vehicles and ranked the ${finalEquivalents.length} closest equivalent vehicle(s) across $locCount Preston dealership location(s) (prioritizing Make & Model, Year, and Price).';
    }

    return DocumentEquivalentSearchResult(
      fileName: document.fileName,
      mimeType: resolvedMime,
      analyzedAt: DateTime.now().toUtc().toIso8601String(),
      agentMode: agentMode,
      totalInventoryScanned: entireCatalog.length,
      documentSummary: docSummary,
      overallSummary: overallSummary,
      extractedGuestName: extractedGuestName,
      referenceVehicle: refProfile,
      equivalents: finalEquivalents,
    );
  }
}
