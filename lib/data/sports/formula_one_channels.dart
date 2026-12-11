import 'formula_one_schedule.dart';

bool matchesFormulaOneBroadcast(
  FormulaOneWeekend weekend,
  FormulaOneSession session,
  Map row,
  DateTime now,
) {
  final kickoff = session.start;
  final start = DateTime.tryParse(row['StartDate']?.toString() ?? '');
  final end = DateTime.tryParse(row['EndDate']?.toString() ?? '');
  if (kickoff == null ||
      start == null ||
      end == null ||
      start.isAfter(now) ||
      !end.isAfter(now) ||
      row['IsRepeat'] == true ||
      start.difference(kickoff).abs() > const Duration(minutes: 45)) {
    return false;
  }
  final title =
      ' ${_words([row['Name'], row['EpisodeTitle']].whereType<String>().join(' '))} ';
  if (!title.contains(' formula 1 ') && !title.contains(' f1 ')) return false;
  if (!title.contains(' ${_words(weekend.name)} ')) return false;
  if (RegExp(r'\b(?:replay|highlights|preview|pre race|post race|reaction)\b')
      .hasMatch(title)) {
    return false;
  }
  final qualifying = RegExp(r'\bqualifying\b');
  final sprintQualifying = RegExp(r'\b(?:sprint qualifying|sprint shootout)\b');
  final sprint = RegExp(r'\bsprint\b');
  final practice = RegExp(r'\b(?:practice|fp[123])\b');
  return switch (session.type) {
    FormulaOneSessionType.practiceOne => RegExp(
      r'\b(?:practice (?:1|one)|fp1)\b',
    ).hasMatch(title),
    FormulaOneSessionType.practiceTwo => RegExp(
      r'\b(?:practice (?:2|two)|fp2)\b',
    ).hasMatch(title),
    FormulaOneSessionType.practiceThree => RegExp(
      r'\b(?:practice (?:3|three)|fp3)\b',
    ).hasMatch(title),
    FormulaOneSessionType.sprintQualifying => sprintQualifying.hasMatch(title),
    FormulaOneSessionType.sprint =>
      sprint.hasMatch(title) && !sprintQualifying.hasMatch(title),
    FormulaOneSessionType.qualifying =>
      qualifying.hasMatch(title) && !sprint.hasMatch(title),
    FormulaOneSessionType.race =>
      RegExp(r'\brace\b').hasMatch(title) &&
          !sprint.hasMatch(title) &&
          !qualifying.hasMatch(title) &&
          !practice.hasMatch(title),
  };
}

String _words(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
