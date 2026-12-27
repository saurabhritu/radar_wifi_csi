import 'package:flutter/material.dart';

import '../state/radar_controller.dart';
import '../theme/vaka_theme.dart';
import '../widgets/vaka_glyphs.dart';
import '../widgets/vaka_ui.dart';
import 'device_screen.dart';
import 'guided_screen.dart';
import 'live_screen.dart';
import 'tuning_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final RadarController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  static const List<String> _titles = <String>[
    'Live',
    'Tune',
    'Guided',
    'Device',
  ];

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Scaffold(
      backgroundColor: VakaPalette.mist,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            _TopBar(controller: controller, section: _titles[_index]),
            if (controller.errorMessage != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                child: VakaNotice(
                  message: controller.errorMessage!,
                  icon: Icons.error_outline_rounded,
                  foreground: VakaPalette.falu,
                  background: VakaPalette.faluWash,
                  action: TextButton(
                    onPressed: controller.clearError,
                    style: TextButton.styleFrom(
                      foregroundColor: VakaPalette.falu,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Dismiss'),
                  ),
                ),
              ),
            Expanded(
              child: IndexedStack(
                index: _index,
                children: <Widget>[
                  LiveScreen(controller: controller),
                  TuningScreen(controller: controller),
                  GuidedScreen(controller: controller),
                  DeviceScreen(controller: controller),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _VakaNavBar(
        index: _index,
        onChanged: (i) => setState(() => _index = i),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.controller, required this.section});

  final RadarController controller;
  final String section;

  @override
  Widget build(BuildContext context) {
    final fresh = controller.telemetryFresh;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
      child: Row(
        children: <Widget>[
          const VakaMark(size: 30),
          const SizedBox(width: 9),
          Text(
            'Vaka',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontSize: 20, letterSpacing: -0.3),
          ),
          const SizedBox(width: 12),
          Container(width: 1, height: 16, color: VakaPalette.hairlineStrong),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              section.toUpperCase(),
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: VakaPalette.inkSoft,
                letterSpacing: 1.2,
              ),
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: VakaPalette.paper,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: VakaPalette.hairline),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: !fresh
                        ? VakaPalette.wheat
                        : controller.isConnected
                        ? VakaPalette.pine
                        : VakaPalette.inkFaint,
                  ),
                ),
                const SizedBox(width: 7),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 116),
                  child: Text(
                    controller.connectedName,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: VakaPalette.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VakaNavBar extends StatelessWidget {
  const _VakaNavBar({required this.index, required this.onChanged});

  final int index;
  final ValueChanged<int> onChanged;

  static const List<(IconData, String)> _items = <(IconData, String)>[
    (Icons.wifi_tethering_rounded, 'Live'),
    (Icons.tune_rounded, 'Tune'),
    (Icons.explore_rounded, 'Guided'),
    (Icons.developer_board_rounded, 'Device'),
  ];

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: VakaPalette.paper,
        border: Border(top: BorderSide(color: VakaPalette.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Row(
            children: <Widget>[
              for (var i = 0; i < _items.length; i++)
                Expanded(
                  child: _NavItem(
                    icon: _items[i].$1,
                    label: _items[i].$2,
                    selected: i == index,
                    onTap: () => onChanged(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? VakaPalette.fjord : VakaPalette.inkFaint;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: selected ? 26 : 12,
                height: 2,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: selected ? VakaPalette.fjord : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Icon(icon, size: 22, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  letterSpacing: 0.4,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
