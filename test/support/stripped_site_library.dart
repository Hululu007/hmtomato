import 'dart:io';

/// 随包站点库资产路径。
const String bundledSiteLibraryAssetPath =
    'assets/site_library/site_library.sql.gz';

/// 2026-12-08 用户令：影视区站点整批剥离到插件市场，随包不再带站点库。
///
/// 依赖「真资产」的设备态 / 性能用例在没有资产时整组跳过——这些用例验的
/// 就是随包库的解析与装载，资产不在时跑起来只会读文件失败，跳过比让它红
/// 更诚实（插件包那条路另有 sitemod 安装测试覆盖）。
bool get hasBundledSiteLibrary =>
    File(bundledSiteLibraryAssetPath).existsSync();

/// 没有随包资产时给用例的跳过理由。
const String strippedLibrarySkipReason = '站点库已剥离到插件市场（影视站点合集），随包无资产';
