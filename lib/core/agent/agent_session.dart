/// Structured events describing what the agent is doing. One stream feeds the
/// Live Agent screen, the floating orb, task history and the web dashboard.
enum AgentPhase {
  idle,
  thinking,
  waitingApproval,
  runningTool,
  paused,
  done,
  failed,
  cancelled,
}

enum AgentEventKind {
  started,
  thinking,
  skillSelected,
  toolInvoked,
  approvalRequired,
  toolCompleted,
  paused,
  resumed,
  cancelled,
  completed,
  failed,
  steered,
  planned,
}

class AgentBusEvent {
  AgentBusEvent(
    this.kind, {
    this.detail = '',
    this.tool,
    this.skill,
    this.ok,
    DateTime? time,
  }) : time = time ?? DateTime.now();
  final AgentEventKind kind;
  final String detail;
  final String? tool;
  final String? skill;
  final bool? ok;
  final DateTime time;
}

class AgentSessionState {
  const AgentSessionState({
    this.phase = AgentPhase.idle,
    this.task = '',
    this.tool,
    this.skill,
    this.events = const [],
    this.steps = 0,
  });
  final AgentPhase phase;
  final String task;
  final String? tool;
  final String? skill;
  final int steps;
  final List<AgentBusEvent> events;

  bool get active =>
      phase == AgentPhase.thinking ||
      phase == AgentPhase.runningTool ||
      phase == AgentPhase.waitingApproval ||
      phase == AgentPhase.paused;

  AgentSessionState copy({
    AgentPhase? phase,
    String? task,
    String? tool,
    String? skill,
    bool clearTool = false,
    List<AgentBusEvent>? events,
    int? steps,
  }) => AgentSessionState(
    phase: phase ?? this.phase,
    task: task ?? this.task,
    tool: clearTool ? null : (tool ?? this.tool),
    skill: clearTool ? null : (skill ?? this.skill),
    events: events ?? this.events,
    steps: steps ?? this.steps,
  );

  String get label => switch (phase) {
    AgentPhase.idle => 'Idle',
    AgentPhase.thinking => 'Thinking…',
    AgentPhase.waitingApproval => 'Waiting for your approval',
    AgentPhase.runningTool => 'Running ${tool ?? 'a tool'}',
    AgentPhase.paused => 'Paused',
    AgentPhase.done => 'Done',
    AgentPhase.failed => 'Failed',
    AgentPhase.cancelled => 'Stopped',
  };
}
