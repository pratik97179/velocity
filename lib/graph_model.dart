import 'dart:math';

import 'package:flutter/foundation.dart';

import 'equation.dart';

/// What the user can show or hide on the graph.
enum GraphOption { colour, grid, numbers, shadow, mesh, handles }

/// One equation card.
class PlotItem {
  PlotItem(this.source, {this.isVisible = true});

  String source;
  bool isVisible;

  /// The last valid version, kept while the text is only half typed.
  Equation? equation;
  EquationException? error;

  bool get isDrawn => isVisible && equation != null;

  void _parse(GraphSpace space) {
    try {
      equation = Equation.parse(source, space: space);
      error = null;
    } on EquationException catch (exception) {
      error = exception;
      if (!exception.isIncomplete || source.trim().isEmpty) equation = null;
    }
  }
}

/// A letter whose value is set with a slider.
class Parameter {
  double value = 1;
  double min = -10;
  double max = 10;
}

/// Everything the user has entered. Zooming and drawing progress live elsewhere
/// because they change every frame.
class GraphModel extends ChangeNotifier {
  GraphModel() {
    parameters['a'] = Parameter()
      ..value = 1.6
      ..min = -5
      ..max = 5;
    parameters['k'] = Parameter()
      ..value = 3
      ..min = 1
      ..max = 8;
    _items.forEach((space, items) {
      for (final item in items) {
        item._parse(space);
      }
    });
  }

  static const int minSeconds = 1;
  static const int maxSeconds = 10;
  static const double minTurns = 0.25;
  static const double maxTurns = 6;

  final Map<GraphSpace, List<PlotItem>> _items = {
    GraphSpace.flat: [
      PlotItem('y = a cos(x)'),
      PlotItem('r = 3cos(kθ)'),
      PlotItem('x^2 + y^2 = 16', isVisible: false),
    ],
    GraphSpace.solid: [
      PlotItem('z = a sin(x) cos(y)'),
      PlotItem('z = (x^2 - y^2)/8', isVisible: false),
    ],
  };

  final Map<String, Parameter> parameters = {};
  final Set<GraphOption> options = {...GraphOption.values};

  GraphSpace space = GraphSpace.flat;
  PlotItem? _selected;

  /// How far polar curves are traced, in full turns.
  double turns = 1;

  /// How long drawing takes.
  int seconds = 6;

  List<PlotItem> get items => _items[space]!;

  PlotItem? get selected =>
      items.contains(_selected) ? _selected : items.firstOrNull;

  /// A fresh set of variable values with every slider applied.
  Values get values {
    final values = newValues();
    parameters.forEach(
      (letter, parameter) => values[variableIndex(letter)] = parameter.value,
    );
    return values;
  }

  void setSpace(GraphSpace value) {
    space = value;
    notifyListeners();
  }

  void select(PlotItem item) {
    _selected = item;
    notifyListeners();
  }

  void add(GraphSpace inSpace, String source) {
    space = inSpace;
    final item = PlotItem(source);
    items.add(item);
    _selected = item;
    _parse(item);
    notifyListeners();
  }

  void edit(PlotItem item, String source) {
    item.source = source;
    _parse(item);
    notifyListeners();
  }

  void remove(PlotItem item) {
    final index = items.indexOf(item);
    items.removeAt(index);
    // Move on to the equation that takes its place.
    _selected = items.isEmpty ? null : items[min(index, items.length - 1)];
    notifyListeners();
  }

  void toggleVisible(PlotItem item) {
    item.isVisible = !item.isVisible;
    notifyListeners();
  }

  void toggleOption(GraphOption option) {
    if (!options.remove(option)) options.add(option);
    notifyListeners();
  }

  void setSeconds(int value) {
    seconds = value.clamp(minSeconds, maxSeconds);
    notifyListeners();
  }

  void setTurns(double value) {
    turns = value.clamp(minTurns, maxTurns);
    notifyListeners();
  }

  /// Sets a slider. An exact value outside its range widens the range.
  void setParameter(String letter, double value, {bool widen = false}) {
    final parameter = parameters[letter]!;
    if (widen) {
      if (value < parameter.min) parameter.min = value;
      if (value > parameter.max) parameter.max = value;
    }
    parameter.value = value.clamp(parameter.min, parameter.max);
    notifyListeners();
  }

  void _parse(PlotItem item) {
    item._parse(space);
    for (final letter in item.equation?.parameters ?? const <String>[]) {
      parameters.putIfAbsent(letter, Parameter.new);
    }
  }
}
