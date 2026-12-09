/// Distinct-lead counts for the calling funnel — mirrors the backend's `DashboardFunnelOut`.
class PipelineFunnel {
  const PipelineFunnel({
    required this.allocated,
    required this.called,
    required this.connected,
    required this.interested,
    required this.converted,
    required this.notInterested,
  });

  factory PipelineFunnel.fromJson(Map<String, dynamic> json) => PipelineFunnel(
    allocated: json['allocated'] as int? ?? 0,
    called: json['called'] as int? ?? 0,
    connected: json['connected'] as int? ?? 0,
    interested: json['interested'] as int? ?? 0,
    converted: json['converted'] as int? ?? 0,
    notInterested: json['not_interested'] as int? ?? 0,
  );

  static const empty = PipelineFunnel(allocated: 0, called: 0, connected: 0, interested: 0, converted: 0, notInterested: 0);

  final int allocated;
  final int called;
  final int connected;
  final int interested;
  final int converted;
  final int notInterested;

  /// The six stages as drawn on Home (Not interested sits above Interested), with each one's share of [allocated] as a whole percentage.
  List<FunnelStage> get stages => [
    FunnelStage('Allocated', allocated, allocated),
    FunnelStage('Called', called, allocated),
    FunnelStage('Connected', connected, allocated),
    FunnelStage('Not interested', notInterested, allocated),
    FunnelStage('Interested', interested, allocated),
    FunnelStage('Converted', converted, allocated),
  ];
}

class FunnelStage {
  const FunnelStage(this.label, this.count, this.total);

  final String label;
  final int count;
  final int total;

  int get percent => total > 0 ? (count * 100 / total).round() : 0;
}
