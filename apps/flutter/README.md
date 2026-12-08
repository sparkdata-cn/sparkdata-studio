# SparkData Studio Flutter 工作台前端

统一 Dart/Flutter 代码库用于 Web（编译期内嵌进单二进制 Rust 服务）与桌面端。前端仅通过同源 HTTP JSON 访问本机 Rust 引擎，绝不直接持有任何 SparkData API Key、大模型密钥或券商凭据。

- **9 大页面工作台（`lib/pages/`）**：总控台（`overview_page.dart`）、数据枢纽（`data_hub_page.dart`）、AI 策略研究室（`ai_lab_page.dart` + `ai_lab/*`）、策略资产库（`strategy_library_page.dart`）、风控中心（`risk_center_page.dart`）、交易执行与账本（`execution_ledger_page.dart`）、社区卡牌库（`community_cards_page.dart`）、投研部（`research_dept_page.dart`）、模型与数据源设置（`settings_page.dart`）。
- **状态与视觉底座**：`lib/state/studio_store.dart`（单一状态中心）、`lib/theme/studio_theme.dart`（暖纸浅 / 深空蓝双主题与涨跌色解耦）、`lib/widgets/`（`studio_shell.dart`、`studio_charts.dart`、`studio_fx.dart`、`share_card_exporter.dart`）。
- **本地验证**：在 `apps/flutter/` 运行 `flutter analyze`、`flutter test` 与 `flutter build web --release --no-web-resources-cdn`。
