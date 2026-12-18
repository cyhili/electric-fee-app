# 记账 App（electric_fee_app）

个人收支记账 Android 应用，Flutter 原生实现。本地 SQLite 存储，支持同一局域网内多台设备之间自动发现与数据同步，不依赖服务器。

## 功能

- 收支记录：金额、日期、类型（收入/支出）、状态、备注
- 首页汇总：收入合计、支出合计、净额，按时间倒序列表
- 核销（write-off）：把一批记录归档为一次结算，保留收入/支出/净额统计
- 数据同步：UDP 广播发现同网段设备（端口 8888），按 `sync_id` + `updated_at` 做增量合并，软删除用 `deleted` 标记

数据库结构见 `lib/database.dart`（version 3，`records` 与 `write_offs` 两张表，均有 `sync_id`/`updated_at`/`deleted` 同步字段）。

## 目录结构

```
lib/
  main.dart      页面与交互（首页、记录增删改、汇总、核销）
  database.dart  SQLite 建表/迁移与增删改查
  sync.dart      局域网设备发现与增量同步
android/          Android 工程（包名 com.example.electricfee.electric_fee_app，v1.0.0+1）
release/          已编译的 release APK
pubspec.yaml      依赖：sqflite、path_provider
```

## 直接安装

`release/electric-fee-app-1.0.0-arm64.apk`（7.4 MB，Android arm64，已混淆并剥离调试符号）。

## 自行编译

```bash
flutter pub get
flutter build apk --release --target-platform android-arm64
```

产物：`build/app/outputs/flutter-apk/app-release.apk`

构建环境参考：Flutter 3.44.8、JDK 17、Android SDK（compileSdk 由 Flutter 模板决定）。

## 说明

- 同步为纯局域网 P2P，无云端；需要两端在同一 Wi-Fi 下并允许组播（`CHANGE_WIFI_MULTICAST_STATE`）。
- 应用内数据仅存于本机 `getApplicationDocumentsDirectory()/electric_fee.db`，卸载即清除，重要数据请自行备份。
- 这是对早期 Python/Flet 版本（`electric_fee_app`）的 Flutter 重写，安装包体积从 133 MB 降到 7.4 MB。
