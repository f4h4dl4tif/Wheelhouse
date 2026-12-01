/// Device-independent input events. Produced by the virtual click wheel,
/// the Gen 3 button row, hardware keyboards, mouse wheels and screen taps.
sealed class WheelInput {
  const WheelInput();
}

/// Wheel rotation. [steps] is accelerated, [detents] is physical.
class ScrollInput extends WheelInput {
  const ScrollInput(this.steps, {int? detents}) : detents = detents ?? steps;
  final int steps;
  final int detents;
}

class SelectInput extends WheelInput {
  const SelectInput();
}

/// Centre button held (~0.6 s): context options for the highlighted item.
class SelectHoldInput extends WheelInput {
  const SelectHoldInput();
}

class MenuInput extends WheelInput {
  const MenuInput();
}

/// Menu held: jump back to the main menu.
class MenuHoldInput extends WheelInput {
  const MenuHoldInput();
}

class PlayPauseInput extends WheelInput {
  const PlayPauseInput();
}

class NextInput extends WheelInput {
  const NextInput();
}

class PreviousInput extends WheelInput {
  const PreviousInput();
}

/// Next/previous held: fast-forward / rewind until released.
class ScanStartInput extends WheelInput {
  const ScanStartInput({required this.forward});
  final bool forward;
}

class ScanEndInput extends WheelInput {
  const ScanEndInput();
}

/// Direct selection by tapping a row on the screen (touch navigation).
class TapRowInput extends WheelInput {
  const TapRowInput(this.index);
  final int index;
}

/// A typed character (hardware keyboard): type-to-jump and text entry.
class CharacterInput extends WheelInput {
  const CharacterInput(this.character);
  final String character;
}

class BackspaceInput extends WheelInput {
  const BackspaceInput();
}
