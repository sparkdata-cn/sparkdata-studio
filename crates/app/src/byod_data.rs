//! BYOD（自带本地 CSV / 无压缩或 GZIP Parquet / JSONL）开放历史行情适配器。
//! 支持前端上传标准 CSV 落盘至 `data_dir/byod/` 以及挂载本机离线行情目录（含路径穿越与敏感目录安全拦截）。

use crate::{
    ashare_rules::normalize_ashare_symbol, config, error::AppError, storage,
    studio_backtest::DailyBar,
};
use flate2::read::GzDecoder;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    collections::{BTreeMap, HashMap},
    fs,
    io::Read,
    path::{Component, Path, PathBuf},
};

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct ByodConfig {
    #[serde(default)]
    pub enabled: bool,
    #[serde(default)]
    pub external_dir: Option<String>,
    #[serde(default)]
    pub prefer_byod: bool,
    #[serde(default)]
    pub updated_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ByodItem {
    pub symbol: String,
    pub name: String,
    pub bars_count: usize,
    pub date_range: String,
    #[serde(default)]
    pub source_kind: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ByodSnapshot {
    pub enabled: bool,
    #[serde(default)]
    pub prefer_byod: bool,
    pub dir_display: String,
    pub symbols_count: usize,
    pub items: Vec<ByodItem>,
}

const SENSITIVE_DIR_SEGMENTS: &[&str] = &[
    "windows",
    "system32",
    "syswow64",
    "program files",
    "program files (x86)",
    "programdata",
    "etc",
    "proc",
    "sys",
    "dev",
    "root",
    "boot",
    "sbin",
    ".ssh",
    ".gnupg",
    ".aws",
    ".kube",
    "secrets",
    "confidential",
    "credentials",
    "protect",
];

fn has_forbidden_segment(path: &Path) -> bool {
    let lower_full = path.to_string_lossy().to_ascii_lowercase();
    // 放行 Windows fs::canonicalize 生成的本地磁盘长路径前缀 `\\?\C:\...`，但严格阻断 `\\server\share`、`\\?\UNC\...` 与 `//server/share` 网络共享
    let is_win_verbatim_local_disk = lower_full.starts_with("\\\\?\\")
        && !lower_full.starts_with("\\\\?\\unc\\")
        && lower_full.as_bytes().get(5) == Some(&b':');
    if (!is_win_verbatim_local_disk && lower_full.starts_with("\\\\"))
        || lower_full.starts_with("//")
    {
        return true;
    }
    for comp in path.components() {
        match comp {
            Component::ParentDir => return true,
            #[cfg(windows)]
            Component::Prefix(p) => {
                use std::path::Prefix;
                if matches!(p.kind(), Prefix::UNC(..) | Prefix::VerbatimUNC(..)) {
                    return true;
                }
            }
            Component::Normal(seg) => {
                let s = seg.to_string_lossy().to_ascii_lowercase();
                if SENSITIVE_DIR_SEGMENTS.contains(&s.as_str()) {
                    return true;
                }
            }
            _ => {}
        }
    }
    false
}

/// 严格校验用户挂载的本地 BYOD 行情目录：拒绝 `..` 路径穿越、UNC 网络共享、系统目录、密钥目录及应用自身 `config_dir`。
pub fn validate_safe_byod_dir(raw: &str, app_config_dir: &Path) -> Result<PathBuf, AppError> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 512 || trimmed.chars().any(char::is_control) {
        return Err(AppError::bad(
            "invalid_byod_path",
            "请输入有效的本机目录路径",
        ));
    }
    if trimmed.contains("..") {
        return Err(AppError::bad(
            "byod_path_traversal_denied",
            "安全护栏拦截：禁止在挂载目录路径中使用 `..` 上级跳转",
        ));
    }
    let candidate = PathBuf::from(trimmed);
    if !candidate.is_absolute() {
        return Err(AppError::bad(
            "byod_relative_path_denied",
            "请提供明确的本机绝对目录路径（拒绝相对路径）",
        ));
    }
    if has_forbidden_segment(&candidate) {
        return Err(AppError::bad(
            "byod_sensitive_dir_denied",
            "安全护栏拦截：禁止挂载操作系统目录、网络共享或含凭据的敏感目录",
        ));
    }
    let meta = fs::symlink_metadata(&candidate)
        .map_err(|_| AppError::bad("byod_dir_not_found", "指定的本地行情目录不存在或无读取权限"))?;
    if meta.file_type().is_symlink() || !meta.is_dir() {
        return Err(AppError::bad(
            "byod_not_regular_dir",
            "仅支持挂载真实本地常规文件夹（拒绝符号链接或单文件）",
        ));
    }
    let canon = fs::canonicalize(&candidate)
        .map_err(|_| AppError::bad("byod_dir_unreadable", "无法解析指定的本地行情目录"))?;
    if has_forbidden_segment(&canon) {
        return Err(AppError::bad(
            "byod_sensitive_dir_denied",
            "安全护栏拦截：目标路径指向系统或敏感凭据目录",
        ));
    }
    if canon.parent().is_none() {
        return Err(AppError::bad(
            "byod_root_dir_denied",
            "禁止直接挂载磁盘根目录，请指定专门的行情数据子文件夹",
        ));
    }
    if let Ok(cfg_canon) = fs::canonicalize(app_config_dir)
        && (canon.starts_with(&cfg_canon) || cfg_canon.starts_with(&canon))
    {
        return Err(AppError::bad(
            "byod_config_dir_denied",
            "禁止挂载工作台凭据配置目录或其父目录",
        ));
    }
    Ok(canon)
}

/// 生成零隐私泄露的脱敏目录回显名称（绝不向前端或日志输出宿主机用户目录绝对路径）。
pub fn sanitize_byod_dir_display(external_dir: Option<&str>) -> String {
    if let Some(ext) = external_dir.map(str::trim).filter(|s| !s.is_empty()) {
        let p = Path::new(ext);
        let folder = p
            .file_name()
            .and_then(|s| s.to_str())
            .filter(|s| !s.is_empty())
            .unwrap_or("mounted");
        format!("<local-byod>/{folder}")
    } else {
        "~/.sparkdata-studio/data/byod".into()
    }
}

fn managed_byod_dir(data_dir: &Path) -> PathBuf {
    data_dir.join("byod")
}

fn manifest_path(data_dir: &Path) -> PathBuf {
    managed_byod_dir(data_dir).join("manifest.json")
}

fn load_manifest(data_dir: &Path) -> HashMap<String, String> {
    let Ok(val) = storage::read_json(&manifest_path(data_dir)) else {
        return HashMap::new();
    };
    val.as_object()
        .map(|m| {
            m.iter()
                .filter_map(|(k, v)| Some((k.clone(), v.as_str()?.to_owned())))
                .collect()
        })
        .unwrap_or_default()
}

fn save_manifest(data_dir: &Path, map: &HashMap<String, String>) -> Result<(), AppError> {
    let dir = managed_byod_dir(data_dir);
    config::private_dir(&dir)
        .map_err(|_| AppError::unavailable("byod_storage_failed", "无法初始化本地 BYOD 目录"))?;
    let val = serde_json::to_value(map)
        .map_err(|_| AppError::unavailable("byod_storage_failed", "无法保存 BYOD 索引"))?;
    storage::write_json(&manifest_path(data_dir), &val)
}

fn safe_symbol_filename(norm_symbol: &str) -> String {
    norm_symbol
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '_' })
        .collect()
}

