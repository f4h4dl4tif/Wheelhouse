import 'package:flutter/foundation.dart';

import 'screens.dart';
import 'wheel_input.dart';

/// Global transport actions, routed to playback when a screen does not
/// consume an input. Keeps the navigator free of playback dependencies.
class TransportActions {
  const TransportActions({
    required this.playPause,
    required this.next,
    required this.previous,
    required this.scanStart,
    required this.scanEnd,
  });
  final VoidCallback playPause;
  final VoidCallback next;
  final VoidCallback previous;
  final void Function(bool forward) scanStart;
  final VoidCallback scanEnd;
}

/// The stack of screens on the virtual display.
class WheelNavigator extends ChangeNotifier {
  WheelNavigator({required WheelScreen root, required this.transport}) : _stack = [root] {
    _attach(root);
    root.onEnter();
  }

  final List<WheelScreen> _stack;
  final TransportActions transport;

  /// +1 after a push (slide left), -1 after a pop (slide right).
  int direction = 1;

  WheelScreen get top => _stack.last;
  WheelScreen get root => _stack.first;
  int get depth => _stack.length;
  List<WheelScreen> get stack => List.unmodifiable(_stack);

  void _attach(WheelScreen s) {
    s.push = push;
    s.pop = pop;
  }

  void push(WheelScreen screen) {
    top.onExit();
    _attach(screen);
    _stack.add(screen);
    direction = 1;
    screen.onEnter();
    notifyListeners();
  }

  /// Replaces the top screen (e.g. after creating a playlist).
  void replaceTop(WheelScreen screen) {
    if (_stack.length == 1) {
      push(screen);
      return;
    }
    final old = _stack.removeLast();
    old.onExit();
    old.dispose();
    _attach(screen);
    _stack.add(screen);
    direction = 1;
    screen.onEnter();
    notifyListeners();
  }

  bool pop() {
    if (_stack.length <= 1) return false;
    final old = _stack.removeLast();
    old.onExit();
    direction = -1;
    top.onEnter();
    notifyListeners();
    // Dispose after the transition has had a chance to render the old screen.
    Future<void>.delayed(const Duration(milliseconds: 600), old.dispose);
    return true;
  }

  void popToRoot() {
    if (_stack.length <= 1) return;
    while (_stack.length > 1) {
      final old = _stack.removeLast();
      old.onExit();
      Future<void>.delayed(const Duration(milliseconds: 600), old.dispose);
    }
    direction = -1;
    top.onEnter();
    notifyListeners();
  }

  /// Pops until a screen of type [T] is on top; pushes [orElse] if none.
  void showSingleton<T extends WheelScreen>(WheelScreen Function() orElse) {
    if (top is T) return;
    final index = _stack.lastIndexWhere((s) => s is T);
    if (index >= 0) {
      while (_stack.length - 1 > index) {
        final old = _stack.removeLast();
        old.onExit();
        Future<void>.delayed(const Duration(milliseconds: 600), old.dispose);
      }
      direction = -1;
      top.onEnter();
      notifyListeners();
      return;
    }
    push(orElse());
  }

  void handle(WheelInput input) {
    if (top.handle(input)) return;
    switch (input) {
      case MenuInput():
        pop();
      case MenuHoldInput():
        popToRoot();
      case PlayPauseInput():
        transport.playPause();
      case NextInput():
        transport.next();
      case PreviousInput():
        transport.previous();
      case ScanStartInput(:final forward):
        transport.scanStart(forward);
      case ScanEndInput():
        transport.scanEnd();
      case BackspaceInput():
        pop();
      default:
        break;
    }
  }

  @override
  void dispose() {
    for (final s in _stack) {
      s.dispose();
    }
    super.dispose();
  }
}
