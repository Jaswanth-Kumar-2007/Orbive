/// Coarse classification of a user request, used to pick a preferred model.
enum TaskKind {
  quick('Quick commands', 'Short, simple requests'),
  general('General conversation', 'Everything else'),
  planning('Complex planning', 'Long or multi-step requests'),
  summarize('Summaries', 'Summarise messages, mail, pages'),
  research('Research', 'Compare, look into, find out');

  const TaskKind(this.label, this.hint);
  final String label;
  final String hint;
}

TaskKind classifyTask(String text) {
  final t = text.toLowerCase().trim();
  final words = t.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  if (RegExp(r'\b(summari[sz]e|summary|tl;?dr|recap)\b').hasMatch(t))
    return TaskKind.summarize;
  if (RegExp(
    r'\b(research|compare|look into|find out|latest news|pros and cons)\b',
  ).hasMatch(t))
    return TaskKind.research;
  final steps = RegExp(
    r'\b(and then|then|after that|afterwards|first|next)\b',
  ).allMatches(t).length;
  if (words > 28 || steps >= 2 || t.contains('plan ')) return TaskKind.planning;
  if (words <= 6) return TaskKind.quick;
  return TaskKind.general;
}
