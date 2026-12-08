import 'actress_models.dart';

/// 女优排名有效作品数：入库数与名册提示取大（同步未完时
/// worksCount 可能为 0，名册数更接近真实热度）。
int actressEffectiveWorks(ActressPerson person) =>
    person.worksCount > person.rosterWorks
    ? person.worksCount
    : person.rosterWorks;

/// 女优排名（纯函数，可单测）：按有效作品数降序，同数按
/// 名字稳定排序，只留本地库条目（localId>0，点卡进作品网格
/// 页要本地 id），截前 [limit] 位。只读排序，不写库。
List<ActressPerson> rankActresses(
  List<ActressPerson> persons, {
  int limit = 12,
}) {
  final ranked = [
    for (final person in persons)
      if (person.localId > 0) person,
  ];
  ranked.sort((a, b) {
    final byWorks = actressEffectiveWorks(
      b,
    ).compareTo(actressEffectiveWorks(a));
    if (byWorks != 0) return byWorks;
    return a.displayName.compareTo(b.displayName);
  });
  return ranked.take(limit).toList();
}
