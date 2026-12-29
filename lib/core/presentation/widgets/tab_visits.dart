import 'package:flutter/widgets.dart';

/// Tells what is on a page of the main tabs each time that page is opened
/// anew, so that its entrance can play again, as it would on a page built
/// fresh. The pages are kept alive instead, to keep their state.
class TabVisits extends InheritedWidget {
  final Listenable visits;

  const TabVisits({super.key, required this.visits, required super.child});

  /// Null outside the main tabs, for example on a pushed screen.
  static Listenable? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TabVisits>()?.visits;

  @override
  bool updateShouldNotify(TabVisits old) => old.visits != visits;
}
