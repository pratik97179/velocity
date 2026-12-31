# Velocity

A graphing app, built with Flutter, that shows how a curve is drawn and how fast.

Type an equation and Velocity traces it in 2D or 3D, coloured by speed, so you can see where it speeds up and slows down.

## Features

- **2D graphs:** `y = f(x)`, `x = f(y)`, polar `r = f(θ)` and relations such as `x^2 + y^2 = 9`.
- **3D surfaces:** `z = f(x, y)`, with soft shadows and ambient light.
- **Speed colours:** blue is slowest, then green, yellow and red for fastest. Surfaces use the same colours for steepness.
- **Sliders for letters:** any free letter, such as `a` in `y = a cos(x)`, gets its own slider.
- **Handles:** drag a point on the graph to change a letter directly.
- **Animated drawing:** play, pause or drag through the drawing, over 1 to 10 seconds.

## Controls

| Action | Result |
|---|---|
| Tap the ring | Play or pause |
| Drag around the ring | Move through the drawing |
| Drag the graph | Move it in 2D, turn it in 3D |
| Pinch | Zoom. In 2D, a sideways or upright pinch scales only that axis |
| Double tap the graph | Reset the view |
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
