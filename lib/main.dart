import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'graph_screen.dart';
import 'palette.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Let the graph extend behind the status and navigation bars.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Velocity',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: 'Console',
        colorScheme: ColorScheme.fromSeed(
          seedColor: Palette.speed.first,
          brightness: Brightness.dark,
        ),
        sliderTheme: const SliderThemeData(
          trackHeight: 2,
          trackShape: RectangularSliderTrackShape(),
          activeTrackColor: Palette.line,
          inactiveTrackColor: Palette.line,
          thumbColor: Palette.ink,
          overlayColor: Color(0x22EEF0F5),
          thumbShape: RoundSliderThumbShape(
            enabledThumbRadius: 8,
            elevation: 0,
            pressedElevation: 0,
          ),
          overlayShape: RoundSliderOverlayShape(overlayRadius: 18),
        ),
      ),
      // Transparent system bars with light icons, to suit the dark graph.
      home: const AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.light,
          systemNavigationBarContrastEnforced: false,
        ),
        child: GraphScreen(),
      ),
    );
  }
}
