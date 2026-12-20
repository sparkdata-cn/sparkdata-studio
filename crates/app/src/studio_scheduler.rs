//! A 股 15:15 自动盘后结算与错峰开机补算调度器（常驻本机后台任务，按中国北京时间工作日幂等运行）。
//!
//! 职责边界：
//! - 在本地串行互斥锁保护下推进 30 日盘后孵化并联动执行本地影子模拟盘真信号调仓；
//! - 若应用错过 15:15 窗口，次日开机稳定 12 秒后自动补算最近已收盘工作日（受单日幂等锁与关窗冻结保护，0 后台偷跑）；
//! - 若用户已在本机配置 Webhook 通道，结算推进后自动发送「仅含本地策略统计与脱敏模拟调仓参考」的通知（不含任何自动下单指令）；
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

/// 计算给定 UTC 时刻对应的最近一个「已收盘北京时间工作日」日期（`YYYY-MM-DD`），用于错峰开机补算。
/// - 北京时间工作日 `>= 15:15`：返回当日；
/// - 北京时间工作日 `< 15:15`：回退至上一个工作日（周一早间回退至上周五）；
/// - 周六/周日：回退至上周五。
pub fn latest_closed_bj_weekday(utc_now: DateTime<Utc>) -> String {
    let bj = utc_now + ChronoDuration::hours(8);
    let mut date = bj.date_naive();
    let minute_of_day = bj.hour() * 60 + bj.minute();
    match date.weekday() {
        Weekday::Sat => date -= ChronoDuration::days(1),
        Weekday::Sun => date -= ChronoDuration::days(2),
        _ if minute_of_day < 915 => {
            date -= ChronoDuration::days(1);
            while matches!(date.weekday(), Weekday::Sat | Weekday::Sun) {
                date -= ChronoDuration::days(1);
            }
        }
        _ => {}
    }
    date.format("%Y-%m-%d").to_string()
}

/// 判定给定 UTC 时间是否已超过北京时间当日 15:45 兜底窗口（或已过该目标日）。
pub fn past_post_close_retry_cutoff(utc_now: DateTime<Utc>, target_bj_date: &str) -> bool {
    let bj = utc_now + ChronoDuration::hours(8);
    let today_str = bj.format("%Y-%m-%d").to_string();
    if today_str.as_str() > target_bj_date {
        return true;
    }
    if today_str.as_str() < target_bj_date {
        return false;
    }
    let minute_of_day = bj.hour() * 60 + bj.minute();
    minute_of_day >= 945
}

/// 启动本机 15:15 盘后自动结算与错峰开机补算后台协程（每 60 秒轮询一次，受 SQLite `auto_close_settled_date` 幂等锁与进程串行锁保护）。
pub fn start(state: AppState) {
    if std::env::var("SPARKDATA_DISABLE_SCHEDULER").is_ok_and(|v| v == "1") {
        return;
    }
    tokio::spawn(async move {
        let shutdown = state.lifecycle.shutdown_notify.clone();
        // 冷启动错峰 12 秒再执行首次开机补算检查，不抢占首屏启动耗时
        tokio::select! {
            _ = shutdown.notified() => return,
            _ = tokio::time::sleep(Duration::from_secs(12)) => {}
        }
        // 冷启动开机错峰补算：若用户错过最近已收盘工作日的 15:15 窗口，启动稳定后补算一次
        if !state.is_api_frozen() {
            let current = state.current();
            if !current.is_api_frozen() {
                let now = Utc::now();
                let target_date = latest_closed_bj_weekday(now);
                let is_live_window = post_close_window_bj_date(now).is_some();
                let trigger = if is_live_window {
                    "auto_post_close"
                } else {
                    "catchup"
                };
                let _ = crate::studio_api::run_auto_post_close_settlement_with_trigger(
                    &current,
                    &target_date,
                    false,
                    trigger,
                )
                .await;
            }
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
            let now = Utc::now();
            let current = state.current();
            if current.is_api_frozen() {
                continue;
            }
            if let Some(bj_date) = post_close_window_bj_date(now) {
                let _ = crate::studio_api::run_auto_post_close_settlement_with_trigger(
                    &current,
                    &bj_date,
                    false,
                    "auto_post_close",
                )
                .await;
            } else {
                let latest_closed = latest_closed_bj_weekday(now);
                let _ = crate::studio_api::run_auto_post_close_settlement_with_trigger(
                    &current,
                    &latest_closed,
                    false,
                    "catchup",
                )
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

    #[test]
    fn computes_latest_closed_weekday_for_catchup() {
        // 2026-12-07 周一北京时间 10:00（UTC 02:00）-> 回退至上周五 2026-12-04
        let mon_am = Utc.with_ymd_and_hms(2026, 12, 7, 2, 0, 0).unwrap();
        assert_eq!(latest_closed_bj_weekday(mon_am), "2026-12-04");
        // 周一北京时间 16:00（UTC 08:00）-> 当日 2026-12-07
        let mon_pm = Utc.with_ymd_and_hms(2026, 12, 7, 8, 0, 0).unwrap();
        assert_eq!(latest_closed_bj_weekday(mon_pm), "2026-12-07");
        // 周日北京时间 20:00（UTC 12:00）-> 上周五 2026-12-11
        let sun_pm = Utc.with_ymd_and_hms(2026, 12, 13, 12, 0, 0).unwrap();
        assert_eq!(latest_closed_bj_weekday(sun_pm), "2026-12-11");
    }
}