fn normalize_ymd_str(raw: &str) -> Option<String> {
    let s = raw.trim().trim_matches('"');
    if let Some(p) = s.get(..10) {
        let b = p.as_bytes();
        if (b[4] == b'-' || b[4] == b'/')
            && (b[7] == b'-' || b[7] == b'/')
            && b[..4].iter().all(u8::is_ascii_digit)
            && b[5..7].iter().all(u8::is_ascii_digit)
            && b[8..10].iter().all(u8::is_ascii_digit)
        {
            return Some(format!("{}-{}-{}", &p[..4], &p[5..7], &p[8..10]));
        }
    }
    if s.len() == 8 && s.bytes().all(|b| b.is_ascii_digit()) {
        return Some(format!("{}-{}-{}", &s[..4], &s[4..6], &s[6..8]));
    }
    None
}

fn split_csv_line(line: &str, delim: char) -> Vec<String> {
    let mut out = Vec::new();
    let mut cur = String::new();
    let mut in_q = false;
    for ch in line.chars() {
        match ch {
            '"' => in_q = !in_q,
            c if c == delim && !in_q => {
                out.push(cur.trim().to_owned());
                cur.clear();
            }
            c => cur.push(c),
        }
    }
    out.push(cur.trim().to_owned());
    out
}

fn col_index(headers: &[String], aliases: &[&str]) -> Option<usize> {
    headers.iter().position(|h| {
        let clean = h
            .trim()
            .trim_start_matches('\u{feff}')
            .trim_matches('"')
            .to_ascii_lowercase();
        aliases.iter().any(|a| clean == *a)
    })
}

/// 解析标准本地日线 CSV（`date,open,high,low,close,volume[,amount,suspended]`）。
pub fn parse_byod_csv_bars(csv_text: &str) -> Result<Vec<DailyBar>, AppError> {
    let trimmed = csv_text.trim().trim_start_matches('\u{feff}');
    if trimmed.is_empty() {
        return Err(AppError::bad("empty_byod_csv", "CSV 行情内容不能为空"));
    }
    if trimmed.len() > 16 * 1024 * 1024 {
        return Err(AppError::bad(
            "byod_csv_too_large",
            "单个 CSV 文件超过 16MB 上限",
        ));
    }
    let lines: Vec<&str> = trimmed
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .collect();
    if lines.len() < 2 {
        return Err(AppError::bad(
            "invalid_byod_csv",
            "CSV 至少需包含表头行（date,open,high,low,close,volume）与 1 行有效日线",
        ));
    }
    let delim = if lines[0].contains('\t') && !lines[0].contains(',') {
        '\t'
    } else {
        ','
    };
    let headers = split_csv_line(lines[0], delim);
    let idx_date = col_index(
        &headers,
        &["date", "trade_date", "trading_date", "datetime", "日期"],
    );
    let idx_open = col_index(&headers, &["open", "开盘", "开盘价"]);
    let idx_high = col_index(&headers, &["high", "最高", "最高价"]);
    let idx_low = col_index(&headers, &["low", "最低", "最低价"]);
    let idx_close = col_index(&headers, &["close", "收盘", "收盘价"]);
    let idx_vol = col_index(&headers, &["volume", "vol", "成交量"]);
    let idx_susp = col_index(&headers, &["suspended", "is_suspended", "停牌"]);

    let (Some(i_dt), Some(i_c)) = (idx_date, idx_close) else {
        return Err(AppError::bad(
            "missing_byod_columns",
            "CSV 缺少必要标准列（需包含 date,open,high,low,close,volume）",
        ));
    };

    let mut by_date: BTreeMap<String, DailyBar> = BTreeMap::new();
    for line in lines.iter().skip(1) {
        let cols = split_csv_line(line, delim);
        let Some(raw_dt) = cols.get(i_dt) else {
            continue;
        };
        let Some(date) = normalize_ymd_str(raw_dt) else {
            continue;
        };
        let Some(close) = cols
            .get(i_c)
            .and_then(|s| s.replace(',', "").parse::<f64>().ok())
            .filter(|v| v.is_finite() && *v > 0.0)
        else {
            continue;
        };
        let open = idx_open
            .and_then(|i| cols.get(i))
            .and_then(|s| s.replace(',', "").parse::<f64>().ok())
            .filter(|v| v.is_finite() && *v > 0.0)
            .unwrap_or(close);
        let high = idx_high
            .and_then(|i| cols.get(i))
            .and_then(|s| s.replace(',', "").parse::<f64>().ok())
            .filter(|v| v.is_finite() && *v > 0.0)
            .unwrap_or_else(|| open.max(close));
        let low = idx_low
            .and_then(|i| cols.get(i))
            .and_then(|s| s.replace(',', "").parse::<f64>().ok())
            .filter(|v| v.is_finite() && *v > 0.0)
            .unwrap_or_else(|| open.min(close));
        let volume = idx_vol
            .and_then(|i| cols.get(i))
            .and_then(|s| s.replace(',', "").parse::<f64>().ok())
            .filter(|v| v.is_finite() && *v >= 0.0)
            .unwrap_or(1_000_000.0);
        let suspended = idx_susp
            .and_then(|i| cols.get(i))
            .map(|s| {
                let low_s = s.trim().to_ascii_lowercase();
                matches!(low_s.as_str(), "true" | "1" | "yes" | "是" | "停牌")
            })
            .unwrap_or(volume <= 0.0);

        by_date.insert(
            date.clone(),
            DailyBar {
                date,
                open,
                high: high.max(open).max(close),
                low: low.min(open).min(close),
                close,
                volume,
                suspended,
                pe_ttm: None,
                pb: None,
                roe_pit: None,
                rev_yoy_pit: None,
            },
        );
    }

    let bars: Vec<DailyBar> = by_date.into_values().collect();
    if bars.is_empty() {
        return Err(AppError::bad(
            "no_valid_byod_bars",
            "未从 CSV 中解析出有效的历史 K 线行，请核对日期格式（YYYY-MM-DD）与正数价格",
        ));
    }
    Ok(bars)
}

