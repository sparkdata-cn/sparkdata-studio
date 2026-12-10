//! A 股 15:15 自动盘后孵化调度器（常驻本机后台任务，按中国北京时间工作日幂等运行）。
//!
//! 职责边界：
//! - 仅在本地执行影子盘盘后收盘结算与 30 日孵化天数累计；
//! - 若用户已在本机配置 L1 Webhook 通道，结算推进后自动发送「仅含本地策略统计摘要」的通知（不含任何自动下单指令）；
//! - 严禁连接任何外部券商实盘通道或执行实盘委托。
use crate::server::AppState;
use chrono::{DateTime, Datelike, Duration as ChronoDuration, Timelike, Utc, Weekday};
use std::time::Duration;

/// 判定给定 UTC 时间是否处于中国北京时间（UTC+8）工作日 15:15–15:45 盘后自动结算窗口。
/// 命中时返回当日北京时间日期字符串 `YYYY-MM-DD`。
pub fn post_close_window_bj_date(utc_now: DateTime<Utc>) -> Option<String> {
    let bj = utc_now + ChronoDuration::hours(8);
    if matches!(bj.weekday(), Weekday::Sat | Weekday::Sun) {
        return None;
    }
    let minute_of_day = bj.hour() * 60 + bj.minute();
    // 15:15 = 915 分钟，15:45 = 945 分钟
    if (915..=945).contains(&minute_of_day) {
        Some(bj.format("%Y-%m-%d").to_string())
    } else {
        None
    }
}

/// 启动本机 15:15 盘后自动结算后台协程（每 60 秒轮询一次，受 SQLite `auto_close_settled_date` 幂等锁保护）。
pub fn start(state: AppState) {
    if std::env::var("SPARKDATA_DISABLE_SCHEDULER").is_ok_and(|v| v == "1") {
        return;
    }
    tokio::spawn(async move {
        let shutdown = state.lifecycle.shutdown_notify.clone();
        // 错开冷启动后 8 秒再做首次检查，不抢占首屏启动耗时
        tokio::select! {
            _ = shutdown.notified() => return,
            _ = tokio::time::sleep(Duration::from_secs(8)) => {}
        }
        let mut ticker = tokio::time::interval(Duration::from_secs(60));
        loop {
            tokio::select! {
                _ = shutdown.notified() => break,
                _ = ticker.tick() => {}
            }
            // 一旦前端关窗或进入停机冻结态，立即跳过全部外部 API 调度，确保 0 后台偷跑消耗
            if state.is_api_frozen() {
                continue;
            }
            if let Some(bj_date) = post_close_window_bj_date(Utc::now()) {
                let current = state.current();
                if current.is_api_frozen() {
                    continue;
                }
                let _ =
                    crate::studio_api::run_auto_post_close_settlement(&current, &bj_date, false)
                        .await;
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    #[test]
    fn detects_beijing_weekday_post_close_window_accurately() {
        // 2026-12-08 为周二：UTC 07:15 = 北京时间 15:15 -> 命中
        let hit_start = Utc.with_ymd_and_hms(2026, 12, 8, 7, 15, 0).unwrap();
        assert_eq!(
            post_close_window_bj_date(hit_start).as_deref(),
            Some("2026-12-08")
        );
        // UTC 07:45 = 北京时间 15:45 -> 命中
        let hit_end = Utc.with_ymd_and_hms(2026, 12, 8, 7, 45, 0).unwrap();
        assert_eq!(
            post_close_window_bj_date(hit_end).as_deref(),
            Some("2026-12-08")
        );
        // UTC 07:14 = 北京时间 15:14 -> 尚未收盘结算
        let too_early = Utc.with_ymd_and_hms(2026, 12, 8, 7, 14, 0).unwrap();
        assert!(post_close_window_bj_date(too_early).is_none());
        // UTC 07:46 = 北京时间 15:46 -> 已过结算窗口
        let too_late = Utc.with_ymd_and_hms(2026, 12, 8, 7, 46, 0).unwrap();
        assert!(post_close_window_bj_date(too_late).is_none());
        // 2026-12-12 为周六：非交易日跳过
        let weekend = Utc.with_ymd_and_hms(2026, 12, 12, 7, 20, 0).unwrap();
        assert!(post_close_window_bj_date(weekend).is_none());
    }
}
