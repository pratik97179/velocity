import 'dart:math' as math;
import 'dart:typed_data';

/// Current value of every variable, stored by [variableIndex].
typedef Values = Float64List;

typedef Evaluator = double Function(Values values);

const String theta = 'θ';

Values newValues() => Float64List(27);

/// Letters a to z use slots 0 to 25, and θ uses slot 26.
int variableIndex(String name) =>
    name == theta ? 26 : name.codeUnitAt(0) - 'a'.codeUnitAt(0);

/// The kind of graph an equation is typed into.
enum GraphSpace { flat, solid }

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

  /// z = f(x, y), drawn as a surface. Only used in [GraphSpace.solid].
  surface,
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
  const Equation._(this.kind, this.evaluate, this.parameters);

  /// Throws an [EquationException] if [source] is not a drawable equation.
  factory Equation.parse(String source, {GraphSpace space = GraphSpace.flat}) {
    try {
      return Equation._parse(source, space);
    } on EquationException catch (error) {
      if (error.isIncomplete || !_endsInPartialName(source, space)) {
        rethrow;
      }
      throw EquationException(error.message, isIncomplete: true);
    }
  }

  /// True when finishing the last name fixes the equation. For example, y = sqr
  /// contains r, but y = sqrt(0) does not.
  static bool _endsInPartialName(String source, GraphSpace space) {
    final text = source.toLowerCase();
    for (final name in _longNames) {
      for (var typed = 1; typed < name.length; typed++) {
        if (!text.endsWith(name.substring(0, typed))) continue;
        final rest = name.substring(typed);
        final argument = _functions.containsKey(name) ? '(0)' : '';
        try {
          Equation._parse('$text$rest$argument', space);
          return true;
        } on EquationException catch (error) {
          if (error.isIncomplete) return true;
        }
      }
    }
    return false;
  }

  factory Equation._parse(String source, GraphSpace space) => switch (space) {
    GraphSpace.flat => Equation._parseFlat(source),
    GraphSpace.solid => Equation._parseSolid(source),
  };

  factory Equation._parseSolid(String source) {
    final sides = [for (final side in source.split('=')) _Parser(side).parse()];
    if (sides.length > 2) {
      throw const EquationException('Use only one = sign');
    }
    const others = {'z', 'r', theta};
    if (sides.length == 1) {
      if (sides[0].usesAny(others)) {
        throw const EquationException(
          'Add an = sign, like z = x + y',
          isIncomplete: true,
        );
      }
      return _explicit(EquationKind.surface, sides[0]);
    }
    final [left, right] = sides;
    if (left.name == 'z' && !right.usesAny(others)) {
      return _explicit(EquationKind.surface, right);
    }
    if (right.name == 'z' && !left.usesAny(others)) {
      return _explicit(EquationKind.surface, left);
    }
    throw const EquationException('In 3D, write z = with x and y');
  }

  factory Equation._parseFlat(String source) {
    final sides = source.split('=');
    if (sides.length > 2) {
      throw const EquationException('Use only one = sign');
    }
    if (sides.length == 1) {
      final expression = _Parser(source).parse();
      if (expression.usesAny(const {'z'})) {
        throw const EquationException('Switch to 3D to draw z');
      }
      if (expression.usesAny(const {'y', 'r', theta})) {
        throw const EquationException(
          'Add an = sign, like y = x or r = θ',
          isIncomplete: true,
        );
      }
      return _explicit(EquationKind.yOfX, expression);
    }

    final left = _Parser(sides[0]).parse();
    final right = _Parser(sides[1]).parse();
    if (left.usesAny(const {'z'}) || right.usesAny(const {'z'})) {
      throw const EquationException('Switch to 3D to draw z');
    }
    for (final (kind, name, others) in const [
      (EquationKind.yOfX, 'y', {'y', 'r', theta}),
      (EquationKind.xOfY, 'x', {'x', 'r', theta}),
      (EquationKind.rOfTheta, 'r', {'r', 'x', 'y'}),
    ]) {
      if (left.name == name && !right.usesAny(others)) {
        return _explicit(kind, right);
      }
      if (right.name == name && !left.usesAny(others)) {
        return _explicit(kind, left);
      }
    }

    final variables = left.variables.union(right.variables);
    if (variables.contains('r') || variables.contains(theta)) {
      throw const EquationException('Write polar equations as r = f(θ)');
    }
    if (!variables.contains('x') && !variables.contains('y')) {
      throw const EquationException(
        'Use x, y or r in the equation',
        isIncomplete: true,
      );
    }
    final evaluateLeft = left.evaluate;
    final evaluateRight = right.evaluate;
    return Equation._(
      EquationKind.implicit,
      (values) => evaluateLeft(values) - evaluateRight(values),
      _parametersOf(variables),
    );
  }

  static Equation _explicit(EquationKind kind, _Expression expression) =>
      Equation._(
        kind,
        expression.evaluate,
        _parametersOf(expression.variables),
      );

  static List<String> _parametersOf(Set<String> variables) =>
      variables.difference(const {'x', 'y', 'z', 'r', theta}).toList()..sort();

  final EquationKind kind;

  /// The value of f, or left side minus right side for an implicit equation.
  final Evaluator evaluate;

  /// Letters that need a value from the user, such as a in y = ax.
  final List<String> parameters;
}

class _Expression {
  const _Expression(this.evaluate, this.variables, {this.name});

  final Evaluator evaluate;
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

const Map<String, double> _constants = {'pi': math.pi, 'e': math.e};

/// Names longer than one letter, longest first so that sinh wins over sin.
final List<String> _longNames = [..._functions.keys, 'pi', 'theta']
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
    } else if ('+-*/^()'.contains(char)) {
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
    return _combine(base, _signed(), (a, b) => math.pow(a, b).toDouble());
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
    final function = _functions[name];
    if (function != null) {
      if (!_take('(')) {
        throw EquationException(
          '$name needs brackets, like $name(x)',
          isIncomplete: _next.type == _TokenType.end,
        );
      }
      return _apply(_untilClosed(), function);
    }
    final constant = _constants[name];
    if (constant != null) return _Expression((_) => constant, const {});
    final index = variableIndex(name);
    return _Expression((values) => values[index], {name}, name: name);
  }

  _Expression _untilClosed() {
    final inner = _sum();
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
    return _Expression((values) => function(evaluate(values)), inner.variables);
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
    );
  }
}