fn parse_byod_json_bars(text: &str) -> Result<Vec<DailyBar>, AppError> {
    let trimmed = text.trim();
    let rows: Vec<Value> = if trimmed.starts_with('[') {
        serde_json::from_str(trimmed)
            .map_err(|_| AppError::bad("invalid_byod_json", "JSON 行情数组格式无效"))?
    } else {
        trimmed
            .lines()
            .filter(|l| !l.trim().is_empty())
            .filter_map(|l| serde_json::from_str::<Value>(l).ok())
            .collect()
    };
    let mut by_date: BTreeMap<String, DailyBar> = BTreeMap::new();
    for r in rows {
        let Some(raw_dt) = r["date"]
            .as_str()
            .or_else(|| r["trade_date"].as_str())
            .or_else(|| r["trading_date"].as_str())
        else {
            continue;
        };
        let Some(date) = normalize_ymd_str(raw_dt) else {
            continue;
        };
        let as_num = |k: &str| -> Option<f64> {
            r.get(k)
                .and_then(|v| v.as_f64().or_else(|| v.as_str()?.parse().ok()))
                .filter(|v| v.is_finite())
        };
        let Some(close) = as_num("close").filter(|v| *v > 0.0) else {
            continue;
        };
        let open = as_num("open").filter(|v| *v > 0.0).unwrap_or(close);
        let high = as_num("high")
            .filter(|v| *v > 0.0)
            .unwrap_or_else(|| open.max(close));
        let low = as_num("low")
            .filter(|v| *v > 0.0)
            .unwrap_or_else(|| open.min(close));
        let volume = as_num("volume")
            .or_else(|| as_num("vol"))
            .filter(|v| *v >= 0.0)
            .unwrap_or(1_000_000.0);
        let suspended = r["suspended"].as_bool().unwrap_or(volume <= 0.0);
        by_date.insert(
            date.clone(),
            DailyBar {
                date,
                open,
                high: high.max(open).max(close),
                low: low.min(open).min(close),
                close,
                volume,
                suspended,
                pe_ttm: None,
                pb: None,
                roe_pit: None,
                rev_yoy_pit: None,
            },
        );
    }
    if by_date.is_empty() {
        return Err(AppError::bad(
            "empty_byod_json",
            "未解析到有效 JSON 日线数据",
        ));
    }
    Ok(by_date.into_values().collect())
}

// ==================== 纯 Rust 轻量 Apache Parquet (PAR1 无压缩 / GZIP PLAIN) 列存读写器 ====================

struct ThriftCompactReader<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> ThriftCompactReader<'a> {
    fn new(buf: &'a [u8]) -> Self {
        Self { buf, pos: 0 }
    }

    fn read_u8(&mut self) -> Option<u8> {
        let b = *self.buf.get(self.pos)?;
        self.pos += 1;
        Some(b)
    }

    fn read_varint(&mut self) -> Option<u64> {
        let mut res = 0u64;
        let mut shift = 0u32;
        for _ in 0..10 {
            let b = self.read_u8()?;
            res |= ((b & 0x7F) as u64) << shift;
            if b & 0x80 == 0 {
                return Some(res);
            }
            shift += 7;
        }
        None
    }

    fn read_zigzag_i64(&mut self) -> Option<i64> {
        let n = self.read_varint()?;
        Some(((n >> 1) as i64) ^ (-((n & 1) as i64)))
    }

    fn read_bytes(&mut self) -> Option<&'a [u8]> {
        let len = self.read_varint()? as usize;
        let end = self.pos.checked_add(len)?;
        let slice = self.buf.get(self.pos..end)?;
        self.pos = end;
        Some(slice)
    }

    fn read_field_header(&mut self, last_id: &mut i16) -> Option<Option<(i16, u8)>> {
        let b = self.read_u8()?;
        if b == 0 {
            return Some(None);
        }
        let modifier = ((b & 0xF0) >> 4) as i16;
        let ftype = b & 0x0F;
        let fid = if modifier == 0 {
            self.read_zigzag_i64()? as i16
        } else {
            *last_id + modifier
        };
        *last_id = fid;
        Some(Some((fid, ftype)))
    }

    fn read_list_header(&mut self) -> Option<(u8, usize)> {
        let b = self.read_u8()?;
        let mut size = ((b >> 4) & 0x0F) as usize;
        let etype = b & 0x0F;
        if size == 15 {
            size = self.read_varint()? as usize;
        }
        Some((etype, size))
    }

    fn skip_value(&mut self, ftype: u8) -> Option<()> {
        match ftype {
            1 | 2 => Some(()), // BOOL true/false
            3 => {
                self.read_u8()?;
                Some(())
            }
            4..=6 => {
                self.read_varint()?;
                Some(())
            }
            7 => {
                self.pos = self.pos.checked_add(8)?;
                if self.pos > self.buf.len() {
                    return None;
                }
                Some(())
            }
            8 => {
                self.read_bytes()?;
                Some(())
            }
            9 | 10 => {
                let (et, cnt) = self.read_list_header()?;
                if cnt > 100_000 {
                    return None;
                }
                for _ in 0..cnt {
                    let elem_ft = if et == 2 { 3 } else { et };
                    self.skip_value(elem_ft)?;
                }
                Some(())
            }
            11 => {
                let size = self.read_varint()? as usize;
                if size == 0 {
                    return Some(());
                }
                let kv = self.read_u8()?;
                let kt = (kv >> 4) & 0x0F;
                let vt = kv & 0x0F;
                for _ in 0..size.min(100_000) {
                    self.skip_value(kt)?;
                    self.skip_value(vt)?;
                }
                Some(())
            }
            12 => {
                let mut last = 0i16;
                while let Some((_, ft)) = self.read_field_header(&mut last)? {
                    self.skip_value(ft)?;
                }
                Some(())
            }
            _ => None,
        }
    }
}

#[derive(Default, Debug)]
struct ParquetColMeta {
    col_type: i32,
    codec: i32,
    num_values: usize,
    path_name: String,
    data_page_offset: usize,
    total_compressed_size: usize,
}

fn parse_parquet_col_metadata(r: &mut ThriftCompactReader<'_>) -> Option<ParquetColMeta> {
    let mut meta = ParquetColMeta::default();
    let mut last = 0i16;
    while let Some((fid, ft)) = r.read_field_header(&mut last)? {
        match (fid, ft) {
            (1, 5) => meta.col_type = r.read_zigzag_i64()? as i32,
            (3, 9) => {
                let (_, cnt) = r.read_list_header()?;
                let mut parts = Vec::new();
                for _ in 0..cnt.min(16) {
                    let b = r.read_bytes()?;
                    parts.push(String::from_utf8_lossy(b).to_ascii_lowercase());
                }
                meta.path_name = parts.last().cloned().unwrap_or_default();
            }
            (4, 5) => meta.codec = r.read_zigzag_i64()? as i32,
            (5, 6) => meta.num_values = r.read_zigzag_i64()?.max(0) as usize,
            (7, 6) => meta.total_compressed_size = r.read_zigzag_i64()?.max(0) as usize,
            (9, 6) => meta.data_page_offset = r.read_zigzag_i64()?.max(0) as usize,
            _ => r.skip_value(ft)?,
        }
    }
    Some(meta)
}

