use crate::{config, error::AppError};
use rusqlite::Connection;
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::{
    fs,
    path::Path,
    sync::{Arc, Mutex},
    time::Duration,
};

pub fn hash(value: &[u8]) -> String {
    format!("{:x}", Sha256::digest(value))
}
pub fn failure() -> AppError {
    AppError::unavailable(
        "runtime_storage_failed",
        "本机资料记录暂时无法读取，请保留文件并检查磁盘",
    )
}
pub struct Store {
    connection: Mutex<Connection>,
}
impl Store {
    pub fn open(root: &Path) -> Result<Arc<Self>, String> {
        config::private_dir(root)?;
        let path = root.join("runtime.sqlite3");
        if fs::symlink_metadata(&path).is_ok_and(|m| !m.is_file()) {
            return Err("runtime database must be a regular file".into());
        }
        let mut options = fs::OpenOptions::new();
        options.create(true).write(true).truncate(false);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        options
            .open(&path)
            .map_err(|_| "cannot protect runtime database")?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600))
                .map_err(|_| "cannot protect runtime database")?;
        }
        crate::agent_memory::register()?;
        let db = Connection::open(&path).map_err(|_| "cannot open runtime database")?;
        db.busy_timeout(Duration::from_secs(3))
            .map_err(|_| "cannot set database timeout")?;
        let version: i64 = db
            .pragma_query_value(None, "user_version", |r| r.get(0))
            .map_err(|_| "cannot read runtime schema version")?;
        if version > 9 {
            return Err("runtime schema is newer than this application".into());
        }
        db.execute_batch("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;
          CREATE TABLE IF NOT EXISTS cache(scope TEXT NOT NULL,key TEXT NOT NULL,dataset TEXT NOT NULL,body TEXT NOT NULL,digest TEXT NOT NULL,expires INTEGER NOT NULL,created INTEGER NOT NULL,bytes INTEGER NOT NULL,PRIMARY KEY(scope,key));
          CREATE INDEX IF NOT EXISTS cache_age ON cache(created);
          CREATE TABLE IF NOT EXISTS observations(scope TEXT NOT NULL,dataset TEXT NOT NULL,network_calls INTEGER NOT NULL DEFAULT 0,cache_hits INTEGER NOT NULL DEFAULT 0,errors INTEGER NOT NULL DEFAULT 0,last_status TEXT,last_success TEXT,last_error TEXT,request_id TEXT,rows INTEGER,receipt TEXT,PRIMARY KEY(scope,dataset));
          CREATE TABLE IF NOT EXISTS failures(scope TEXT NOT NULL,key TEXT NOT NULL,until INTEGER NOT NULL,code TEXT NOT NULL,status INTEGER NOT NULL,PRIMARY KEY(scope,key));
          CREATE TABLE IF NOT EXISTS jobs(id TEXT PRIMARY KEY,kind TEXT NOT NULL,target TEXT NOT NULL,status TEXT NOT NULL,body TEXT NOT NULL,created TEXT NOT NULL,updated TEXT NOT NULL);
          CREATE INDEX IF NOT EXISTS job_order ON jobs(status,created);
          CREATE UNIQUE INDEX IF NOT EXISTS job_active ON jobs(kind,target) WHERE status IN ('queued','running','pausing');
          CREATE TABLE IF NOT EXISTS watch_rules(id TEXT PRIMARY KEY,body TEXT NOT NULL,state TEXT NOT NULL,revision INTEGER NOT NULL);
          CREATE TABLE IF NOT EXISTS watch_events(id TEXT PRIMARY KEY,rule_id TEXT NOT NULL,body TEXT NOT NULL,created TEXT NOT NULL,delivery TEXT NOT NULL,binding TEXT);
          CREATE INDEX IF NOT EXISTS watch_event_order ON watch_events(created);
          CREATE TABLE IF NOT EXISTS agent_seen(id TEXT PRIMARY KEY,scope TEXT NOT NULL,created TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS agent_inbox(id TEXT PRIMARY KEY,scope TEXT NOT NULL,binding TEXT,channel TEXT NOT NULL,text TEXT NOT NULL,status TEXT NOT NULL,reply TEXT,trace TEXT NOT NULL DEFAULT '[]',created TEXT NOT NULL,updated TEXT NOT NULL);
          CREATE INDEX IF NOT EXISTS agent_inbox_order ON agent_inbox(status,created);
          INSERT OR IGNORE INTO agent_seen SELECT id,scope,created FROM agent_inbox;
          CREATE TABLE IF NOT EXISTS agent_rule_owners(rule_id TEXT PRIMARY KEY,scope TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS agent_pending(code TEXT PRIMARY KEY,scope TEXT NOT NULL,source_id TEXT NOT NULL,body TEXT NOT NULL,status TEXT NOT NULL,expires TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS review_plans(id TEXT PRIMARY KEY,scope TEXT NOT NULL,body TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS agent_files(id TEXT PRIMARY KEY,scope TEXT NOT NULL,source TEXT NOT NULL,name TEXT NOT NULL,mime TEXT NOT NULL,kind TEXT NOT NULL,bytes BLOB NOT NULL,parsed TEXT NOT NULL,digest TEXT NOT NULL,created TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS agent_message_files(message_id TEXT NOT NULL,file_id TEXT NOT NULL,scope TEXT NOT NULL,PRIMARY KEY(message_id,file_id));
          CREATE TABLE IF NOT EXISTS agent_app_pending(code TEXT PRIMARY KEY,scope TEXT NOT NULL,source_id TEXT NOT NULL,body TEXT NOT NULL,label TEXT NOT NULL,status TEXT NOT NULL,expires TEXT NOT NULL,result TEXT);
          CREATE TABLE IF NOT EXISTS agent_context(scope TEXT PRIMARY KEY,cutoff TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS agent_memories(id INTEGER PRIMARY KEY AUTOINCREMENT,scope TEXT NOT NULL,memory_key TEXT NOT NULL UNIQUE,text TEXT NOT NULL,source TEXT NOT NULL,created TEXT NOT NULL,model TEXT NOT NULL);
          CREATE INDEX IF NOT EXISTS agent_memory_scope ON agent_memories(scope);
          CREATE VIRTUAL TABLE IF NOT EXISTS agent_memory_fts USING fts5(tokens);
          CREATE TABLE IF NOT EXISTS studio_kv(key TEXT PRIMARY KEY, value_json TEXT NOT NULL, updated_at TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS symbol_pool(symbol TEXT PRIMARY KEY, name TEXT NOT NULL, category TEXT NOT NULL, source TEXT NOT NULL, price TEXT NOT NULL, chg TEXT NOT NULL, is_neg INTEGER NOT NULL DEFAULT 0, added_at TEXT NOT NULL, price_basis TEXT NOT NULL DEFAULT '', price_as_of TEXT NOT NULL DEFAULT '', in_pool INTEGER NOT NULL DEFAULT 1);
          CREATE TABLE IF NOT EXISTS market_profiles(id TEXT PRIMARY KEY, body_json TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 0);
          CREATE TABLE IF NOT EXISTS llm_providers(id TEXT PRIMARY KEY, body_json TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0);
          CREATE TABLE IF NOT EXISTS research_experts(id TEXT PRIMARY KEY, body_json TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0);
          CREATE TABLE IF NOT EXISTS research_reports(symbol TEXT PRIMARY KEY, body_json TEXT NOT NULL, synced_at TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS research_report_history(id TEXT PRIMARY KEY, symbol TEXT NOT NULL, synced_at TEXT NOT NULL, market_session TEXT NOT NULL, price TEXT NOT NULL, chg TEXT NOT NULL, engine_mode TEXT NOT NULL, body_json TEXT NOT NULL);
          CREATE INDEX IF NOT EXISTS research_report_history_sym ON research_report_history(symbol, synced_at DESC);
          CREATE TABLE IF NOT EXISTS strategy_cards(id TEXT PRIMARY KEY, body_json TEXT NOT NULL, created_at TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS backtest_runs(id TEXT PRIMARY KEY, strategy_id TEXT NOT NULL, symbol TEXT NOT NULL, result_json TEXT NOT NULL, created_at TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS risk_modules(id TEXT PRIMARY KEY, body_json TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0);
          CREATE TABLE IF NOT EXISTS shadow_positions(symbol TEXT PRIMARY KEY, body_json TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS shadow_orders(id TEXT PRIMARY KEY, body_json TEXT NOT NULL, created_at TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS attribution_logs(id TEXT PRIMARY KEY, body_json TEXT NOT NULL, created_at TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS export_history(id TEXT PRIMARY KEY, body_json TEXT NOT NULL, created_at TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS studio_bounded_jobs(id TEXT PRIMARY KEY, symbol TEXT NOT NULL, status TEXT NOT NULL, body_json TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
          CREATE INDEX IF NOT EXISTS studio_bounded_jobs_status ON studio_bounded_jobs(status, updated_at);
          CREATE TABLE IF NOT EXISTS strategy_trial_ledger(scope_key TEXT PRIMARY KEY, trial_count INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL);
          CREATE TABLE IF NOT EXISTS trading_constitution(id TEXT PRIMARY KEY, body_json TEXT NOT NULL, updated_at TEXT NOT NULL);
          DELETE FROM jobs WHERE kind='bounded_research';

          ").map_err(|_| "cannot initialize runtime database")?;
        #[cfg(feature = "vector-memory")]
        db.execute_batch(
            "CREATE VIRTUAL TABLE IF NOT EXISTS agent_vectors USING vec0(scope TEXT PARTITION KEY,embedding FLOAT[512] distance_metric=cosine);",
        )
        .map_err(|_| "cannot initialize local vector table")?;
        let columns = {
            let mut s = db
                .prepare("PRAGMA table_info(observations)")
                .map_err(|_| "cannot inspect runtime schema")?;
            s.query_map([], |r| r.get::<_, String>(1))
                .map_err(|_| "cannot inspect runtime schema")?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|_| "cannot inspect runtime schema")?
        };
        if !columns.iter().any(|c| c == "receipt") {
            db.execute_batch("ALTER TABLE observations ADD COLUMN receipt TEXT;")
                .map_err(|_| "cannot upgrade runtime schema")?;
        }
        let pool_columns = {
            let mut s = db
                .prepare("PRAGMA table_info(symbol_pool)")
                .map_err(|_| "cannot inspect symbol_pool schema")?;
            s.query_map([], |r| r.get::<_, String>(1))
                .map_err(|_| "cannot inspect symbol_pool schema")?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|_| "cannot inspect symbol_pool schema")?
        };
        if !pool_columns.iter().any(|c| c == "price_basis") {
            db.execute_batch(
                "ALTER TABLE symbol_pool ADD COLUMN price_basis TEXT NOT NULL DEFAULT '';",
            )
            .map_err(|_| "cannot upgrade symbol_pool price_basis column")?;
        }
        if !pool_columns.iter().any(|c| c == "price_as_of") {
            db.execute_batch(
                "ALTER TABLE symbol_pool ADD COLUMN price_as_of TEXT NOT NULL DEFAULT '';",
            )
            .map_err(|_| "cannot upgrade symbol_pool price_as_of column")?;
        }
        if !pool_columns.iter().any(|c| c == "in_pool") {
            db.execute_batch(
                "ALTER TABLE symbol_pool ADD COLUMN in_pool INTEGER NOT NULL DEFAULT 1;",
            )
            .map_err(|_| "cannot upgrade symbol_pool in_pool column")?;
        }
        db.pragma_update(None, "user_version", 9)
            .map_err(|_| "cannot record runtime schema version")?;
        let integrity: String = db
            .query_row("PRAGMA quick_check(1)", [], |r| r.get(0))
            .map_err(|_| "runtime database is corrupt")?;
        if integrity != "ok" {
            return Err("runtime database is corrupt; retain the file for recovery".into());
        }
        // WAL边车与数据库同样只允许当前用户读取。
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            for suffix in ["-wal", "-shm"] {
                let p = root.join(format!("runtime.sqlite3{suffix}"));
                if p.exists() {
                    fs::set_permissions(p, fs::Permissions::from_mode(0o600))
                        .map_err(|_| "cannot protect database sidecar")?;
                }
            }
        }
        Ok(Arc::new(Self {
            connection: Mutex::new(db),
        }))
    }
    pub async fn run<T: Send + 'static, F>(self: &Arc<Self>, f: F) -> Result<T, AppError>
    where
        F: FnOnce(&mut Connection) -> Result<T, AppError> + Send + 'static,
    {
        let store = self.clone();
        tokio::task::spawn_blocking(move || {
            let mut db = store.connection.lock().map_err(|_| failure())?;
            f(&mut db)
        })
        .await
        .map_err(|_| failure())?
    }

    /// 停机前执行 SQLite WAL 截断落盘检查点，确保主库与边车文件完整收束。
    pub async fn checkpoint_wal(self: &Arc<Self>) {
        let store = self.clone();
        let _ = tokio::task::spawn_blocking(move || {
            if let Ok(db) = store.connection.lock() {
                let _ = db.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);");
            }
        })
        .await;
    }
}
pub fn decode(body: &str) -> Result<Value, AppError> {
    serde_json::from_str(body).map_err(|_| failure())
}
