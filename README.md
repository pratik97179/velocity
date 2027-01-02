# Velocity

Velocity is a graphing tool for equations in two and three variables. It plots explicit, polar and implicit equations, and shows each one both as a plane graph and as a surface in space.

It is built for equations that are expensive to plot: implicit relations that cannot be solved for one variable, functions with many discontinuities, and surfaces with several layers. Implicit equations and height maps in 2D, and all 3D graphs, are computed on background threads, so a graph can be moved while new parts of it are computed.

Colour carries a second quantity: speed along a curve, height in a plane graph, or steepness on a surface.

## Features

- **Equation types:** the form of an equation is recognised from its text: explicit (`y = f(x)`, `x = f(y)`, `z = f(x, y)`), polar (`r = f(θ)`) or implicit in two or three variables.
- **Two views:** the plane graph and the 3D graph are drawn from the same list of equations.
- **Quantitative colour:** blue is the lowest value, then green, yellow and red for the highest. With "rate" off, each graph has one colour of its own.
- **Parameters:** every letter that is not a coordinate or a constant becomes a parameter with a slider. It can also be changed by dragging a point on the graph.
- **Discontinuities:** sign changes at poles, such as those of `tan(x)` and `1/x`, are told apart from real crossings and left undrawn.
- **Zoom range:** 10⁻⁶ to 10⁶ in 2D, and 10⁻⁴ to 10⁴ in 3D.

## Screenshots

Colour shows speed or steepness where there is a legend at the top left. Without one, "rate" is off and each graph has its own colour.

### Laptop

1. **One simple equation:** `x^2 + y^2 = 25`
2. **One complex equation:** `((r - 4)^2 - z^2 - 2cos(6θ))^2 + (2z(r - 4) - 2sin(6θ))^2 = 2.5`, two linked rings
3. **Several simple equations with a slider:** `y = a sin(x)`, `y = x^2/4 - 3` and `x^2 + y^2 = 9`
4. **Several complex equations with sliders:** `z = a sin(r^2/3) e^(-r/4) - 3`, `(r - 3)^2 + z^2 = b + sin(5θ)/4` and `x^2 + y^2 + (z - 1)^2 = 2 + sin(4x) cos(4y)`
5. **A large scale:** `z = 2000 sin(r/900 - 2θ) r/(r + 2000)`, with x and y up to 10,000

| 1. One simple equation | 2. One complex equation |
|---|---|
| <img src="docs/screenshots/laptop-simple.webp" width="420" alt="One simple equation, on a laptop"> | <img src="docs/screenshots/laptop-complex.webp" width="420" alt="One complex equation, on a laptop"> |

| 3. Several simple equations with a slider | 4. Several complex equations with sliders |
|---|---|
| <img src="docs/screenshots/laptop-simple-sliders.webp" width="420" alt="Several simple equations with a slider, on a laptop"> | <img src="docs/screenshots/laptop-complex-sliders.webp" width="420" alt="Several complex equations with sliders, on a laptop"> |

| 5. A large scale |
|---|
| <img src="docs/screenshots/laptop-scale.webp" width="420" alt="A large scale, on a laptop"> |

### Phone

1. **One simple equation:** `r = 4cos(2θ)`
2. **One complex equation:** `x^4 + y^4 + z^4 - 5(x^2 + y^2 + z^2) + 11.8 = 0`
3. **Several simple equations with a slider:** `y = a cos(x)`, `x = y^2/2 - 3` and `r = 2 + 2cos(θ)`
4. **Several complex equations with sliders:** `z = a cos(x) cos(y) - 3`, `x^4 + y^4 + z^4 = b` and `x^2 + y^2 + 3(z - 4)^2 = 3 + cos(8θ)/2`
5. **A small scale:** `z = 0.004cos(900r) e^(-250r)`, with x and y up to 0.01

| 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|
| <img src="docs/screenshots/phone-simple.webp" width="160" alt="One simple equation, on a phone"> | <img src="docs/screenshots/phone-complex.webp" width="160" alt="One complex equation, on a phone"> | <img src="docs/screenshots/phone-simple-sliders.webp" width="160" alt="Several simple equations with a slider, on a phone"> | <img src="docs/screenshots/phone-complex-sliders.webp" width="160" alt="Several complex equations with sliders, on a phone"> | <img src="docs/screenshots/phone-scale.webp" width="160" alt="A small scale, on a phone"> |

