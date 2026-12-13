import 'dart:convert';
import 'dart:math' as math;

/// Segment produced by splitting an assistant reply around visual card fences.
sealed class RichReplySegment {
  const RichReplySegment();
}

class MarkdownReplySegment extends RichReplySegment {
  const MarkdownReplySegment(this.text);
  final String text;
}

class VisualCardSegment extends RichReplySegment {
  const VisualCardSegment({
    required this.fenceLang,
    required this.rawBody,
    this.spec,
    this.isIncomplete = false,
  });

  final String fenceLang;
  final String rawBody;
  final Map<String, Object?>? spec;
  final bool isIncomplete;
}

final _kVisualFenceStartRe = RegExp(
  r'^[ \t]*(`{3,4})(agy-card|chart|interactive|dsh-ui)[ \t]*$',
  caseSensitive: false,
);

/// Fast check so replies without visual cards pay zero parsing overhead.
bool containsVisualCardFence(String text) {
  final lower = text.toLowerCase();
  return lower.contains('```agy-card') ||
      lower.contains('```chart') ||
      lower.contains('```interactive') ||
      lower.contains('```dsh-ui') ||
      lower.contains('````agy-card') ||
      lower.contains('````chart') ||
      lower.contains('````interactive') ||
      lower.contains('````dsh-ui');
}

/// Splits [markdown] into interleaved markdown prose and interactive visual
/// card blocks. Handles unclosed streaming blocks cleanly.
List<RichReplySegment> parseRichReplySegments(String markdown) {
  if (!containsVisualCardFence(markdown)) {
    return [MarkdownReplySegment(markdown)];
  }
  final lines = markdown.split('\n');
  final segments = <RichReplySegment>[];
  final mdBuf = StringBuffer();

  void flushMd() {
    final text = mdBuf.toString();
    mdBuf.clear();
    if (text.trim().isNotEmpty) {
      segments.add(MarkdownReplySegment(text));
    }
  }

  var i = 0;
  while (i < lines.length) {
    final match = _kVisualFenceStartRe.firstMatch(lines[i]);
    if (match == null) {
      if (mdBuf.isNotEmpty) mdBuf.writeln();
      mdBuf.write(lines[i]);
      i++;
      continue;
    }

    flushMd();
    final fenceTicks = match.group(1)!;
    final lang = match.group(2)!.toLowerCase();
    final bodyBuf = StringBuffer();
    var closed = false;
    i++;
    while (i < lines.length) {
      final trimmed = lines[i].trim();
      if (trimmed == fenceTicks ||
          (trimmed.startsWith(fenceTicks) &&
              trimmed.replaceAll('`', '').trim().isEmpty)) {
        closed = true;
        i++;
        break;
      }
      if (bodyBuf.isNotEmpty) bodyBuf.writeln();
      bodyBuf.write(lines[i]);
      i++;
    }

    final rawBody = bodyBuf.toString().trim();
    if (!closed) {
      segments.add(
        VisualCardSegment(
          fenceLang: lang,
          rawBody: rawBody,
          spec: _tryDecodeCardSpec(rawBody, lang),
          isIncomplete: true,
        ),
      );
      continue;
    }

    final decoded = _tryDecodeCardSpec(rawBody, lang);
    if (decoded != null) {
      segments.add(
        VisualCardSegment(
          fenceLang: lang,
          rawBody: rawBody,
          spec: decoded,
        ),
      );
    } else {
      // Fall back to regular markdown fenced code block when JSON is invalid.
      if (mdBuf.isNotEmpty) mdBuf.writeln();
      mdBuf.writeln('$fenceTicks$lang');
      mdBuf.writeln(rawBody);
      mdBuf.write(fenceTicks);
    }
  }

  flushMd();
  return segments.isEmpty ? [MarkdownReplySegment(markdown)] : segments;
}

Map<String, Object?>? _tryDecodeCardSpec(String raw, String lang) {
  if (raw.isEmpty) return null;
  try {
    final parsed = jsonDecode(raw);
    if (parsed is! Map) return null;
    final map = <String, Object?>{};
    for (final entry in parsed.entries) {
      map['${entry.key}'] = entry.value;
    }
    if (map['type'] == null) {
      if (lang == 'chart' || map['chartType'] != null || map['series'] != null) {
        map['type'] = 'chart';
      } else if (map['inputs'] != null && map['outputs'] != null) {
        map['type'] = 'calculator';
      } else if (map['questions'] != null) {
        map['type'] = 'quiz';
      } else if (map['fields'] != null) {
        map['type'] = 'form';
      } else if (map['seconds'] != null || map['minutes'] != null) {
        map['type'] = 'timer';
      } else if (map['items'] != null) {
        map['type'] = 'checklist';
      } else if (map['html'] != null) {
        map['type'] = 'html_app';
      }
    }
    return map;
  } catch (_) {
    return null;
  }
}

