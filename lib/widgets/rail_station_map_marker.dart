import 'package:flutter/material.dart';

class RailStationMapMarker extends StatelessWidget {
  const RailStationMapMarker({required this.name, super.key});

  final String name;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$name LRT station, listed in historical transit data',
    child: Tooltip(
      message: name,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF7A1226),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 4)],
        ),
        alignment: Alignment.center,
        child: const Icon(Icons.train, color: Colors.white, size: 14),
      ),
    ),
  );
}

class RailStationMapLegend extends StatelessWidget {
  const RailStationMapLegend({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      margin: const EdgeInsets.all(8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 4)],
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.train, color: Color(0xFF7A1226), size: 16),
          SizedBox(width: 6),
          Text(
            'LRT stations · historical Manila subset',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
  );
}
