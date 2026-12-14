import 'package:flutter/widgets.dart';

import '../../app/services.dart';
import '../../navigation/screens.dart';
import '../../navigation/wheel_input.dart';
import '../../navigation/wheel_navigator.dart';
import '../../playback/playback_state.dart';
import '../../themes/theme_profile.dart';
import '../device/device_body.dart';
import 'color_renderer.dart';
import 'glass_renderer.dart';
import 'modern_renderer.dart';
import 'mono_renderer.dart';
import 'renderer.dart';

DisplayRenderer rendererFor(DisplayEnv env) => switch (env.profile.family) {
      ScreenFamily.mono => MonoRenderer(env),
      ScreenFamily.color => ColorRenderer(env),
      ScreenFamily.classic => ClassicRenderer(env),
      ScreenFamily.modern => ModernRenderer(env),
      ScreenFamily.glass => GlassRenderer(env),
    };

/// The virtual display at its native resolution. The shell scales it to fit
/// the device's screen window without distortion.
class DisplayView extends StatelessWidget {
  const DisplayView({
    super.key,
    required this.profile,
    required this.navigator,
    required this.services,
    required this.largeText,
    required this.touchNavigation,
    required this.onInput,
  });

  final ThemeProfile profile;
  final WheelNavigator navigator;
  final AppServices services;
  final bool largeText;
  final bool touchNavigation;
  final void Function(WheelInput) onInput;

  @override
  Widget build(BuildContext context) {
    final env = DisplayEnv(
      profile: profile,
      services: services,
      largeText: largeText,
      touchNavigation: touchNavigation,
      input: onInput,
    );
    final r = rendererFor(env);
    final size = profile.screenSize;
    return SizedBox(
      width: size.width,
      height: size.height,
      child: ClipRRect(
        // Liquid Glass displays have continuous rounded corners.
        borderRadius: BorderRadius.circular(profile.family == ScreenFamily.glass ? 14 : 0),
        child: DecoratedBox(
          decoration: r.background(),
          child: Stack(children: [
            Column(children: [
              ListenableBuilder(
                listenable: Listenable.merge([navigator, services.playback.state]),
                builder: (context, _) => _TitleBar(renderer: r, title: navigator.top.title, playback: services.playback.state.value),
              ),
              Expanded(child: _ScreenSlider(navigator: navigator, renderer: r, duration: profile.transition, curve: profile.curve)),
            ]),
            // Toasts (Play Next, errors, playback notices).
            ValueListenableBuilder<String?>(
              valueListenable: services.toast,
              builder: (context, toast, _) => ValueListenableBuilder<PlaybackState>(
                valueListenable: services.playback.state,
                builder: (context, st, _) {
                  final message = toast ?? st.message;
                  return IgnorePointer(
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 160),
                      opacity: message == null ? 0 : 1,
                      child: Align(
                        alignment: const Alignment(0, 0.82),
                        child: message == null ? const SizedBox.shrink() : _Toast(message: message, env: env),
                      ),
                    ),
                  );
                },
              ),
            ),
            // Backlight: reflective LCDs go grey; colour screens dim.
            ValueListenableBuilder<bool>(
              valueListenable: services.backlight,
              builder: (context, lit, _) => IgnorePointer(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 400),
                  opacity: lit ? 0 : 1,
                  child: ColoredBox(
                    color: profile.palette.backlightOff?.withValues(alpha: 0.55) ?? const Color(0xB3000000),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _TitleBar extends StatelessWidget {
  const _TitleBar({required this.renderer, required this.title, required this.playback});
  final DisplayRenderer renderer;
  final String title;
  final PlaybackState playback;

  @override
  Widget build(BuildContext context) => renderer.titleBar(title, playback);
}

class _Toast extends StatelessWidget {
  const _Toast({required this.message, required this.env});
  final String message;
  final DisplayEnv env;

  @override
  Widget build(BuildContext context) {
    final mono = env.pixel;
    return Container(
      constraints: BoxConstraints(maxWidth: env.size.width * 0.9),
      padding: EdgeInsets.symmetric(horizontal: env.fontSize * 0.6, vertical: env.fontSize * 0.3),
      decoration: BoxDecoration(
        color: mono ? env.c.ink : const Color(0xE6202328),
        borderRadius: BorderRadius.circular(mono ? 0 : env.fontSize * 0.5),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: env.text(size: env.fontSize * 0.82, color: mono ? env.c.background : const Color(0xFFFFFFFF)),
      ),
    );
  }
}

/// Slides between screens: pushes come in from the right, pops from the
/// left, with each profile's own timing and easing.
class _ScreenSlider extends StatefulWidget {
  const _ScreenSlider({required this.navigator, required this.renderer, required this.duration, required this.curve});
  final WheelNavigator navigator;
  final DisplayRenderer renderer;
  final Duration duration;
  final Curve curve;

  @override
  State<_ScreenSlider> createState() => _ScreenSliderState();
}

class _ScreenSliderState extends State<_ScreenSlider> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration, value: 1);
  late WheelScreen _current = widget.navigator.top;
  WheelScreen? _previous;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    widget.navigator.addListener(_onNav);
  }

  @override
  void didUpdateWidget(_ScreenSlider old) {
    super.didUpdateWidget(old);
    if (old.navigator != widget.navigator) {
      old.navigator.removeListener(_onNav);
      widget.navigator.addListener(_onNav);
      _current = widget.navigator.top;
      _previous = null;
      _c.value = 1;
    }
    _c.duration = widget.duration;
  }

  void _onNav() {
    final top = widget.navigator.top;
    if (identical(top, _current)) return;
    setState(() {
      _previous = _current;
      _current = top;
      _direction = widget.navigator.direction;
    });
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    widget.navigator.removeListener(_onNav);
    _c.dispose();
    super.dispose();
  }

  Widget _build(WheelScreen s) => ListenableBuilder(
        listenable: s,
        builder: (context, _) => widget.renderer.screen(s),
      );

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = widget.curve.transform(_c.value);
        final animating = _c.isAnimating && _previous != null && !_previous!.isDisposed;
        return LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth;
          return Stack(children: [
            if (animating)
              Positioned(
                left: -_direction * w * t,
                top: 0,
                width: w,
                bottom: 0,
                child: IgnorePointer(child: _build(_previous!)),
              ),
            Positioned(
              left: animating ? _direction * w * (1 - t) : 0,
              top: 0,
              width: w,
              bottom: 0,
              child: KeyedSubtree(key: ObjectKey(_current), child: _build(_current)),
            ),
          ]);
        });
      },
    );
  }
}

/// Glass/pixel-grid overlay sized to the scaled screen.
class DisplayGlass extends StatelessWidget {
  const DisplayGlass({super.key, required this.profile});
  final ThemeProfile profile;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: CustomPaint(
          painter: GlassOverlayPainter(
            pixelGrid: profile.palette.pixelGrid,
            nativeSize: profile.screenSize,
            ink: profile.palette.ink,
          ),
          child: const SizedBox.expand(),
        ),
      );
}