fn parse_parquet_column_chunk(r: &mut ThriftCompactReader<'_>) -> Option<ParquetColMeta> {
    let mut out = None;
    let mut last = 0i16;
    while let Some((fid, ft)) = r.read_field_header(&mut last)? {
        if fid == 3 && ft == 12 {
            out = Some(parse_parquet_col_metadata(r)?);
        } else {
            r.skip_value(ft)?;
        }
    }
    out
}

fn parse_parquet_row_group(r: &mut ThriftCompactReader<'_>) -> Option<Vec<ParquetColMeta>> {
    let mut cols = Vec::new();
    let mut last = 0i16;
    while let Some((fid, ft)) = r.read_field_header(&mut last)? {
        if fid == 1 && ft == 9 {
            let (_, cnt) = r.read_list_header()?;
            for _ in 0..cnt.min(64) {
                if let Some(c) = parse_parquet_column_chunk(r) {
                    cols.push(c);
                }
            }
        } else {
            r.skip_value(ft)?;
        }
    }
    Some(cols)
}

#[derive(Default)]
struct ParquetSchemaElem {
    name: String,
    repetition_type: Option<i32>,
}

fn parse_parquet_schema_elem(r: &mut ThriftCompactReader<'_>) -> Option<ParquetSchemaElem> {
    let mut el = ParquetSchemaElem::default();
    let mut last = 0i16;
    while let Some((fid, ft)) = r.read_field_header(&mut last)? {
        match (fid, ft) {
            (3, 5) => el.repetition_type = Some(r.read_zigzag_i64()? as i32),
            (4, 8) => el.name = String::from_utf8_lossy(r.read_bytes()?).to_ascii_lowercase(),
            _ => r.skip_value(ft)?,
        }
    }
    Some(el)
}

#[derive(Default)]
struct PageHeaderInfo {
    page_type: i32,
    uncompressed_size: usize,
    compressed_size: usize,
    num_values: usize,
    encoding: i32,
}

fn parse_parquet_page_header(r: &mut ThriftCompactReader<'_>) -> Option<PageHeaderInfo> {
    let mut p = PageHeaderInfo::default();
    let mut last = 0i16;
    while let Some((fid, ft)) = r.read_field_header(&mut last)? {
        match (fid, ft) {
            (1, 5) => p.page_type = r.read_zigzag_i64()? as i32,
            (2, 5) => p.uncompressed_size = r.read_zigzag_i64()?.max(0) as usize,
            (3, 5) => p.compressed_size = r.read_zigzag_i64()?.max(0) as usize,
            (5, 12) => {
                let mut dl = 0i16;
                while let Some((dfid, dft)) = r.read_field_header(&mut dl)? {
                    match (dfid, dft) {
                        (1, 5) => p.num_values = r.read_zigzag_i64()?.max(0) as usize,
                        (2, 5) => p.encoding = r.read_zigzag_i64()? as i32,
                        _ => r.skip_value(dft)?,
                    }
                }
            }
            _ => r.skip_value(ft)?,
        }
    }
    Some(p)
}

fn read_parquet_column_payload(
    file_bytes: &[u8],
    col: &ParquetColMeta,
    is_optional: bool,
) -> Result<(Vec<u8>, usize), AppError> {
    if !matches!(col.codec, 0 | 2) {
        return Err(AppError::bad(
            "parquet_codec_unsupported",
            "该 Parquet 文件使用了 Snappy/ZSTD 压缩，请导出为无压缩/GZIP Parquet 或标准 CSV 后导入",
        ));
    }
    let end = col
        .data_page_offset
        .saturating_add(col.total_compressed_size)
        .min(file_bytes.len());
    if col.data_page_offset >= end {
        return Err(AppError::bad(
            "parquet_corrupt_offset",
            "Parquet 列偏移无效",
        ));
    }
    let chunk = &file_bytes[col.data_page_offset..end];
    let mut r = ThriftCompactReader::new(chunk);
    let hdr = parse_parquet_page_header(&mut r)
        .ok_or_else(|| AppError::bad("parquet_invalid_page", "无法读取 Parquet 数据页头"))?;
    if hdr.page_type != 0 || hdr.encoding != 0 {
        return Err(AppError::bad(
            "parquet_encoding_unsupported",
            "当前轻量 Parquet 读取器要求 PLAIN 编码数据页，请使用标准无字典 Parquet 或 CSV 导入",
        ));
    }
    let data_end = r.pos.saturating_add(hdr.compressed_size).min(chunk.len());
    let raw_page = &chunk[r.pos..data_end];
    let mut decompressed = if col.codec == 2 {
        let mut dec = GzDecoder::new(raw_page);
        let mut buf = Vec::with_capacity(hdr.uncompressed_size.min(16 * 1024 * 1024));
        dec.read_to_end(&mut buf)
            .map_err(|_| AppError::bad("parquet_gzip_failed", "Parquet GZIP 页解压失败"))?;
        buf
    } else {
        raw_page.to_vec()
    };

    // 若列为 OPTIONAL（max_definition_level == 1），剥离前置 4 字节长度的 RLE/Bit-Packed 定义级前缀
    if is_optional && decompressed.len() >= 4 {
        let def_len = u32::from_le_bytes([
            decompressed[0],
            decompressed[1],
            decompressed[2],
            decompressed[3],
        ]) as usize;
        let skip = 4usize.saturating_add(def_len);
        if skip <= decompressed.len() {
            decompressed.drain(0..skip);
        }
    }
    Ok((decompressed, hdr.num_values.min(col.num_values)))
}

fn decode_f64_column(bytes: &[u8], col_type: i32, count: usize) -> Vec<f64> {
    let mut out = Vec::with_capacity(count);
    match col_type {
        5 => {
            // DOUBLE
            for chunk in bytes.chunks_exact(8).take(count) {
                let mut arr = [0u8; 8];
                arr.copy_from_slice(chunk);
                out.push(f64::from_le_bytes(arr));
            }
        }
        4 => {
            // FLOAT
            for chunk in bytes.chunks_exact(4).take(count) {
                let mut arr = [0u8; 4];
                arr.copy_from_slice(chunk);
                out.push(f32::from_le_bytes(arr) as f64);
            }
        }
        2 => {
            // INT64
            for chunk in bytes.chunks_exact(8).take(count) {
                let mut arr = [0u8; 8];
                arr.copy_from_slice(chunk);
                out.push(i64::from_le_bytes(arr) as f64);
            }
        }
        1 => {
            // INT32
            for chunk in bytes.chunks_exact(4).take(count) {
                let mut arr = [0u8; 4];
                arr.copy_from_slice(chunk);
                out.push(i32::from_le_bytes(arr) as f64);
            }
        }
        _ => {}
    }
    out
}

