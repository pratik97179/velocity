import 'dart:math' as math;
import 'dart:typed_data';

/// Current value of every variable, stored by [variableIndex].
typedef Values = Float64List;

typedef Evaluator = double Function(Values values);

/// The value of an equation at every height above one point.
typedef HeightEvaluator = double Function(double z);

const String theta = 'θ';

Values newValues() => Float64List(27);

/// Letters a to z use slots 0 to 25, and θ uses slot 26.
int variableIndex(String name) =>
    name == theta ? 26 : name.codeUnitAt(0) - 'a'.codeUnitAt(0);

/// Decides how an equation is drawn.
enum EquationKind {
  /// y = f(x), traced along x.
  yOfX,

  /// x = f(y), traced along y.
  xOfY,

  /// r = f(θ), traced along the angle.
  rOfTheta,

  /// Any other relation between x and y, drawn where [Equation.evaluate] is 0.
  implicit,

  /// z = f(x, y), a surface with one height at each point.
  surface,

  /// Any other relation that involves z, drawn where [Equation.evaluate] is 0.
  solid;

  /// True when the equation describes a shape in space rather than a curve.
  bool get usesHeight => this == surface || this == solid;
}

class EquationException implements Exception {
  const EquationException(this.message, {this.isIncomplete = false});

  final String message;

  /// True when typing more could still make the equation valid.
  final bool isIncomplete;

  @override
  String toString() => message;
}

class Equation {
  const Equation._(
    this.source,
    this.kind,
    this.evaluate,
    this.alongZ,
    this.parameters,
  );

  /// Works out what kind of graph [source] describes.
  ///
  /// Throws an [EquationException] if it is not a drawable equation.
  factory Equation.parse(String source) {
    if (_endsInPartialName(source)) {
      throw const EquationException(
        'The function name is not finished',
        isIncomplete: true,
      );
    }
    final sides = [for (final side in source.split('=')) _Parser(side).parse()];
    if (sides.length > 2) {
      throw const EquationException('Use only one = sign');
    }
    if (sides.length == 1) {
      return Equation._parseExpression(source, sides.single);
    }

    final [left, right] = sides;
    for (final (kind, name, allowed) in const [
      (EquationKind.yOfX, 'y', {'x'}),
      (EquationKind.xOfY, 'x', {'y'}),
      (EquationKind.rOfTheta, 'r', {theta}),
      (EquationKind.surface, 'z', {'x', 'y', 'r', theta}),
    ]) {
      final others = _coordinates.difference(allowed);
      if (left.name == name && !right.usesAny(others)) {
        return Equation._of(source, kind, right);
      }
      if (right.name == name && !left.usesAny(others)) {
        return Equation._of(source, kind, left);
      }
    }

    final difference = _Parser._combine(left, right, (a, b) => a - b);
    if (!difference.usesAny(_coordinates)) {
      throw const EquationException(
        'Use x, y, z, r or θ in the equation',
        isIncomplete: true,
      );
    }
    return Equation._of(
      source,
      difference.usesAny(const {'z'})
          ? EquationKind.solid
          : EquationKind.implicit,
      difference,
    );
  }

  /// True for text such as y = sqr, which would otherwise be read as s, q and r
  /// multiplied until the t is typed. Two letters are more likely variables.
  static bool _endsInPartialName(String source) {
    final text = source.toLowerCase();
    return _longNames.any((name) {
      for (var typed = 3; typed < name.length; typed++) {
        final start = name.substring(0, typed);
        if (text.endsWith(start) && !_longNames.contains(start)) return true;
      }
      return false;
    });
  }

  /// An expression without = is the height, or whichever side is missing.
  factory Equation._parseExpression(String source, _Expression expression) {
    final used = expression.variables.intersection(_coordinates);
    final isUnfinished =
        used.contains('z') ||
        // More likely the start of y = or r = than a complete expression.
        (expression.name != null && expression.name != 'x');
    if (isUnfinished) {
      throw const EquationException(
        'Add an = sign, like y = x',
        isIncomplete: true,
      );
    }
    final kind = switch (used.toList()) {
      [] || ['x'] => EquationKind.yOfX,
      ['y'] => EquationKind.xOfY,
      [theta] => EquationKind.rOfTheta,
      _ => EquationKind.surface,
    };
    return Equation._of(source, kind, expression);
  }

  factory Equation._of(
    String source,
    EquationKind kind,
    _Expression expression,
  ) {
    final evaluate = expression.evaluate;
    final isTraced =
        kind == EquationKind.yOfX ||
        kind == EquationKind.xOfY ||
        kind == EquationKind.rOfTheta;
    final needsPolar = !isTraced && expression.usesAny(const {'r', theta});
    return Equation._(
      source,
      kind,
      needsPolar ? _withPolar(evaluate) : evaluate,
      needsPolar ? _withPolar(expression.alongZ) : expression.alongZ,
      _parametersOf(expression.variables),
    );
  }