## How equations appear

Some examples:

| Equation | In 2D | In 3D |
|---|---|---|
| `y = x^2`, `x = y^2`, `r = 2cos(3θ)` | A curve | An upright sheet through that curve |
| `x^2 + y^2 = 9` | A curve | An upright sheet, here a cylinder |
| `z = sin(x) cos(y)` | A height map, from blue (low) to red (high) | A surface |
| `x^2 + y^2 + z^2 = 9` | A height map | A closed shape, here a sphere |

### In general

A graph is the set of all points that make its equation true. What it looks like depends on which coordinates the equation uses. Here `f` is any expression, and `F` is any expression with everything moved to one side.

| Form | In 2D | In 3D |
|---|---|---|
| `y = f(x)`, `x = f(y)`, `r = f(θ)` | The curve, traced from one end to the other | The same curve at every height |
| `F(x, y) = 0` | Every point where `F` is 0 | The same points at every height |
| `z = f(x, y)` | Lines that join points of equal height | One height above each point |
| `F(x, y, z) = 0` | Slices through the shape at even heights | Every point in space where `F` is 0 |

- **Without `z`**, an equation says nothing about height, so it is true at every height. That is why a curve becomes an upright sheet in 3D.
- **Polar coordinates** work in every form: `r` is the distance from the z-axis, `√(x² + y²)`, and `θ` is the angle around it.
- **Without `=`**, the missing side depends on what the expression uses: only `x` gives `y = …`, only `y` gives `x = …`, only `θ` gives `r = …`, and anything else gives `z = …`. So `x^2` means `y = x^2`, and `x^2 + y^2` means `z = x^2 + y^2`.

## Controls

| Action | Result |
|---|---|
| Drag the graph | Move it in 2D, turn it in 3D |
| Pinch | Zoom in or out |
| Drag the slider on the right, in 3D | Move closer to the graph or further away |
| Twist with two fingers, in 2D | Turn the graph |
| Tap the reset button, or double tap the graph | Return to the default view |
| Tap a small drawing, or swipe the equation on a phone | Switch equation |
| Tap the eye | Show or hide a graph |

## Writing equations

Some examples:

| Type | Meaning |
|---|---|
| `2x`, `x(x+1)`, `ax` | Multiplication |
| `x^2`, `2^-x`, `pow(x, 2)` | Powers |
| `sqrt(x)`, `sin(x)`, `ln(x)` | Functions, always with brackets |
| `pi`, `e`, `theta` | π, e and θ |

### In general

An equation is two expressions with `=` between them. Expressions are made of numbers, letters, functions and brackets, joined by `+`, `-`, `*`, `/` and `^`.

- **Letters:** `x`, `y`, `z`, `r` and `θ` are coordinates, and `e` is a constant. Every other letter is a value you set with a slider.
- **Multiplication** needs no sign before a letter, a function or a bracket: `2x sin(x)` means `2 * x * sin(x)`.
- **Order:** brackets come first, then powers, then multiplication and division, then addition and subtraction.
- **Equal rank** runs from left to right, so `1/2x` means `(1/2)x`. Powers run from right to left, so `2^3^2` means `2^(3^2)`.
- **Two values:** `pow(a, b)` is the same as `a^b`. It is the only function that takes two values, separated by a comma.
- **A minus sign** comes after powers, so `-x^2` means `-(x^2)`.
- **Angles** are in radians. `ln` is the natural logarithm, and `log` is the logarithm to base 10.

### Functions

| Group | Functions |
|---|---|
| Trigonometric | `sin` `cos` `tan` `sec` `csc` `cot` |
| Inverse trigonometric | `asin` `acos` `atan`, or `arcsin` `arccos` `arctan` |
| Hyperbolic | `sinh` `cosh` `tanh` |
| Powers and roots | `pow` `sqrt` |
| Exponential | `exp(x)`, or `e^x` |
| Logarithmic | `ln` (base e), `log` (base 10) |
| Absolute value and rounding | `abs` `floor` `ceil` |

