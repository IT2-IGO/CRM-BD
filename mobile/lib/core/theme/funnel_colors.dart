import 'package:flutter/material.dart';

/// The six sales-funnel stages and their colours — shared by the Home funnel and the Pipeline board so a
/// stage looks the same in both (the board uses the lighter tint of the same colour).
class FunnelColors {
  FunnelColors._();

  static const List<String> stageNames = ['Allocated', 'Called', 'Connected', 'Interested', 'Converted', 'Not interested'];

  static const List<Color> stageColors = [
    Color(0xFF7B2FBE), // Allocated – purple
    Color(0xFFE5B81A), // Called – yellow
    Color(0xFF16907F), // Connected – teal
    Color(0xFFD2691E), // Interested – orange
    Color(0xFF2E9E4F), // Converted – green
    Color(0xFF3B6FD4), // Not interested – blue
  ];

  /// Position of a status in the funnel, by its name (case-insensitive); null when it is not a funnel stage.
  static int? indexOfName(String name) {
    final key = name.trim().toLowerCase();
    for (var i = 0; i < stageNames.length; i++) {
      if (stageNames[i].toLowerCase() == key) return i;
    }
    return null;
  }

  static Color colorAt(int index) => stageColors[index.clamp(0, stageColors.length - 1)];

  /// The pale version of a stage colour, used for the Pipeline column backgrounds and headers.
  static Color lightOf(Color color, [double amount = 0.84]) => Color.lerp(color, Colors.white, amount)!;
}