  /// Fills in r and θ from x and y.
  static T Function(Values) _withPolar<T>(T Function(Values) evaluate) {
    final x = variableIndex('x');
    final y = variableIndex('y');
    final r = variableIndex('r');
    final angle = variableIndex(theta);
    return (values) {
      values[r] = math.sqrt(values[x] * values[x] + values[y] * values[y]);
      values[angle] = math.atan2(values[y], values[x]);
      return evaluate(values);
    };
  }

  /// Letters with a fixed meaning. All others get a slider.
  static const Set<String> _coordinates = {'x', 'y', 'z', 'r', theta};

  static List<String> _parametersOf(Set<String> variables) =>
      variables.difference(_coordinates).toList()..sort();

  /// The text this was read from.
  final String source;

  final EquationKind kind;

  /// The value of f, or left side minus right side for an implicit equation.
  final Evaluator evaluate;

  /// Like [evaluate], for many heights above the same point. Everything that
  /// does not depend on z is worked out only once.
  final HeightEvaluator Function(Values values) alongZ;

  /// Letters that need a value from the user, such as a in y = ax.
  final List<String> parameters;
}

class _Expression {
  const _Expression(this.evaluate, this.variables, {this.name, this._alongZ});

  final Evaluator evaluate;

  /// Set when the value depends on z.
  final HeightEvaluator Function(Values values)? _alongZ;

  HeightEvaluator alongZ(Values values) {
    final alongZ = _alongZ;
    if (alongZ != null) return alongZ(values);
    final value = evaluate(values);
    return (_) => value;
  }

  final Set<String> variables;

  /// Set when the expression is a single variable and nothing else.
  final String? name;

  bool usesAny(Set<String> names) => variables.any(names.contains);
}

final Map<String, double Function(double)> _functions = {
  'sin': math.sin,
  'cos': math.cos,
  'tan': math.tan,
  'sec': (v) => 1 / math.cos(v),
  'csc': (v) => 1 / math.sin(v),
  'cot': (v) => 1 / math.tan(v),
  'asin': math.asin,
  'acos': math.acos,
  'atan': math.atan,
  'arcsin': math.asin,
  'arccos': math.acos,
  'arctan': math.atan,
  'sinh': (v) => (math.exp(v) - math.exp(-v)) / 2,
  'cosh': (v) => (math.exp(v) + math.exp(-v)) / 2,
  // Written this way so large inputs reach 1 instead of overflowing.
  'tanh': (v) => v.sign * (1 - 2 / (math.exp(2 * v.abs()) + 1)),
  'sqrt': math.sqrt,
  'exp': math.exp,
  'ln': math.log,
  'log': (v) => math.log(v) / math.ln10,
  'abs': (v) => v.abs(),
  'floor': (v) => v.isFinite ? v.floorToDouble() : v,
  'ceil': (v) => v.isFinite ? v.ceilToDouble() : v,
};

/// pow(a, b) is another way to write a^b, and the only function of two values.
const String _pow = 'pow';

double _raise(double base, double exponent) =>
    math.pow(base, exponent).toDouble();

const Map<String, double> _constants = {'pi': math.pi, 'e': math.e};

/// Names longer than one letter, longest first so that sinh wins over sin.
final List<String> _longNames = [..._functions.keys, _pow, 'pi', 'theta']
  ..sort((a, b) => b.length.compareTo(a.length));

enum _TokenType { number, name, symbol, end }

typedef _Token = ({_TokenType type, String text});

/// Also matches a final point on its own, as the start of a number like .5
final RegExp _number = RegExp(r'\d+\.?\d*|\.\d+|\.$');
final RegExp _letter = RegExp('[a-z]');

List<_Token> _tokenize(String source) {
  final text = source
      .toLowerCase()
      .replaceAll('π', 'pi')
      .replaceAll('−', '-')
      .replaceAll(RegExp('[×·]'), '*')
      .replaceAll('÷', '/');
  final tokens = <_Token>[];
  var i = 0;
  while (i < text.length) {
    final char = text[i];
    final number = _number.matchAsPrefix(text, i)?.group(0);
    if (char.trim().isEmpty) {
      i++;
    } else if (number != null) {
      tokens.add((type: _TokenType.number, text: number));
      i += number.length;
    } else if (char == theta || _letter.hasMatch(char)) {
      final name = _longNames.firstWhere(
        (name) => text.startsWith(name, i),
        orElse: () => char,
      );
      tokens.add((type: _TokenType.name, text: name == 'theta' ? theta : name));
      i += name.length;
    } else if ('+-*/^(),'.contains(char)) {
      tokens.add((type: _TokenType.symbol, text: char));
      i++;
    } else {
      throw EquationException("Can't read \"$char\"");
    }
  }
  return tokens..add((type: _TokenType.end, text: ''));
}

