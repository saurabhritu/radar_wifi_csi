import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/connect_screen.dart';
import 'screens/home_shell.dart';
import 'state/radar_controller.dart';
import 'theme/vaka_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VakaApp());
}

class VakaApp extends StatefulWidget {
  const VakaApp({super.key, this.controller});

  /// Optional controller injection for tests.
  final RadarController? controller;

  @override
  State<VakaApp> createState() => _VakaAppState();
}

class _VakaAppState extends State<VakaApp> {
  late final RadarController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? RadarController();
  }

  @override
  void dispose() {
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vaka',
      debugShowCheckedModeBanner: false,
      theme: VakaTheme.light(),
      builder: (context, child) {
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.dark,
            statusBarBrightness: Brightness.light,
            systemNavigationBarColor: VakaPalette.paper,
            systemNavigationBarIconBrightness: Brightness.dark,
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 360),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) {
              final offset = Tween<Offset>(
                begin: const Offset(0, 0.018),
                end: Offset.zero,
              ).animate(animation);
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(position: offset, child: child),
              );
            },
            child: _controller.isConnected
                ? HomeShell(
                    key: const ValueKey<String>('home'),
                    controller: _controller,
                  )
                : ConnectScreen(
                    key: const ValueKey<String>('connect'),
                    controller: _controller,
                  ),
          );
        },
      ),
    );
  }
}