/// Safe recursive-descent arithmetic expression evaluator for interactive
/// calculator cards (supports `+`, `-`, `*`, `/`, `^`, parentheses, numeric
/// constants, variables, and `min`/`max`/`sqrt`/`abs`/`round`/`pow`/`log`/`exp`).
double evaluateSafeFormula(String expression, Map<String, double> vars) {
  final parser = _FormulaParser(expression, vars);
  final value = parser.parseExpression();
  if (!value.isFinite) return 0;
  return value;
}

class _FormulaParser {
  _FormulaParser(this.src, this.vars);
  final String src;
  final Map<String, double> vars;
  int pos = 0;

  void _skipWs() {
    while (pos < src.length && src[pos].trim().isEmpty) {
      pos++;
    }
  }

  double parseExpression() {
    var left = _parseTerm();
    while (true) {
      _skipWs();
      if (pos >= src.length) break;
      final ch = src[pos];
      if (ch == '+') {
        pos++;
        left += _parseTerm();
      } else if (ch == '-') {
        pos++;
        left -= _parseTerm();
      } else {
        break;
      }
    }
    return left;
  }

  double _parseTerm() {
    var left = _parsePower();
    while (true) {
      _skipWs();
      if (pos >= src.length) break;
      final ch = src[pos];
      if (ch == '*') {
        pos++;
        left *= _parsePower();
      } else if (ch == '/') {
        pos++;
        final rhs = _parsePower();
        left = rhs == 0 ? 0 : left / rhs;
      } else {
        break;
      }
    }
    return left;
  }

  double _parsePower() {
    var base = _parseUnary();
    _skipWs();
    if (pos < src.length && src[pos] == '^') {
      pos++;
      final exp = _parsePower();
      base = math.pow(base, exp).toDouble();
    }
    return base;
  }

  double _parseUnary() {
    _skipWs();
    if (pos < src.length && src[pos] == '+') {
      pos++;
      return _parseUnary();
    }
    if (pos < src.length && src[pos] == '-') {
      pos++;
      return -_parseUnary();
    }
    return _parsePrimary();
  }

  double _parsePrimary() {
    _skipWs();
    if (pos >= src.length) return 0;
    if (src[pos] == '(') {
      pos++;
      final val = parseExpression();
      _skipWs();
      if (pos < src.length && src[pos] == ')') pos++;
      return val;
    }

    // Number literal
    final start = pos;
    if (_isDigit(src[pos]) || src[pos] == '.') {
      while (pos < src.length && (_isDigit(src[pos]) || src[pos] == '.')) {
        pos++;
      }
      return double.tryParse(src.substring(start, pos)) ?? 0;
    }

    // Identifier or function call
    if (_isIdentStart(src[pos])) {
      while (pos < src.length && _isIdentPart(src[pos])) {
        pos++;
      }
      final name = src.substring(start, pos);
      _skipWs();
      if (pos < src.length && src[pos] == '(') {
        pos++;
        final args = <double>[];
        _skipWs();
        if (pos < src.length && src[pos] != ')') {
          while (true) {
            args.add(parseExpression());
            _skipWs();
            if (pos < src.length && src[pos] == ',') {
              pos++;
              continue;
            }
            break;
          }
        }
        if (pos < src.length && src[pos] == ')') pos++;
        return _evalFunc(name.toLowerCase(), args);
      }
      if (name.toLowerCase() == 'pi') return math.pi;
      if (name.toLowerCase() == 'e') return math.e;
      return vars[name] ?? 0;
    }

    pos++;
    return 0;
  }

  double _evalFunc(String fn, List<double> args) {
    double arg(int i) => i < args.length ? args[i] : 0;
    return switch (fn) {
      'sqrt' => arg(0) < 0 ? 0 : math.sqrt(arg(0)),
      'abs' => arg(0).abs(),
      'round' => args.length >= 2
          ? (() {
              final scale = math.pow(10, arg(1).clamp(0, 8).round()).toDouble();
              return (arg(0) * scale).roundToDouble() / scale;
            })()
          : arg(0).roundToDouble(),
      'floor' => arg(0).floorToDouble(),
      'ceil' => arg(0).ceilToDouble(),
      'min' => args.isEmpty ? 0 : args.reduce(math.min),
      'max' => args.isEmpty ? 0 : args.reduce(math.max),
      'pow' => math.pow(arg(0), arg(1)).toDouble(),
      'log' || 'ln' => arg(0) <= 0 ? 0 : math.log(arg(0)),
      'exp' => math.exp(arg(0)),
      'sin' => math.sin(arg(0)),
      'cos' => math.cos(arg(0)),
      _ => 0,
    };
  }

  static bool _isDigit(String ch) {
    final c = ch.codeUnitAt(0);
    return c >= 48 && c <= 57;
  }

  static bool _isIdentStart(String ch) {
    final c = ch.codeUnitAt(0);
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;
  }

  static bool _isIdentPart(String ch) => _isIdentStart(ch) || _isDigit(ch);
}