/// Recursive descent parser. Each method handles one level of precedence,
/// from sums (loosest) down to single values (tightest).
class _Parser {
  _Parser(String source) : _tokens = _tokenize(source);

  final List<_Token> _tokens;
  int _position = 0;

  _Token get _next => _tokens[_position];

  bool _nextIs(String symbol) =>
      _next.type == _TokenType.symbol && _next.text == symbol;

  bool _take(String symbol) {
    if (!_nextIs(symbol)) return false;
    _position++;
    return true;
  }

  _Expression parse() {
    final expression = _sum();
    _rejectComma();
    if (_nextIs(')')) {
      throw const EquationException('There is a ) without a matching (');
    }
    return expression;
  }

  _Expression _sum() {
    var left = _product();
    while (true) {
      if (_take('+')) {
        left = _combine(left, _product(), (a, b) => a + b);
      } else if (_take('-')) {
        left = _combine(left, _product(), (a, b) => a - b);
      } else {
        return left;
      }
    }
  }

  /// Implied multiplication ranks equally with * and /, so 1/2x is (1/2)*x.
  _Expression _product() {
    var left = _signed();
    while (true) {
      if (_take('/')) {
        left = _combine(left, _signed(), (a, b) => a / b);
      } else if (_take('*') || _next.type == _TokenType.name || _nextIs('(')) {
        left = _combine(left, _signed(), (a, b) => a * b);
      } else if (_next.type == _TokenType.number) {
        throw EquationException('Put an operator before ${_next.text}');
      } else {
        return left;
      }
    }
  }

  /// A leading sign is looser than a power, so -x^2 is -(x^2).
  _Expression _signed() {
    if (_take('+')) return _apply(_signed(), (v) => v);
    if (_take('-')) return _apply(_signed(), (v) => -v);
    return _power();
  }

  /// Powers group from the right, so 2^3^2 is 2^(3^2).
  _Expression _power() {
    final base = _value();
    if (!_take('^')) return base;
    return _combine(base, _signed(), _raise);
  }

  _Expression _value() {
    final token = _next;
    if (_take('(')) return _untilClosed();
    switch (token.type) {
      case _TokenType.end:
        throw const EquationException(
          'The equation is not finished',
          isIncomplete: true,
        );
      case _TokenType.symbol:
        throw EquationException('Something is missing before ${token.text}');
      case _TokenType.number:
        if (token.text == '.') {
          throw const EquationException(
            'The number is not finished',
            isIncomplete: true,
          );
        }
        _position++;
        final value = double.parse(token.text);
        return _Expression((_) => value, const {});
      case _TokenType.name:
        _position++;
        return _named(token.text);
    }
  }

  _Expression _named(String name) {
    if (name == _pow) {
      _open(name, 'x, 2');
      final base = _sum();
      if (!_take(',')) {
        throw EquationException(
          'pow needs two values, like pow(x, 2)',
          isIncomplete: _next.type == _TokenType.end,
        );
      }
      return _combine(base, _untilClosed(), _raise);
    }
    final function = _functions[name];
    if (function != null) {
      _open(name, 'x');
      return _apply(_untilClosed(), function);
    }
    final constant = _constants[name];
    if (constant != null) return _Expression((_) => constant, const {});
    final index = variableIndex(name);
    return _Expression(
      (values) => values[index],
      {name},
      name: name,
      alongZ: name == 'z'
          ? (_) =>
                (z) => z
          : null,
    );
  }

  /// Takes the bracket after the function [name]. [example] goes inside it.
  void _open(String name, String example) {
    if (_take('(')) return;
    throw EquationException(
      '$name needs brackets, like $name($example)',
      isIncomplete: _next.type == _TokenType.end,
    );
  }

  void _rejectComma() {
    if (!_nextIs(',')) return;
    throw const EquationException(
      'A comma is only for the two values of pow(x, 2)',
    );
  }

  _Expression _untilClosed() {
    final inner = _sum();
    _rejectComma();
    if (!_take(')')) {
      throw const EquationException('A ) is missing', isIncomplete: true);
    }
    return inner;
  }

  static _Expression _apply(
    _Expression inner,
    double Function(double) function,
  ) {
    final evaluate = inner.evaluate;
    return _Expression(
      (values) => function(evaluate(values)),
      inner.variables,
      alongZ: inner._alongZ == null
          ? null
          : (values) {
              final value = inner.alongZ(values);
              return (z) => function(value(z));
            },
    );
  }

  static _Expression _combine(
    _Expression left,
    _Expression right,
    double Function(double, double) operation,
  ) {
    final a = left.evaluate;
    final b = right.evaluate;
    return _Expression(
      (values) => operation(a(values), b(values)),
      left.variables.union(right.variables),
      alongZ: left._alongZ == null && right._alongZ == null
          ? null
          : (values) {
              final a = left.alongZ(values);
              final b = right.alongZ(values);
              return (z) => operation(a(z), b(z));
            },
    );
  }
}