## How speed and steepness are calculated

**An example:** picture a pen drawing `y = cos(x)` while `x` grows at a constant rate. The pen has further to go where the curve is steep, so it moves faster there. It is slowest at peaks and troughs, and fastest where the curve crosses the x-axis.

### In general

Speed is the distance the tip of a curve travels, in graph units, per unit of input:

| Curve | Input | Speed |
|---|---|---|
| `y = f(x)` | `x` | `√(1 + f′(x)²)` |
| `x = f(y)` | `y` | `√(1 + f′(y)²)` |
| `r = f(θ)` | `θ` | `√(f(θ)² + f′(θ)²)` |

Here `f′` is the derivative: how fast `f` changes as its input grows. For `y = cos(x)` it is `-sin(x)`, so the speed is `√(1 + sin²x)`.

Each curve is coloured between its own slowest and fastest points. A curve with constant speed, such as `r = cos(θ)`, stays blue. So does a relation such as `x^2 + y^2 = 9` in 3D, because it is not traced from one end to the other.

Steepness is for surfaces and closed shapes in 3D. It is the angle between the surface and level ground, from 0° where it is flat to 90° where it is upright. For `z = f(x, y)` that is `arctan √(fx² + fy²)`, where `fx` and `fy` are the slopes along x and y.

## How plotting works

In short: the text becomes a function, the function is evaluated at many points, and the places where the equation holds are joined into lines or triangles.

### Technology

- **Flutter and Dart** for the whole app, on every platform. Plotting uses no library, native code or custom shader.
- **Isolates**, Dart's background threads, for the heavy calculations.
- **Flutter's canvas** for drawing: paths for lines in 2D, and triangles with a colour at each corner in 3D.
- **64-bit numbers** for evaluating equations, and 32-bit numbers for the finished points.

### Workflow

```mermaid
flowchart TD
  A[Text] --> B[Parse]
  B --> C{Form of the equation}
  C -->|Curve| D[Trace along its input]
  C -->|"Implicit, or with z"| E[Search a grid]
  D --> F[Lines or triangles]
  E --> F
  F --> G[Colour and light]
  G --> H[Draw]
  H -->|"Moved: reuse what is ready"| H
  H -->|"New parts in view, zoomed or edited"| C
```

### 1. Reading the equation

A recursive descent parser splits the text into numbers, names and symbols, and builds one nested Dart function from them. The coordinates that are used decide the form: a curve, a relation between `x` and `y`, a surface or a solid shape.

For equations with `z`, a second version works out everything that does not depend on `z` only once. The 13 slices of a 2D graph then share that work at each point.

### 2. Plotting in 2D

**Curves** (`y = f(x)`, `x = f(y)`, `r = f(θ)`) are evaluated at 601 even steps along their input and joined with straight lines. Where two points are far apart, the gap is halved up to 16 times. A steep curve closes the gap, and a jump does not, so no line is drawn across a jump.

**Everything else** uses marching squares:

1. The screen is covered with a grid, and the equation is evaluated at every corner.
2. Where the sign differs between two corners, the line passes between them. Its position is estimated from the two values and then checked. Close to a real crossing the value shrinks, and at a pole it grows, so poles are left out.
3. The crossings of each square are joined, and the pieces are linked into long lines. Points within 0.1 px of a straight line are dropped.

`z = f(x, y)` repeats steps 2 and 3 for about 10 evenly spaced heights. An implicit equation with `z` repeats all of them for 13 values of `z`.

### 3. Plotting in 3D

- **`z = f(x, y)`** is sampled on a grid that gets extra lines where the surface is steep. Cells are cut where the surface is undefined, jumps or leaves the scene.
- **`F(x, y, z) = 0`** uses surface nets. The scene is first searched in coarse blocks, and the shape is then followed from block to block. Every small cell it passes through gets one point, and neighbouring points are joined into triangles.
- **Curves and relations without `z`** are found as in 2D and then extended upwards into a sheet.

Light comes from one sun and six directions of the sky. Each has its own shadow map, which tells how much of that light reaches a point. The result is stored as a colour at each point, so turning the graph does not calculate it again.

