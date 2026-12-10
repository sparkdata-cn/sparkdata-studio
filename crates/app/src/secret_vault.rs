//! 本机私密凭据存储保险库（Windows DPAPI 系统级用户加密 / Unix 0o600 限权隔离存储）。
//! 杜绝在未启用系统加密的环境下将明文 JSON 虚假宣传为「加密落盘」，并支持旧版明文配置无感升级。

#[cfg(target_os = "windows")]
use base64::{Engine as _, engine::general_purpose::STANDARD as B64};

pub const DPAPI_PREFIX: &str = "dpapi:v1:";

/// 返回当前运行平台的真实凭据落盘保护模式代码（供前端与设置页诚实展示）。
pub fn storage_mode() -> &'static str {
    #[cfg(target_os = "windows")]
    {
        "os_encrypted_dpapi"
    }
    #[cfg(not(target_os = "windows"))]
    {
        "file_permission_0600"
    }
}

/// 返回当前运行平台的真实凭据落盘保护中文说明（严格与底层能力一致，零夸大）。
pub fn storage_label_zh() -> &'static str {
    #[cfg(target_os = "windows")]
    {
        "Windows DPAPI 系统级加密存储"
    }
    #[cfg(not(target_os = "windows"))]
    {
        "本机限权隔离存储 (0o600)"
    }
}

/// 返回当前平台设置页的诚实安全边界提示文案。
pub fn security_notice_zh() -> &'static str {
    #[cfg(target_os = "windows")]
    {
        "API Key 与 Webhook 地址在本机经 Windows DPAPI 绑定当前系统账户加密落盘，绝不写入导出包或向大模型透传。"
    }
    #[cfg(not(target_os = "windows"))]
    {
        "API Key 与 Webhook 地址仅以本机用户限权文件（0o600）隔离保存，未启用额外静态加密，请勿将配置目录同步至公有网盘。"
    }
}

#[cfg(target_os = "windows")]
mod win_dpapi {
    use super::*;
    use std::ptr;

    #[repr(C)]
    struct DataBlob {
        cb_data: u32,
        pb_data: *mut u8,
    }

    const CRYPTPROTECT_UI_FORBIDDEN: u32 = 0x1;
    const ENTROPY: &[u8] = b"sparkdata-studio-local-secret-v1";

    #[link(name = "crypt32")]
    unsafe extern "system" {
        fn CryptProtectData(
            p_data_in: *const DataBlob,
            sz_data_descr: *const u16,
            p_optional_entropy: *const DataBlob,
            pv_reserved: *mut core::ffi::c_void,
            p_prompt_struct: *const core::ffi::c_void,
            dw_flags: u32,
            p_data_out: *mut DataBlob,
        ) -> i32;

        fn CryptUnprotectData(
            p_data_in: *const DataBlob,
            ppsz_data_descr: *mut *mut u16,
            p_optional_entropy: *const DataBlob,
            pv_reserved: *mut core::ffi::c_void,
            p_prompt_struct: *const core::ffi::c_void,
            dw_flags: u32,
            p_data_out: *mut DataBlob,
        ) -> i32;
    }

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn LocalFree(h_mem: *mut core::ffi::c_void) -> *mut core::ffi::c_void;
    }

    pub fn protect(plain: &str) -> Result<String, String> {
        if plain.is_empty() {
            return Ok(String::new());
        }
        let mut in_buf = plain.as_bytes().to_vec();
        let mut ent_buf = ENTROPY.to_vec();
        let in_blob = DataBlob {
            cb_data: in_buf.len() as u32,
            pb_data: in_buf.as_mut_ptr(),
        };
        let ent_blob = DataBlob {
            cb_data: ent_buf.len() as u32,
            pb_data: ent_buf.as_mut_ptr(),
        };
        let mut out_blob = DataBlob {
            cb_data: 0,
            pb_data: ptr::null_mut(),
        };
        let ok = unsafe {
            CryptProtectData(
                &in_blob,
                ptr::null(),
                &ent_blob,
                ptr::null_mut(),
                ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out_blob,
            )
        };
        if ok == 0 || out_blob.pb_data.is_null() {
            return Err("dpapi_encrypt_failed".into());
        }
        let cipher =
            unsafe { std::slice::from_raw_parts(out_blob.pb_data, out_blob.cb_data as usize) }
                .to_vec();
        unsafe {
            let _ = LocalFree(out_blob.pb_data as *mut core::ffi::c_void);
        }
        Ok(format!("{DPAPI_PREFIX}{}", B64.encode(cipher)))
    }

    pub fn unprotect(stored: &str) -> Result<String, String> {
        if stored.is_empty() {
            return Ok(String::new());
        }
        let Some(b64_part) = stored.strip_prefix(DPAPI_PREFIX) else {
            // 兼容旧版未加密配置：原样读取，下次保存时自动升级为 DPAPI 密文
            return Ok(stored.to_owned());
        };
        let mut cipher = B64
            .decode(b64_part.trim())
            .map_err(|_| "dpapi_invalid_base64".to_owned())?;
        if cipher.is_empty() {
            return Ok(String::new());
        }
        let mut ent_buf = ENTROPY.to_vec();
        let in_blob = DataBlob {
            cb_data: cipher.len() as u32,
            pb_data: cipher.as_mut_ptr(),
        };
        let ent_blob = DataBlob {
            cb_data: ent_buf.len() as u32,
            pb_data: ent_buf.as_mut_ptr(),
        };
        let mut out_blob = DataBlob {
            cb_data: 0,
            pb_data: ptr::null_mut(),
        };
        let ok = unsafe {
            CryptUnprotectData(
                &in_blob,
                ptr::null_mut(),
                &ent_blob,
                ptr::null_mut(),
                ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out_blob,
            )
        };
        if ok == 0 || out_blob.pb_data.is_null() {
            return Err("dpapi_decrypt_failed".into());
        }
        let plain_bytes =
            unsafe { std::slice::from_raw_parts(out_blob.pb_data, out_blob.cb_data as usize) }
                .to_vec();
        unsafe {
            let _ = LocalFree(out_blob.pb_data as *mut core::ffi::c_void);
        }
        String::from_utf8(plain_bytes).map_err(|_| "dpapi_invalid_utf8".into())
    }
}

