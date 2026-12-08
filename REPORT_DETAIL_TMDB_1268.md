# 鸿蒙视界详情页 TMDB 优化报告（2026-12-08）

分支：`fanqie-detail-tmdb-1268`  
Worktree：`~/workspace/hongmeng_fanqie_base/detail_tmdb_wt`  
基线：`origin/main` 8785727（12.67）  
状态：本地分支，未推仓、未改活树、未构建发布。

## 与参考截图的差距审计（改前）

1. 顶部内联播放器已有，选集点按页内起播；播放器控件沿用现壳。
2. 海报、标题、分类标签、集数、站源、加入追剧/一起看已有；缺年份/地区胶囊与 TMDB 评分徽标，简介在选集下方而非海报旁。
3. TMDB 只用于选集集剧照第二档，且只在有目录时按剧名查 TV；评分、简介、海报/背景、演员、集标题、集时长没有进入详情页，电影也不补。
4. 选集已有剧照瓦片三档兜底，但为纵向网格；卡上只有站内集名与状态，没有 TMDB 集标题/时长；倒序只在多段时出现，没有方块/列表切换，当前集不是参考图红框。
5. 演员只有番号/站字段合并行与简介区演员行；没有 TMDB 演员阵容区（头像+名字+角色）。
6. 操作行现壳只有加入追剧/一起看；搜索、下载、日历、更多在该页没有已接线动作，本批不摆假按钮。
7. 成人/番号内容此前没有在 TMDB 集剧照查询前显式排除；本批已加门禁。

## 本批实现

- 新增 `lib/services/tmdb_detail_fill.dart`：复用网盘刮削 `TmdbConfig`/`TmdbService` 与其 SharedPreferences 本地缓存；key 只走既有设置，不硬编码第三方公用 key。无 key、成人/番号、匹配不到、无效 key、超时/断网均回 null，详情照常。
- 匹配按片名 + 年份 + 类型（分类提示优先，其次集数推断 TV/movie）；只补缺失字段：简介、海报、背景/剧照池、年份/地区、评分、演员、集剧照/集标题/集时长。站内已有简介/封面/剧照优先。
- `lib/tmdb/tmdb_metadata.dart` 扩地区、类型、集时长解析与缓存 JSON 兼容。
- 详情页头区加年份/地区胶囊与 `TMDB x.x` 评分徽标；简介缺失时 TMDB 回填，沿用现有展开/收起；TMDB 演员阵容横滚区（头像+名字+角色），无数据不画，并避免与头区/简介演员重复。
- 选集剧照改横向滚动大卡：横版剧照 + `第N集 · 集标题` + `时长 · 第N集`，当前集红框红字；正序/倒序、方块/列表切换常驻选集区，方块偏好与既有设置开关共用。无 TMDB 集图时仍走原三档兜底/集名小格。
- 页面新增 `tmdbDetailLoader` 测试/预览注入缝，生产走真服务。

## 改动文件

- `lib/services/tmdb_detail_fill.dart`（新增）
- `lib/tmdb/tmdb_metadata.dart`
- `lib/pages/series_detail_page.dart`
- `lib/widgets/series_detail/series_detail_episodes.dart`
- `lib/widgets/series_detail/series_detail_episode_stills.dart`
- `test/tmdb_detail_fill_test.dart`（新增）
- `test/series_detail_episode_stills_test.dart`（横滚懒加载断言更新）

## 验证

- `flutter analyze` 目标 5 文件：仅 3 条既有 material deprecated info。
- 新增 `test/tmdb_detail_fill_test.dart` 4 项全过（无 key/成人/失败降级、年份类型匹配、缓存二次不重刮、选集横滚卡与切换、页面胶囊/评分/简介/演员阵容）。
- 既有 `series_detail_episode_stills_test.dart` + `series_detail_episodes_quality_test.dart` 全过。
- `series_detail_film_test.dart` 全文件 9 过 3 挂；同基线 origin/main 全文件同为 9 过 3 挂（选集点按、番号演员行、预览 pumpAndSettle），零新增失败；其中选集点按与预览单跑在本批均过，属顺序/时序脆弱。

## 未验项

- 真机视觉与横滚手感、不同站详情字段形态。
- TMDB 真网匹配率（需用户在既有设置填 key 后真机验；本批未使用转帖公用 key）。
- 多季剧集号对齐、电影单集、站内集名非标准写法时的集标题/剧照命中率。
- 搜索/下载/日历/更多圆形操作行未新增：现页无已接线动作，避免假按钮；要照参考图补齐需另行接线。