For every frame, all points are projected to the screen, and the triangles are sorted from far to near and drawn in that order.

### 4. Staying responsive

- **Background work:** in 2D, implicit equations and height maps are found in isolates, and so are all shapes in 3D. Large jobs are split among up to four of them. Curves in 2D are quick enough to trace again for every frame.
- **Tiles in 2D:** lines are kept in square tiles that are fixed to the graph. Dragging or turning it only calculates tiles that come into view, with one extra ring prepared around the screen. Zooming finds all lines again.
- **Two levels of detail:** a moving graph uses a coarser grid. Once it rests for 120 ms in 2D or 150 ms in 3D, a finer version is calculated, and it is dropped if the graph moves again.
- **Nothing disappears:** until new lines or shapes are ready, the previous ones are moved or resized to fit the view.

### Where it is in the code

| File | Part |
|---|---|
| [`equation.dart`](lib/equation.dart) | Parser, and the form of an equation |
| [`contours.dart`](lib/contours.dart) | Marching squares, and telling crossings from poles |
| [`plane_painter.dart`](lib/plane_painter.dart) | Curves, height lines and drawing in 2D |
| [`plane_scene.dart`](lib/plane_scene.dart) | Tiles and levels of detail in 2D |
| [`scene_mesh.dart`](lib/scene_mesh.dart) | Surfaces, solid shapes and sheets in 3D |
| [`scene_light.dart`](lib/scene_light.dart), [`scene_frame.dart`](lib/scene_frame.dart) | Light, shadow and colour in 3D |
| [`surface_scene.dart`](lib/surface_scene.dart), [`scene_builder.dart`](lib/scene_builder.dart) | Levels of detail and background building in 3D |
| [`surface_painter.dart`](lib/surface_painter.dart) | Camera, sorting and drawing in 3D |
| [`workers.dart`](lib/workers.dart) | The background isolates |

## Performance

Measured on phones with two equations that are expensive to plot. The 2D graph is dragged and zoomed, and the 3D graph is turned and zoomed:

- **2D:** `z^2 = tan(x + sin(y)) + r cos(5θ) - x^3/20 + sqrt(abs(x y))`, drawn as 13 slices
- **3D:** `z^2 + x y sin(z) = tan(x) cosh(y/5) + cos(2r) ln(1 + r^2)`

| | 2D, Android | 2D, iOS | 3D, Android | 3D, iOS |
|---|---|---|---|---|
| Display refresh rate | 90 Hz | 120 Hz | 90 Hz | 120 Hz |
| Time available per frame | 11.1 ms | 8.3 ms | 11.1 ms | 8.3 ms |
| Calculation per frame, median | 1.7 ms | 0.1 ms | 6.2 ms | 1.1 ms |
| Calculation per frame, 90th percentile | 4.7 ms | 0.6 ms | 22.3 ms | 2.6 ms |
| Drawing per frame, median | 9.1 ms | 0.3 ms | 6.2 ms | 0.3 ms |
| Frames over the time available | 11.8% | 0% | 34.0% | 0.8% |
| Delay until new geometry is shown, median | 93 ms | 15 ms | 531 ms | 197 ms |

Each value is the median of five runs that replay the same generated touches. Until new geometry is ready, the previous one follows the movement.

Sampling adapts to movement:

| | While moving | At rest |
|---|---|---|
| 2D, size of a sampling cell | 6 to 8 px | 4 to 8 px, and 2 px along the lines |
| 3D, sampling cells along each horizontal side | 40 | 80 |
| 3D, most points in an implicit shape | 24,000 | 120,000 |

Explicit surfaces get a finer grid where they are steep. Shapes smaller than a sampling cell can be missed, and so can places where an implicit equation reaches 0 without changing sign.

The raw results are in [`benchmark/results`](benchmark/results), and [`benchmark/README.md`](benchmark/README.md) explains how to repeat the measurements.

## Getting started

You need the [Flutter SDK](https://docs.flutter.dev/get-started/install) with Dart 3.13.7 or later.

```bash
git clone https://github.com/pratik97179/velocity.git
cd velocity
flutter pub get
flutter run
```