fn decode_date_column(bytes: &[u8], col_type: i32, count: usize) -> Vec<String> {
    let mut out = Vec::with_capacity(count);
    match col_type {
        6 => {
            // BYTE_ARRAY (4-byte little-endian len + UTF-8 string)
            let mut pos = 0usize;
            while out.len() < count && pos + 4 <= bytes.len() {
                let len = u32::from_le_bytes([
                    bytes[pos],
                    bytes[pos + 1],
                    bytes[pos + 2],
                    bytes[pos + 3],
                ]) as usize;
                pos += 4;
                if pos + len > bytes.len() {
                    break;
                }
                let s = String::from_utf8_lossy(&bytes[pos..pos + len]);
                if let Some(d) = normalize_ymd_str(&s) {
                    out.push(d);
                } else {
                    out.push(String::new());
                }
                pos += len;
            }
        }
        1 => {
            // INT32 days since 1970-01-01
            let epoch = chrono::NaiveDate::from_ymd_opt(1970, 1, 1).unwrap();
            for chunk in bytes.chunks_exact(4).take(count) {
                let days = i32::from_le_bytes([chunk[0], chunk[1], chunk[2], chunk[3]]);
                let dt = epoch + chrono::Duration::days(days as i64);
                out.push(dt.format("%Y-%m-%d").to_string());
            }
        }
        _ => {}
    }
    out
}

/// 解析标准无压缩 / GZIP PLAIN Apache Parquet (`PAR1`) 日线文件。
pub fn parse_byod_parquet_bytes(bytes: &[u8]) -> Result<Vec<DailyBar>, AppError> {
    if bytes.len() < 12 || &bytes[..4] != b"PAR1" || &bytes[bytes.len() - 4..] != b"PAR1" {
        return Err(AppError::bad(
            "invalid_parquet_magic",
            "不是有效的 PAR1 Parquet 文件",
        ));
    }
    let footer_len_pos = bytes.len() - 8;
    let footer_len = u32::from_le_bytes([
        bytes[footer_len_pos],
        bytes[footer_len_pos + 1],
        bytes[footer_len_pos + 2],
        bytes[footer_len_pos + 3],
    ]) as usize;
    if footer_len + 12 > bytes.len() {
        return Err(AppError::bad(
            "invalid_parquet_footer",
            "Parquet Footer 长度损坏",
        ));
    }
    let footer_start = footer_len_pos - footer_len;
    let mut r = ThriftCompactReader::new(&bytes[footer_start..footer_len_pos]);
    let mut schema_elems = Vec::new();
    let mut row_groups = Vec::new();
    let mut last = 0i16;
    while let Some((fid, ft)) = r
        .read_field_header(&mut last)
        .ok_or_else(|| AppError::bad("invalid_parquet_meta", "Parquet 元数据解析失败"))?
    {
        match (fid, ft) {
            (2, 9) => {
                let (_, cnt) = r
                    .read_list_header()
                    .ok_or_else(|| AppError::bad("invalid_parquet_schema", "Schema 列表损坏"))?;
                for _ in 0..cnt.min(128) {
                    if let Some(el) = parse_parquet_schema_elem(&mut r) {
                        schema_elems.push(el);
                    }
                }
            }
            (4, 9) => {
                let (_, cnt) = r
                    .read_list_header()
                    .ok_or_else(|| AppError::bad("invalid_parquet_rg", "RowGroup 列表损坏"))?;
                for _ in 0..cnt.min(64) {
                    if let Some(rg) = parse_parquet_row_group(&mut r) {
                        row_groups.push(rg);
                    }
                }
            }
            _ => {
                r.skip_value(ft).ok_or_else(|| {
                    AppError::bad("invalid_parquet_field", "Parquet 元数据字段损坏")
                })?;
            }
        }
    }

    let opt_map: HashMap<String, bool> = schema_elems
        .into_iter()
        .filter_map(|e| Some((e.name, e.repetition_type? == 1)))
        .collect();

    let mut by_date: BTreeMap<String, DailyBar> = BTreeMap::new();
    for cols in &row_groups {
        let find_col = |names: &[&str]| cols.iter().find(|c| names.contains(&c.path_name.as_str()));
        let Some(c_date) = find_col(&["date", "trade_date", "trading_date"]) else {
            continue;
        };
        let Some(_c_close) = find_col(&["close"]) else {
            continue;
        };
        let (date_buf, n_dt) = read_parquet_column_payload(
            bytes,
            c_date,
            opt_map.get(&c_date.path_name).copied().unwrap_or(false),
        )?;
        let dates = decode_date_column(&date_buf, c_date.col_type, n_dt);

        let load_num = |names: &[&str]| -> Option<Vec<f64>> {
            let col = find_col(names)?;
            let is_opt = opt_map.get(&col.path_name).copied().unwrap_or(false);
            let (buf, cnt) = read_parquet_column_payload(bytes, col, is_opt).ok()?;
            Some(decode_f64_column(&buf, col.col_type, cnt))
        };
        let closes = load_num(&["close"]).unwrap_or_default();
        let opens = load_num(&["open"]);
        let highs = load_num(&["high"]);
        let lows = load_num(&["low"]);
        let vols = load_num(&["volume", "vol"]);

        let rows_n = dates.len().min(closes.len());
        for i in 0..rows_n {
            if dates[i].is_empty() || !closes[i].is_finite() || closes[i] <= 0.0 {
                continue;
            }
            let close = closes[i];
            let open = opens
                .as_ref()
                .and_then(|v| v.get(i).copied())
                .filter(|v| v.is_finite() && *v > 0.0)
                .unwrap_or(close);
            let high = highs
                .as_ref()
                .and_then(|v| v.get(i).copied())
                .filter(|v| v.is_finite() && *v > 0.0)
                .unwrap_or_else(|| open.max(close));
            let low = lows
                .as_ref()
                .and_then(|v| v.get(i).copied())
                .filter(|v| v.is_finite() && *v > 0.0)
                .unwrap_or_else(|| open.min(close));
            let volume = vols
                .as_ref()
                .and_then(|v| v.get(i).copied())
                .filter(|v| v.is_finite() && *v >= 0.0)
                .unwrap_or(1_000_000.0);
            by_date.insert(
                dates[i].clone(),
                DailyBar {
                    date: dates[i].clone(),
                    open,
                    high: high.max(open).max(close),
                    low: low.min(open).min(close),
                    close,
                    volume,
                    suspended: volume <= 0.0,
                    pe_ttm: None,
                    pb: None,
                    roe_pit: None,
                    rev_yoy_pit: None,
                },
            );
        }
    }

    if by_date.is_empty() {
        return Err(AppError::bad(
            "parquet_no_valid_bars",
            "未从 Parquet 文件中读取到有效日线列（需含 date, open, high, low, close, volume）",
        ));
    }
    Ok(by_date.into_values().collect())
}

