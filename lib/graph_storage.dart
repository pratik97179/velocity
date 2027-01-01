import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'graph_model.dart';

/// Keeps the equations on the device, so they are still there the next time the
/// app opens.
class GraphStorage {
  GraphStorage._(this.model) {
    _saved = jsonEncode(model.toJson());
    model.addListener(_scheduleSave);
    // The system can end the app without notice once it is in the background.
    AppLifecycleListener(onInactive: _save, onHide: _save);
  }

  static const String _key = 'graphs';
  static const Duration _pause = Duration(milliseconds: 500);

  final GraphModel model;
  final SharedPreferencesAsync _preferences = SharedPreferencesAsync();
  late String _saved;
  Timer? _timer;

  /// Loads the saved equations, and saves every change from then on.
  static Future<GraphModel> open() async {
    var model = GraphModel();
    try {
      final text = await SharedPreferencesAsync().getString(_key);
      if (text != null) {
        model = GraphModel.fromJson(jsonDecode(text) as Map<String, Object?>);
      }
    } on Object catch (error) {
      // Unreadable data must not stop the app from opening.
      debugPrint('Could not load the saved equations: $error');
    }
    return GraphStorage._(model).model;
  }

  /// Waits for a pause, so typing and sliding do not write on every change.
  void _scheduleSave() {
    _timer?.cancel();
    _timer = Timer(_pause, _save);
  }

  Future<void> _save() async {
    _timer?.cancel();
    final text = jsonEncode(model.toJson());
    if (text == _saved) return;
    try {
      _saved = text;
      await _preferences.setString(_key, text);
    } on Exception catch (error) {
      _saved = '';
      debugPrint('Could not save the equations: $error');
    }
  }
}
