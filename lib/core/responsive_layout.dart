import 'package:flutter/widgets.dart';

enum QuickRouteLayout { phone, tablet, web }

QuickRouteLayout quickRouteLayoutFor(double width) => switch (width) {
  < 700 => QuickRouteLayout.phone,
  < 1200 => QuickRouteLayout.tablet,
  _ => QuickRouteLayout.web,
};

const phoneLayoutMaxWidth = 700.0;
const tabletLayoutMaxWidth = 1200.0;
const shellRailThreshold = 781.0;

bool quickRouteUsesRail(double width) => width >= shellRailThreshold;

double quickRouteContentWidth(double width) =>
    width - (quickRouteUsesRail(width) ? 88.0 : 0.0);

double quickRouteShellPagePadding(double width) =>
    width >= tabletLayoutMaxWidth ? 24.0 : 16.0;

class MaxWidth extends StatelessWidget {
  const MaxWidth({super.key, required this.child, this.maxWidth = 720});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    ),
  );
}
