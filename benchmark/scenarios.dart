/// Something to do in the app, recorded once by hand and replayed from then on.
typedef Scenario = ({List<String> equations, bool is3D, List<String> steps});

// Each mixes several kinds of maths, because that is what slows the app down.

/// Waves inside waves, breaks, growth and a logarithm, with z on both sides.
const String _tangled =
    'z^2 + x y sin(z) = tan(x) cosh(y/5) + cos(2r) ln(1 + r^2)';

/// Slanted breaks, a polar flower, a cubic and a root.
const String _flower =
    'z^2 = tan(x + sin(y)) + r cos(5theta) - x^3/20 + sqrt(abs(x y))';

/// Fading ripples, curved breaks and the logarithm of a cubic.
const String _ripples =
    'z = e^(-r/6) sin(r^2/3) + tan(x y/5)/3 + ln(1 + abs(x^3 - 3x y^2))/4';

/// A cubic in z, so there are up to three layers above each other.
const String _layers =
    'z^3 - 3z = e^(-r/5) tan(x y/4) + 3cosh(y/4) sin(x) - ln(1 + x^2)';

/// A closed fourth-degree shape with waves on it.
const String _shell =
    'x^4 + y^4 + z^4 - 12(x^2 + y^2 + z^2) + 30 = '
    '8sin(3x) cos(3y) e^(-z^2/9) + 2tan(z/2) ln(1 + r)';

/// Many small loops that cannot be solved for y.
const String _loops =
    'sin(x^2 + y^2) + tan(x y)/4 = cos(x y) + ln(1 + r) - x^3 y/50';

const Map<String, Scenario> scenarios = {
  'typing': (
    equations: [],
    is3D: true,
    steps: [
      'Tap + and type  z^2 = tan(x) + r cos(2y) - ln(1 + x^2)',
      'Make a typo on the way and fix it.',
      'Close the keyboard.',
    ],
  ),
  'close-3d': (
    equations: [_tangled],
    is3D: true,
    steps: [
      'Move the slider on the right all the way up.',
      'Turn the graph in every direction.',
      'Pinch in and out, slowly and then quickly.',
    ],
  ),
  'breaks-3d': (
    equations: [_ripples],
    is3D: true,
    steps: [
      'Turn the graph in every direction.',
      'Pinch in and out, slowly and then quickly.',
      'Move the slider on the right up and down.',
    ],
  ),
  'heavy-2d': (
    equations: [_flower],
    is3D: false,
    steps: ['Drag, pinch and turn the graph, slowly and then quickly.'],
  ),
  'loops-2d': (
    equations: [_loops],
    is3D: false,
    steps: ['Drag, pinch and turn the graph, slowly and then quickly.'],
  ),
  'slider': (
    equations: [
      'z^2 + a x y sin(z) = b tan(x) cosh(y/5) + cos(2r) ln(1 + r^2)',
    ],
    is3D: true,
    steps: [
      'Drag the slider for a slowly from side to side, then quickly.',
      'Do the same with b.',
    ],
  ),
  'worst-case': (
    equations: [_layers, _ripples, _shell],
    is3D: true,
    steps: [
      'Turn and pinch the graphs.',
      'Switch to 2D, drag and pinch, then switch back to 3D.',
      'Repeat until about 30 seconds have passed.',
    ],
  ),
};