/// 将明文敏感凭据封装为当前平台落盘格式（Windows 为 `dpapi:v1:...`，Unix 为 `0o600` 文件内的原值）。
pub fn seal_secret(plain: &str) -> Result<String, String> {
    let trimmed = plain.trim();
    if trimmed.is_empty() {
        return Ok(String::new());
    }
    if trimmed.starts_with(DPAPI_PREFIX) {
        return Ok(trimmed.to_owned());
    }
    #[cfg(target_os = "windows")]
    {
        win_dpapi::protect(trimmed)
    }
    #[cfg(not(target_os = "windows"))]
    {
        Ok(trimmed.to_owned())
    }
}

/// 解封磁盘已保存的敏感凭据。
pub fn open_secret(stored: &str) -> Result<String, String> {
    let trimmed = stored.trim();
    if trimmed.is_empty() {
        return Ok(String::new());
    }
    #[cfg(target_os = "windows")]
    {
        win_dpapi::unprotect(trimmed)
    }
    #[cfg(not(target_os = "windows"))]
    {
        if trimmed.starts_with(DPAPI_PREFIX) {
            Err("dpapi_secret_not_portable_to_unix".into())
        } else {
            Ok(trimmed.to_owned())
        }
    }
}

pub fn seal_opt_secret(opt: &Option<String>) -> Result<Option<String>, String> {
    match opt {
        Some(v) if !v.trim().is_empty() => Ok(Some(seal_secret(v)?)),
        _ => Ok(None),
    }
}

pub fn open_opt_secret(opt: Option<String>) -> Option<String> {
    opt.and_then(|v| open_secret(&v).ok())
        .filter(|s| !s.trim().is_empty())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn secret_vault_roundtrip_and_honest_mode_labels() {
        let sample = "test_credential_placeholder_987654321";
        let sealed = seal_secret(sample).expect("seal secret");
        #[cfg(target_os = "windows")]
        {
            assert!(sealed.starts_with(DPAPI_PREFIX));
            assert!(!sealed.contains(sample));
            assert_eq!(storage_mode(), "os_encrypted_dpapi");
        }
        #[cfg(not(target_os = "windows"))]
        {
            assert_eq!(sealed, sample);
            assert_eq!(storage_mode(), "file_permission_0600");
        }
        let opened = open_secret(&sealed).expect("open secret");
        assert_eq!(opened, sample);
        assert_eq!(seal_secret("  ").unwrap(), "");
    }
}
