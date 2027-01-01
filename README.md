# Velocity

A graphing app, built with Flutter, that shows every equation in both 2D and 3D.

Type any equation and Velocity works out what it describes and draws it, coloured by speed or steepness.

## Features

- **One list, two views:** 2D and 3D show the same equations. Switch at any time.
- **Free typing:** curves, polar curves, relations, surfaces and closed shapes are recognised from what you type.
- **Speed colours:** blue is slowest or flattest, then green, yellow and red for fastest or steepest.
- **Graph colours:** turn off "rate" to show each graph in its own colour, which also marks its small drawing.
- **Sliders for letters:** any free letter, such as `a` in `y = a cos(x)`, gets its own slider.
- **Handles:** drag a point on the graph to change a letter directly.
- **Endless graphs:** zooming out always shows more.

## How equations appear

| Equation | In 2D | In 3D |
|---|---|---|
| `y = x^2`, `x = y^2`, `r = 2cos(3θ)` | A curve | An upright sheet through that curve |
| `x^2 + y^2 = 9` | A curve | An upright sheet, here a cylinder |
| `z = sin(x) cos(y)` | A height map, from blue (low) to red (high) | A surface |
| `x^2 + y^2 + z^2 = 9` | A height map | A closed shape, here a sphere |

An expression without `=` works too: `x^2` means `y = x^2`, and `x^2 + y^2` means `z = x^2 + y^2`.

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

| Type | Meaning |
|---|---|
| `2x`, `x(x+1)`, `ax` | Multiplication |
| `x^2`, `2^-x` | Powers |
| `sqrt(x)`, `sin(x)`, `ln(x)` | Functions, always with brackets |
| `pi`, `e`, `theta` | π, e and θ |

Multiplication and division run from left to right, so `1/2x` means `(1/2)x`.

Functions: `sin` `cos` `tan` `sec` `csc` `cot` `asin` `acos` `atan` `sinh` `cosh` `tanh` `sqrt` `exp` `ln` `log` `abs` `floor` `ceil`.

## How speed is calculated

Speed is the distance a curve's tip travels, in graph units, per unit of input. For `y = cos(x)` it is `√(1 + sin²x)`: slowest at peaks and troughs, fastest where the curve crosses the x-axis.

Each curve is coloured between its own slowest and fastest points. A curve with constant speed, such as `r = cos(θ)`, stays blue.

## Getting started

You need the [Flutter SDK](https://docs.flutter.dev/get-started/install) with Dart 3.13.7 or later.

```bash
git clone https://github.com/pratik97179/velocity.git
cd velocity
flutter pub get
flutter run
```
