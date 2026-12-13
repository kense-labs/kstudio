//! Localized strings for the KStudio custom installer (zh-CN and en-US).

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Locale {
    ZhCn,
    EnUs,
}

impl Locale {
    pub fn detect(override_locale: Option<&str>) -> Self {
        if let Some(raw) = override_locale {
            return Self::from_tag(raw);
        }
        for key in ["LC_ALL", "LC_MESSAGES", "LANG"] {
            if let Ok(value) = std::env::var(key)
                && !value.is_empty()
                && value != "C"
                && value != "POSIX"
            {
                return Self::from_tag(&value);
            }
        }
        #[cfg(target_os = "macos")]
        if let Ok(output) = std::process::Command::new("/usr/bin/defaults").args(["read", "-g", "AppleLanguages"]).output()
            && output.status.success()
        {
            let text = String::from_utf8_lossy(&output.stdout);
            for line in text.lines() {
                let trimmed = line.trim().trim_matches(|c| c == '"' || c == ',' || c == '(' || c == ')');
                if !trimmed.is_empty() {
                    return Self::from_tag(trimmed);
                }
            }
        }
        Self::EnUs
    }

    pub fn from_tag(tag: &str) -> Self {
        let lower = tag.trim().to_ascii_lowercase();
        if lower.starts_with("zh") { Self::ZhCn } else { Self::EnUs }
    }

    pub fn strings(self) -> Strings {
        match self {
            Self::ZhCn => Strings {
                window_title: "KStudio 安装程序",
                product_name: "KStudio",
                tagline: "创  造  无  限  可  能",
                tagline_compact: "创造无限可能",
                install_cta: "立即使用",
                open_cta: "打开 KStudio",
                retry_cta: "重试安装",
                back_cta: "返回",
                agree_prefix: "已阅读并同意 KStudio ",
                license_label: "许可协议",
                agree_and: " 和 ",
                privacy_label: "隐私政策",
                agree_checkbox_aria: "已阅读并同意 KStudio 许可协议和隐私政策",
                agree_required_hint: "请先阅读并勾选同意许可协议和隐私政策",
                status_fetching: "正在获取 KStudio 安装信息...",
                status_downloading: "KStudio 下载中...",
                status_verifying: "KStudio 校验中...",
                status_installing: "KStudio 安装中...",
                status_launching: "KStudio 启动中...",
                status_done: "KStudio 已安装完成",
                status_failed_prefix: "安装失败：",
            },
            Self::EnUs => Strings {
                window_title: "KStudio Installer",
                product_name: "KStudio",
                tagline: "Create Without Limits",
                tagline_compact: "Create Without Limits",
                install_cta: "Install & Open",
                open_cta: "Open KStudio",
                retry_cta: "Retry",
                back_cta: "Back",
                agree_prefix: "I have read and agree to the KStudio ",
                license_label: "License Agreement",
                agree_and: " and ",
                privacy_label: "Privacy Policy",
                agree_checkbox_aria: "I have read and agree to the KStudio License Agreement and Privacy Policy",
                agree_required_hint: "Please read and accept the License Agreement and Privacy Policy first",
                status_fetching: "Checking KStudio release...",
                status_downloading: "Downloading KStudio...",
                status_verifying: "Verifying KStudio...",
                status_installing: "Installing KStudio...",
                status_launching: "Launching KStudio...",
                status_done: "KStudio is ready",
                status_failed_prefix: "Installation failed: ",
            },
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Strings {
    pub window_title: &'static str,
    pub product_name: &'static str,
    pub tagline: &'static str,
    pub tagline_compact: &'static str,
    pub install_cta: &'static str,
    pub open_cta: &'static str,
    pub retry_cta: &'static str,
    pub back_cta: &'static str,
    pub agree_prefix: &'static str,
    pub license_label: &'static str,
    pub agree_and: &'static str,
    pub privacy_label: &'static str,
    pub agree_checkbox_aria: &'static str,
    pub agree_required_hint: &'static str,
    pub status_fetching: &'static str,
    pub status_downloading: &'static str,
    pub status_verifying: &'static str,
    pub status_installing: &'static str,
    pub status_launching: &'static str,
    pub status_done: &'static str,
    pub status_failed_prefix: &'static str,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn locale_tag_maps_chinese_and_english() {
        assert_eq!(Locale::from_tag("zh-CN"), Locale::ZhCn);
        assert_eq!(Locale::from_tag("zh_Hans_CN.UTF-8"), Locale::ZhCn);
        assert_eq!(Locale::from_tag("zh-TW"), Locale::ZhCn);
        assert_eq!(Locale::from_tag("en-US"), Locale::EnUs);
        assert_eq!(Locale::from_tag("ja-JP"), Locale::EnUs);
    }
}