/// 生成标准无压缩 Apache Parquet (`PAR1`) 字节流（供本地回归验证与无外部依赖互操作测试）。
#[cfg(test)]
pub fn encode_uncompressed_parquet_bars(bars: &[DailyBar]) -> Vec<u8> {
    fn push_varint(buf: &mut Vec<u8>, mut n: u64) {
        loop {
            let mut b = (n & 0x7F) as u8;
            n >>= 7;
            if n != 0 {
                b |= 0x80;
            }
            buf.push(b);
            if n == 0 {
                break;
            }
        }
    }
    fn push_zz(buf: &mut Vec<u8>, v: i64) {
        let zz = ((v << 1) ^ (v >> 63)) as u64;
        push_varint(buf, zz);
    }
    fn push_fh(buf: &mut Vec<u8>, last: &mut i16, fid: i16, ft: u8) {
        let diff = fid - *last;
        if (1..=15).contains(&diff) {
            buf.push(((diff as u8) << 4) | ft);
        } else {
            buf.push(ft);
            push_zz(buf, fid as i64);
        }
        *last = fid;
    }
    fn push_str(buf: &mut Vec<u8>, s: &str) {
        push_varint(buf, s.len() as u64);
        buf.extend_from_slice(s.as_bytes());
    }
    fn push_list_hdr(buf: &mut Vec<u8>, et: u8, len: usize) {
        if len < 15 {
            buf.push(((len as u8) << 4) | et);
        } else {
            buf.push(0xF0 | et);
            push_varint(buf, len as u64);
        }
    }
    fn make_page(raw_vals: &[u8], n: usize) -> Vec<u8> {
        let mut hdr = Vec::new();
        let mut last = 0i16;
        push_fh(&mut hdr, &mut last, 1, 5);
        push_zz(&mut hdr, 0); // DATA_PAGE
        push_fh(&mut hdr, &mut last, 2, 5);
        push_zz(&mut hdr, raw_vals.len() as i64);
        push_fh(&mut hdr, &mut last, 3, 5);
        push_zz(&mut hdr, raw_vals.len() as i64);
        push_fh(&mut hdr, &mut last, 5, 12);
        let mut dl = 0i16;
        push_fh(&mut hdr, &mut dl, 1, 5);
        push_zz(&mut hdr, n as i64);
        push_fh(&mut hdr, &mut dl, 2, 5);
        push_zz(&mut hdr, 0); // PLAIN
        push_fh(&mut hdr, &mut dl, 3, 5);
        push_zz(&mut hdr, 0);
        push_fh(&mut hdr, &mut dl, 4, 5);
        push_zz(&mut hdr, 0);
        hdr.push(0); // end DataPageHeader
        hdr.push(0); // end PageHeader
        hdr.extend_from_slice(raw_vals);
        hdr
    }

    let n = bars.len();
    let mut out = b"PAR1".to_vec();

    let mut dt_raw = Vec::new();
    for b in bars {
        let bytes = b.date.as_bytes();
        dt_raw.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
        dt_raw.extend_from_slice(bytes);
    }
    let col_defs: Vec<(&str, i32, Vec<u8>)> = vec![
        ("date", 6, dt_raw),
        (
            "open",
            5,
            bars.iter().flat_map(|b| b.open.to_le_bytes()).collect(),
        ),
        (
            "high",
            5,
            bars.iter().flat_map(|b| b.high.to_le_bytes()).collect(),
        ),
        (
            "low",
            5,
            bars.iter().flat_map(|b| b.low.to_le_bytes()).collect(),
        ),
        (
            "close",
            5,
            bars.iter().flat_map(|b| b.close.to_le_bytes()).collect(),
        ),
        (
            "volume",
            5,
            bars.iter().flat_map(|b| b.volume.to_le_bytes()).collect(),
        ),
    ];

    let mut col_offsets = Vec::new();
    for (name, ctype, raw) in &col_defs {
        let offset = out.len();
        let page = make_page(raw, n);
        let sz = page.len();
        out.extend_from_slice(&page);
        col_offsets.push((*name, *ctype, offset, sz));
    }

    let mut footer = Vec::new();
    let mut fl = 0i16;
    // field 1: version = 1
    push_fh(&mut footer, &mut fl, 1, 5);
    push_zz(&mut footer, 1);
    // field 2: schema (root + 6 required columns)
    push_fh(&mut footer, &mut fl, 2, 9);
    push_list_hdr(&mut footer, 12, 1 + col_defs.len());
    {
        let mut sl = 0i16;
        push_fh(&mut footer, &mut sl, 4, 8);
        push_str(&mut footer, "schema");
        push_fh(&mut footer, &mut sl, 5, 5);
        push_zz(&mut footer, col_defs.len() as i64);
        footer.push(0);
    }
    for (name, ctype, _) in &col_defs {
        let mut sl = 0i16;
        push_fh(&mut footer, &mut sl, 1, 5);
        push_zz(&mut footer, *ctype as i64);
        push_fh(&mut footer, &mut sl, 3, 5);
        push_zz(&mut footer, 0); // REQUIRED
        push_fh(&mut footer, &mut sl, 4, 8);
        push_str(&mut footer, name);
        footer.push(0);
    }
    // field 3: num_rows
    push_fh(&mut footer, &mut fl, 3, 6);
    push_zz(&mut footer, n as i64);
    // field 4: row_groups (1 row group)
    push_fh(&mut footer, &mut fl, 4, 9);
    push_list_hdr(&mut footer, 12, 1);
    {
        let mut rgl = 0i16;
        push_fh(&mut footer, &mut rgl, 1, 9);
        push_list_hdr(&mut footer, 12, col_offsets.len());
        let mut total_sz = 0usize;
        for (name, ctype, offset, sz) in &col_offsets {
            total_sz += *sz;
            let mut ccl = 0i16;
            push_fh(&mut footer, &mut ccl, 2, 6);
            push_zz(&mut footer, *offset as i64);
            push_fh(&mut footer, &mut ccl, 3, 12);
            let mut cml = 0i16;
            push_fh(&mut footer, &mut cml, 1, 5);
            push_zz(&mut footer, *ctype as i64);
            push_fh(&mut footer, &mut cml, 2, 9);
            push_list_hdr(&mut footer, 5, 1);
            push_zz(&mut footer, 0);
            push_fh(&mut footer, &mut cml, 3, 9);
            push_list_hdr(&mut footer, 8, 1);
            push_str(&mut footer, name);
            push_fh(&mut footer, &mut cml, 4, 5);
            push_zz(&mut footer, 0); // UNCOMPRESSED
            push_fh(&mut footer, &mut cml, 5, 6);
            push_zz(&mut footer, n as i64);
            push_fh(&mut footer, &mut cml, 6, 6);
            push_zz(&mut footer, *sz as i64);
            push_fh(&mut footer, &mut cml, 7, 6);
            push_zz(&mut footer, *sz as i64);
            push_fh(&mut footer, &mut cml, 9, 6);
            push_zz(&mut footer, *offset as i64);
            footer.push(0); // end ColumnMetaData
            footer.push(0); // end ColumnChunk
        }
        push_fh(&mut footer, &mut rgl, 2, 6);
        push_zz(&mut footer, total_sz as i64);
        push_fh(&mut footer, &mut rgl, 3, 6);
        push_zz(&mut footer, n as i64);
        footer.push(0); // end RowGroup
    }
    footer.push(0); // end FileMetaData

    let flen = footer.len() as u32;
    out.extend_from_slice(&footer);
    out.extend_from_slice(&flen.to_le_bytes());
    out.extend_from_slice(b"PAR1");
    out
}

