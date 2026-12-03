import 'package:flutter/widgets.dart';

enum QuickRouteLayout { phone, tablet, web }

QuickRouteLayout quickRouteLayoutFor(double width) => switch (width) {
  < 700 => QuickRouteLayout.phone,
  < 1200 => QuickRouteLayout.tablet,
  _ => QuickRouteLayout.web,
};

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
