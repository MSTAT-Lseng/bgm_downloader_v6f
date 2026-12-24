// BgmCalendar
// Section header view displaying the weekday title above each day's grid.

import 'package:cupertino_ui/cupertino_ui.dart';

/// Section header showing the weekday name (e.g. `星期四`).
class CalendarWeekdayHeader extends StatelessWidget {
  final String title;

  const CalendarWeekdayHeader({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.bold,
          color: CupertinoColors.label.resolveFrom(context),
        ),
      ),
    );
  }
}
