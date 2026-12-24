// BgmCalendar
// Entry page for the calendar tab, displaying weekly broadcast cards
// ordered starting from the current system weekday.
// TODO: Replace the placeholder with the calendar UI.

import 'package:material_ui/material_ui.dart';

class CalendarPage extends StatelessWidget {
  const CalendarPage({super.key});

  @override
  Widget build(BuildContext context) {
    // Material supplies the ambient text style. Without it Text falls back to
    // the red monospace error style (48px, w900, yellow double underline).
    return const Material(
      type: MaterialType.transparency,
      child: Center(child: Text('日历')),
    );
  }
}