pub fn load_bars_from_byod_file(path: &Path) -> Result<Vec<DailyBar>, AppError> {
    let meta = fs::symlink_metadata(path)
        .map_err(|_| AppError::bad("byod_file_missing", "本地行情文件不存在"))?;
    if !meta.is_file() || meta.file_type().is_symlink() {
        return Err(AppError::bad("byod_invalid_file", "仅支持常规本地数据文件"));
    }
    if meta.len() > 32 * 1024 * 1024 {
        return Err(AppError::bad(
            "byod_file_too_large",
            "单个本地行情文件超过 32MB 上限",
        ));
    }
    let ext = path
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    let bytes =
        fs::read(path).map_err(|_| AppError::bad("byod_read_failed", "读取本地行情文件失败"))?;
    if ext == "parquet" || (bytes.len() >= 12 && &bytes[..4] == b"PAR1") {
        parse_byod_parquet_bytes(&bytes)
    } else if matches!(ext.as_str(), "json" | "jsonl" | "ndjson") {
        let txt = String::from_utf8_lossy(&bytes);
        parse_byod_json_bars(&txt)
    } else {
        let txt = String::from_utf8_lossy(&bytes);
        parse_byod_csv_bars(&txt)
    }
}

fn infer_symbol_from_filename(stem: &str) -> Option<String> {
    let up = stem.trim().to_uppercase().replace('_', ":");
    let norm = normalize_ashare_symbol(&up);
    let (ex, code) = norm.split_once(':')?;
    if matches!(ex, "XSHG" | "XSHE" | "XBSE")
        && code.len() == 6
        && code.bytes().all(|b| b.is_ascii_digit())
    {
        Some(norm)
    } else {
        None
    }
}

fn format_date_range(bars: &[DailyBar]) -> String {
    match (bars.first(), bars.last()) {
        (Some(f), Some(l)) => format!("{} ~ {}", f.date, l.date),
        _ => String::new(),
    }
}

/// 将用户上传的 CSV 解析校验并标准化保存至 `data_dir/byod/`。
pub fn import_byod_csv_to_data_dir(
    data_dir: &Path,
    symbol: &str,
    name: &str,
    csv_text: &str,
) -> Result<ByodItem, AppError> {
    let norm = normalize_ashare_symbol(symbol);
    let valid_code = norm.split_once(':').is_some_and(|(ex, c)| {
        matches!(ex, "XSHG" | "XSHE" | "XBSE")
            && c.len() == 6
            && c.bytes().all(|b| b.is_ascii_digit())
    });
    if !valid_code {
        return Err(AppError::bad(
            "invalid_byod_symbol",
            "请输入有效的 6 位 A 股/ETF 代码或 XSHG:600519 格式",
        ));
    }
    let bars = parse_byod_csv_bars(csv_text)?;
    let dir = managed_byod_dir(data_dir);
    config::private_dir(&dir)
        .map_err(|_| AppError::unavailable("byod_storage_failed", "无法创建本地 BYOD 目录"))?;

    let mut normalized_csv = String::from("date,open,high,low,close,volume,suspended\n");
    for b in &bars {
        normalized_csv.push_str(&format!(
            "{},{:.4},{:.4},{:.4},{:.4},{:.2},{}\n",
            b.date, b.open, b.high, b.low, b.close, b.volume, b.suspended
        ));
    }
    let fname = format!("{}.csv", safe_symbol_filename(&norm));
    fs::write(dir.join(fname), normalized_csv.as_bytes())
        .map_err(|_| AppError::unavailable("byod_write_failed", "写入本地 BYOD 行情文件失败"))?;

    let clean_name = if name.trim().is_empty() {
        norm.clone()
    } else {
        name.trim().chars().take(32).collect()
    };
    let mut manifest = load_manifest(data_dir);
    manifest.insert(norm.clone(), clean_name.clone());
    save_manifest(data_dir, &manifest)?;

    Ok(ByodItem {
        symbol: norm,
        name: clean_name,
        bars_count: bars.len(),
        date_range: format_date_range(&bars),
        source_kind: "imported_csv".into(),
    })
}

/// 删除 `data_dir/byod/` 下指定标的的已导入 CSV。
pub fn delete_byod_symbol_from_data_dir(data_dir: &Path, symbol: &str) -> Result<bool, AppError> {
    let norm = normalize_ashare_symbol(symbol);
    let dir = managed_byod_dir(data_dir);
    let mut removed = false;
    for ext in ["csv", "parquet", "jsonl", "json"] {
        let p = dir.join(format!("{}.{ext}", safe_symbol_filename(&norm)));
        if p.is_file() && fs::remove_file(&p).is_ok() {
            removed = true;
        }
    }
    let mut manifest = load_manifest(data_dir);
    if manifest.remove(&norm).is_some() {
        let _ = save_manifest(data_dir, &manifest);
        removed = true;
    }
    Ok(removed)
}

