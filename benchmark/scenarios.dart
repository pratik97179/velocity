/// Something to do in the app, recorded once by hand and replayed from then on.
typedef Scenario = ({List<String> equations, bool is3D, List<String> steps});

const String _broken = 'z^2 = sin(x) + tan(y)';
const String _walls = 'z = tan(x) + sin(y)';

const Map<String, Scenario> scenarios = {
  'simple': (
    equations: ['y = x'],
    is3D: false,
    steps: ['Drag, pinch and turn the graph.'],
  ),
  'typing': (
    equations: [],
    is3D: true,
    steps: [
      'Tap + and type  $_broken',
      'Make a typo on the way and fix it.',
      'Press the blue key to close the keyboard.',
    ],
  ),
  'close-3d': (
    equations: [_broken],
    is3D: true,
    steps: [
      'Move the slider on the right all the way up.',
      'Turn the graph in every direction.',
      'Pinch in and out, slowly and then quickly.',
    ],
  ),
  'breaks-3d': (
    equations: [_walls],
    is3D: true,
    steps: [
      'Turn the graph in every direction.',
      'Pinch in and out, slowly and then quickly.',
      'Move the slider on the right up and down.',
    ],
  ),
  'heavy-2d': (
    equations: [_broken],
    is3D: false,
    steps: ['Drag, pinch and turn the graph, slowly and then quickly.'],
  ),
  'slider': (
    equations: ['z^2 = a sin(x) + tan(y)'],
    is3D: true,
    steps: ['Drag the slider for a slowly from side to side, then quickly.'],
  ),
  'worst-case': (
    equations: [_broken, _walls, 'x^2 + y^2 + z^2 = 16'],
    is3D: true,
    steps: [
      'Turn and pinch the graphs.',
      'Switch to 2D, drag and pinch, then switch back to 3D.',
      'Repeat until about 30 seconds have passed.',
    ],
  ),
};
