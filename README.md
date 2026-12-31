# Velocity

An interactive graphing app, built with Flutter, that shows how a curve is drawn and how fast.

Velocity traces `y = cos(x)` and `r = cos(x)` together on one grid, from the same input over the same time. Each curve is coloured by its drawing speed, so you can see where it speeds up and slows down.

## Features

- **Animated tracing:** both curves grow from x = 0 to 4π, with a dot marking each tip.
- **Speed colours:** blue is slowest, then green, yellow and red for fastest.
- **Adjustable duration:** choose 1 to 10 seconds before playing. The duration is locked until the run finishes.
- **Play, pause and replay** from a single button.
- **Pan and zoom:** drag to move and pinch to zoom, from 0.2x to 20x.
- **Independent axes:** the pinch direction decides which axis scales.
- **Adaptive grid:** grid steps and unit markers adjust to the zoom level.

## Controls

| Action | Result |
|---|---|
| Drag | Move the graph |
| Pinch horizontally | Scale the x-axis |
| Pinch vertically | Scale the y-axis |
| Pinch diagonally | Scale both axes equally |
| Play button | Play, pause or replay |
| Slider | Set the duration, when no run is in progress |

## How speed is calculated

Speed is the distance a curve's tip travels, in graph units, per unit of input.

| Curve | Speed | Result |
|---|---|---|
| `y = cos(x)` | `√(1 + sin²x)` | Varies from 1 at peaks and troughs to √2 at x-axis crossings |
| `r = cos(x)` | `√(sin²x + cos²x)` | Always 1 |

The polar curve is a circle that completes at x = π, then retraces itself three more times by 4π. Its speed never changes, so it stays blue.

Colours show relative speed. Changing the duration or stretching an axis does not affect them.

## Getting started

You need the [Flutter SDK](https://docs.flutter.dev/get-started/install) with Dart 3.13.7 or later.

```bash
git clone https://github.com/pratik97179/velocity.git
cd velocity
flutter pub get
flutter run
```

The project includes Android, iOS, web, macOS, Windows and Linux targets. So far it has been run on Android only.

## Project structure

| File | Purpose |
|---|---|
| `lib/main.dart` | Screen, playback, duration slider and gestures |
| `lib/cosine_painter.dart` | Coordinate mapping, curves, speed colours, grid and markers |

## Contributing

`main` is the default branch and `dev` is the development branch. Create work branches from `dev` with descriptive names, such as `feat/equation-input`, and merge them back into `dev`. Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/).