/// 扫描 `data_dir/byod/` 及可选挂载目录，构建脱敏的 BYOD 状态快照。
pub fn build_byod_snapshot(data_dir: &Path, cfg: &ByodConfig) -> ByodSnapshot {
    let manifest = load_manifest(data_dir);
    let mut by_sym: BTreeMap<String, ByodItem> = BTreeMap::new();

    let mut scan_dir = |dir: &Path, kind: &str| {
        let Ok(entries) = fs::read_dir(dir) else {
            return;
        };
        for entry in entries.flatten().take(500) {
            let path = entry.path();
            if path.file_name().and_then(|n| n.to_str()) == Some("manifest.json") {
                continue;
            }
            let ext = path
                .extension()
                .and_then(|e| e.to_str())
                .unwrap_or("")
                .to_ascii_lowercase();
            if !matches!(
                ext.as_str(),
                "csv" | "tsv" | "txt" | "parquet" | "json" | "jsonl"
            ) {
                continue;
            }
            let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
                continue;
            };
            let Some(sym) = infer_symbol_from_filename(stem) else {
                continue;
            };
            if let Ok(bars) = load_bars_from_byod_file(&path)
                && !bars.is_empty()
            {
                let nm = manifest.get(&sym).cloned().unwrap_or_else(|| {
                    let pub_nm = crate::market::public_instrument_name(&sym);
                    if pub_nm.is_empty() {
                        sym.clone()
                    } else {
                        pub_nm.to_owned()
                    }
                });
                by_sym.insert(
                    sym.clone(),
                    ByodItem {
                        symbol: sym,
                        name: nm,
                        bars_count: bars.len(),
                        date_range: format_date_range(&bars),
                        source_kind: kind.to_owned(),
                    },
                );
            }
        }
    };

    if let Some(ref ext) = cfg.external_dir
        && !ext.trim().is_empty()
    {
        let p = Path::new(ext.trim());
        if !has_forbidden_segment(p) {
            scan_dir(p, "mounted_dir");
        }
    }
    // 托管导入文件优先级更高，可覆盖同名挂载文件
    scan_dir(&managed_byod_dir(data_dir), "imported_csv");

    let items: Vec<ByodItem> = by_sym.into_values().collect();
    ByodSnapshot {
        enabled: cfg.enabled,
        prefer_byod: cfg.prefer_byod,
        dir_display: sanitize_byod_dir_display(cfg.external_dir.as_deref()),
        symbols_count: items.len(),
        items,
    }
}

/// 按标的读取本地 BYOD 日线（要求 `cfg.enabled == true` 且样本数 `>= min_bars.max(35)`）。
pub fn load_byod_bars_for_symbol(
    data_dir: &Path,
    cfg: &ByodConfig,
    symbol: &str,
    min_bars: usize,
) -> Option<Vec<DailyBar>> {
    if !cfg.enabled {
        return None;
    }
    let required = min_bars.max(35);
    let norm = normalize_ashare_symbol(symbol);
    let safe_stem = safe_symbol_filename(&norm);
    let code_only = norm.split(':').next_back().unwrap_or(&norm);
    let dot_sym = crate::market::exchange_dot_symbol(&norm);

    let managed = managed_byod_dir(data_dir);
    for ext in ["csv", "parquet", "jsonl", "json"] {
        let p = managed.join(format!("{safe_stem}.{ext}"));
        if p.is_file()
            && let Ok(bars) = load_bars_from_byod_file(&p)
            && bars.len() >= required
        {
            return Some(bars);
        }
    }

    if let Some(ref ext_dir) = cfg.external_dir
        && !ext_dir.trim().is_empty()
    {
        let base = Path::new(ext_dir.trim());
        if !has_forbidden_segment(base) && base.is_dir() {
            for stem in [&safe_stem, &code_only.to_owned(), &dot_sym] {
                for ext in ["csv", "parquet", "jsonl", "json", "txt"] {
                    let p = base.join(format!("{stem}.{ext}"));
                    if p.is_file()
                        && let Ok(bars) = load_bars_from_byod_file(&p)
                        && bars.len() >= required
                    {
                        return Some(bars);
                    }
                }
            }
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use uuid::Uuid;

    #[test]
    fn byod_csv_import_and_uncompressed_parquet_roundtrip_work() {
        let tmp = std::env::temp_dir().join(format!("sd_byod_t_{}", Uuid::new_v4().simple()));
        let mut csv = String::from("date,open,high,low,close,volume\n");
        for i in 0..45 {
            let m = (i / 20) + 1;
            let d = (i % 20) + 1;
            let px = 20.0 + i as f64 * 0.2;
            csv.push_str(&format!(
                "2026-{m:02}-{d:02},{px:.2},{:.2},{:.2},{:.2},150000\n",
                px * 1.01,
                px * 0.99,
                px * 1.005
            ));
        }
        let item =
            import_byod_csv_to_data_dir(&tmp, "600036", "招商银行", &csv).expect("import csv");
        assert_eq!(item.symbol, "XSHG:600036");
        assert_eq!(item.bars_count, 45);

        let cfg = ByodConfig {
            enabled: true,
            external_dir: None,
            prefer_byod: true,
            updated_at: String::new(),
        };
        let snap = build_byod_snapshot(&tmp, &cfg);
        assert_eq!(snap.symbols_count, 1);
        let loaded = load_byod_bars_for_symbol(&tmp, &cfg, "XSHG:600036", 35).expect("load bars");
        assert_eq!(loaded.len(), 45);

        // 验证无压缩 Apache Parquet (PAR1) 编码与读取闭环
        let parquet_bytes = encode_uncompressed_parquet_bars(&loaded);
        assert_eq!(&parquet_bytes[..4], b"PAR1");
        let pq_bars = parse_byod_parquet_bytes(&parquet_bytes).expect("parse parquet");
        assert_eq!(pq_bars.len(), 45);
        assert_eq!(pq_bars[0].date, loaded[0].date);
        assert!((pq_bars[44].close - loaded[44].close).abs() < 1e-6);

        assert!(delete_byod_symbol_from_data_dir(&tmp, "600036").unwrap());
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn byod_path_guard_blocks_traversal_and_sensitive_dirs() {
        let cfg_dir = std::env::temp_dir().join(format!("sd_cfg_g_{}", Uuid::new_v4().simple()));
        let _ = fs::create_dir_all(&cfg_dir);

        assert!(validate_safe_byod_dir("../etc", &cfg_dir).is_err());
        assert!(validate_safe_byod_dir("/etc/passwd", &cfg_dir).is_err());
        assert!(validate_safe_byod_dir("C:\\Windows\\System32", &cfg_dir).is_err());
        assert!(validate_safe_byod_dir("\\\\fileserver\\share", &cfg_dir).is_err());
        assert!(validate_safe_byod_dir(&cfg_dir.to_string_lossy(), &cfg_dir).is_err());

        let disp = sanitize_byod_dir_display(Some("/tmp/my_quant_bars"));
        assert_eq!(disp, "<local-byod>/my_quant_bars");
        let _ = fs::remove_dir_all(&cfg_dir);
    }
}
