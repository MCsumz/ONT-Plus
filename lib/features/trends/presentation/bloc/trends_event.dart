part of 'trends_bloc.dart';

abstract class TrendsEvent extends Equatable {
  const TrendsEvent();

  @override
  List<Object?> get props => [];
}

class LoadTrendsEvent extends TrendsEvent {
  /// Window for the calorie and macro trends, in days (7, 30 or 90). The
  /// on-track streak is always the most recent 7 days within the window.
  final int rangeDays;

  /// Keeps what is shown, no spinner, until the new figures are in; for a
  /// refresh the user did not ask for.
  final bool quiet;

  const LoadTrendsEvent({this.rangeDays = 7, this.quiet = false});

  @override
  List<Object?> get props => [rangeDays, quiet];
}

/// Reloads with the range of the last [LoadTrendsEvent]. For callers outside
/// the page that changed something Trends reads — a goal, a setting, a
/// weight entry. Does nothing before the page's first load, which reads
/// fresh data anyway.
class RefreshTrendsEvent extends TrendsEvent {
  /// See [LoadTrendsEvent.quiet]: opening the Trends tab refreshes quietly,
  /// so entries logged meanwhile show without a loading flash.
  final bool quiet;

  const RefreshTrendsEvent({this.quiet = false});

  @override
  List<Object?> get props => [quiet];
}
