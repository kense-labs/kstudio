//! Workflow descriptions and bindings. Execution delegates to existing fleet sessions/workspaces.
use crate::api::{ApiError, ApiResult};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs::{File, OpenOptions},
    io::Read,
    path::{Component, Path, PathBuf},
};

pub const DEFAULT_TEMPLATE: &str = "parallel-lanes-example";
const LIMIT: u64 = 4 * 1024 * 1024;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Role {
    pub id: String,
    pub title: String,
    pub duty: String,
    /// Seat write policy from ARIL billets (e.g. orchestrate_only); optional on templates.
    #[serde(default)]
    pub write_policy: Option<String>,
    #[serde(default)]
    pub prompt_path: Option<String>,
    #[serde(default)]
    pub prompt_uri: Option<String>,
    #[serde(default)]
    pub depends_on: Vec<String>,
    #[serde(default)]
    pub escalates_to: Option<String>,
    #[serde(default)]
    pub evidence_glob: Option<String>,
    #[serde(default)]
    pub branch_hint: Option<String>,
    /// Historical RoleID aliases (e.g. H→I); optional on templates.
    #[serde(default)]
    pub aliases: Vec<String>,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Template {
    pub schema: String,
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub evidence_glob: Option<String>,
    pub roles: Vec<Role>,
}
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "snake_case")]
pub enum WorkspacePolicy {
    #[default]
    Worktree,
    Reuse,
    Cwd,
}
fn yes() -> bool {
    true
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Binding {
    pub role_id: String,
    #[serde(default)]
    pub agent_id: Option<String>,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub environment_ref: Option<String>,
    #[serde(default)]
    pub workspace_policy: WorkspacePolicy,
    #[serde(default = "yes")]
    pub enabled: bool,
}
impl Binding {
    fn empty(id: &str) -> Self {
        Self {
            role_id: id.into(),
            agent_id: None,
            model: None,
            environment_ref: None,
            workspace_policy: WorkspacePolicy::default(),
            enabled: true,
        }
    }
}
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "snake_case")]
pub enum State {
    #[default]
    Draft,
    Configured,
    Running,
    Blocked,
    Verifying,
    Done,
    Archived,
}
#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Run {
    pub nonce: String,
    pub status: String,
    #[serde(default)]
    pub workspace_id: Option<String>,
    #[serde(default)]
    pub session_id: Option<String>,
    #[serde(default)]
    pub message: String,
    #[serde(default)]
    pub evidence: Vec<String>,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Instance {
    pub schema: String,
    pub id: String,
    pub title: String,
    pub template_id_source: String,
    pub repo_root: Option<String>,
    pub evidence_glob: Option<String>,
    pub roles: Vec<Role>,
    pub bindings: Vec<Binding>,
    pub state: State,
    pub created_at: String,
    pub updated_at: String,
    pub revision: u64,
    #[serde(default)]
    pub runs: BTreeMap<String, Run>,
}
impl Instance {
    pub fn binding(&self, id: &str) -> Option<&Binding> {
        self.bindings.iter().find(|b| b.role_id == id)
    }
    pub fn missing(&self, role: &Role) -> Vec<String> {
        let mut missing = Vec::new();
        let binding = self.binding(&role.id);
        if self.repo_root.as_ref().is_none_or(|s| s.trim().is_empty()) {
            missing.push("仓库根目录".into());
        }
        if binding
            .and_then(|b| b.agent_id.as_ref())
            .is_none_or(|s| s.trim().is_empty())
        {
            missing.push("智能体".into());
        }
        if binding
            .and_then(|b| b.environment_ref.as_ref())
            .is_none_or(|s| s.trim().is_empty())
        {
            missing.push("环境".into());
        }
        if role
            .prompt_path
            .as_ref()
            .or(role.prompt_uri.as_ref())
            .is_none_or(|s| s.trim().is_empty())
        {
            missing.push("提示词".into());
        }
        missing
    }
    /// Enabled roles whose bindings are complete enough to start (no silent fallback).
    #[allow(dead_code)] // used by unit tests and UI readiness; start path duplicates filters for skip reasons
    pub fn startable_roles(&self) -> Vec<&Role> {
        self.roles
            .iter()
            .filter(|role| {
                self.binding(&role.id)
                    .is_some_and(|b| b.enabled && self.missing(role).is_empty())
                    && self.dependencies_ready(role)
            })
            .collect()
    }
    /// Dependency roles that are still enabled must already be `done` with evidence
    /// (when an evidence_glob is set) before this role starts.
    pub fn dependencies_ready(&self, role: &Role) -> bool {
        role.depends_on.iter().all(|dep| match self.binding(dep) {
            Some(b) if b.enabled => self.role_complete(dep),
            _ => true,
        })
    }
    /// Role id is complete: run `done`, and evidence_glob (role or instance) matches ≥1 file when set.
    pub fn role_complete(&self, role_id: &str) -> bool {
        let Some(run) = self.runs.get(role_id) else {
            return false;
        };
        if run.status != "done" {
            return false;
        }
        let Some(role) = self.roles.iter().find(|r| r.id == role_id) else {
            return false;
        };
        match self.evidence_pattern(role) {
            None => true,
            Some(_) => !run.evidence.is_empty(),
        }
    }
    /// Role glob wins; else instance glob. Empty/absent means no file gate.
    pub fn evidence_pattern<'a>(&'a self, role: &'a Role) -> Option<&'a str> {
        role.evidence_glob
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .or_else(|| {
                self.evidence_glob
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
            })
    }
    /// Scan `repo_root` for paths matching the role/instance evidence glob (relative paths).
    pub fn collect_evidence(&self, role: &Role) -> ApiResult<Vec<String>> {
        let Some(pattern) = self.evidence_pattern(role) else {
            return Ok(Vec::new());
        };
        if !relative(pattern) {
            return Err(ApiError::invalid("证据路径不能越出仓库"));
        }
        let root = self
            .repo_root
            .as_ref()
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
            .ok_or_else(|| ApiError::invalid("工作流缺少仓库根目录，无法核对证据"))?;
        let root = Path::new(root);
        if !root.is_dir() {
            return Err(ApiError::invalid(format!(
                "仓库根目录不存在：{}",
                root.display()
            )));
        }
        let mut out = Vec::new();
        walk_evidence(root, root, pattern, &mut out)?;
        out.sort();
        out.dedup();
        Ok(out)
    }
    pub fn resolve_prompt(&self, role: &Role) -> ApiResult<String> {
        if let Some(uri) = role.prompt_uri.as_ref().map(|s| s.trim()).filter(|s| !s.is_empty()) {
            let Some(body) = uri.strip_prefix("inline:") else {
                return Err(ApiError::invalid("粘贴提示词须以 inline: 开头"));
            };
            let body = body.trim();
            if body.is_empty() {
                return Err(ApiError::invalid("粘贴提示词正文不能为空"));
            }
            return Ok(body.to_string());
        }
        let path = role
            .prompt_path
            .as_ref()
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
            .ok_or_else(|| ApiError::invalid("角色缺少提示词"))?;
        let root = self
            .repo_root
            .as_ref()
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
            .ok_or_else(|| ApiError::invalid("工作流缺少仓库根目录"))?;
        let full = Path::new(root).join(path);
        std::fs::read_to_string(&full).map_err(|e| {
            ApiError::invalid(format!(
                "无法读取提示词 {}：{e}",
                full.display()
            ))
        })
    }
    pub fn active(&self) -> bool {
        self.runs
            .values()
            .any(|r| matches!(r.status.as_str(), "starting" | "running"))
    }
    fn changed(&mut self) {
        self.updated_at = now();
        self.revision += 1;
        if self.state == State::Archived {
            return;
        }
        self.state = if self.active() {
            State::Running
        } else if self
            .runs
            .values()
            .any(|r| r.status == "failed" || r.status == "blocked")
        {
            State::Blocked
        } else if !self.runs.is_empty()
            && self.bindings.iter().filter(|b| b.enabled).all(|b| {
                self.runs
                    .get(&b.role_id)
                    .is_some_and(|r| r.status == "done")
            })
        {
            State::Done
        } else if self
            .roles
            .iter()
            .filter(|r| self.binding(&r.id).is_some_and(|b| b.enabled))
            .all(|r| self.missing(r).is_empty())
            && self.bindings.iter().any(|b| b.enabled)
        {
            State::Configured
        } else {
            State::Draft
        };
    }
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Prefs {
    pub schema: String,
    pub default_template_id: String,
}
impl Default for Prefs {
    fn default() -> Self {
        Self {
            schema: "kstudio.workflow-prefs.v1".into(),
            default_template_id: DEFAULT_TEMPLATE.into(),
        }
    }
}
#[derive(Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Board {
    #[serde(default = "one")]
    version: u32,
    #[serde(default)]
    prefs: Prefs,
    #[serde(default)]
    instances: BTreeMap<String, Instance>,
    #[serde(default)]
    templates: BTreeMap<String, Template>,
}
fn one() -> u32 {
    1
}
fn now() -> String {
    chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Millis, true)
}
pub fn new_id(prefix: &str) -> ApiResult<String> {
    use ring::rand::SecureRandom;
    let mut bytes = [0u8; 12];
    ring::rand::SystemRandom::new()
        .fill(&mut bytes)
        .map_err(|_| ApiError::operation_failed("无法生成工作流标识"))?;
    Ok(format!(
        "{prefix}-{}",
        bytes.iter().map(|b| format!("{b:02x}")).collect::<String>()
    ))
}
pub fn valid_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 64
        && id
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || c == b'-' || c == b'_')
        && id.as_bytes()[0].is_ascii_alphanumeric()
}
fn relative(value: &str) -> bool {
    !value.is_empty()
        && !Path::new(value).is_absolute()
        && Path::new(value).components().all(|c| {
            !matches!(
                c,
                Component::ParentDir | Component::Prefix(_) | Component::RootDir
            )
        })
        && !value.contains(['\0', '\r', '\n'])
}

/// Match a relative path against a glob with `*` (one segment) and `**` (any depth).
fn path_matches_glob(rel: &str, pattern: &str) -> bool {
    fn split(s: &str) -> Vec<&str> {
        s.split('/').filter(|p| !p.is_empty()).collect()
    }
    fn star(pat: &str, name: &str) -> bool {
        if !pat.contains('*') {
            return pat == name;
        }
        let parts: Vec<&str> = pat.split('*').collect();
        if parts.len() == 1 {
            return pat == name;
        }
        if !name.starts_with(parts[0]) {
            return false;
        }
        let mut rest = &name[parts[0].len()..];
        for (i, part) in parts.iter().enumerate().skip(1) {
            if part.is_empty() {
                if i == parts.len() - 1 {
                    return true;
                }
                continue;
            }
            match rest.find(part) {
                Some(at) => rest = &rest[at + part.len()..],
                None => return false,
            }
        }
        rest.is_empty() || pat.ends_with('*')
    }
    fn go(path: &[&str], pat: &[&str]) -> bool {
        match (path, pat) {
            ([], []) => true,
            (_, ["**", rest @ ..]) => {
                if go(path, rest) {
                    return true;
                }
                if path.is_empty() {
                    return false;
                }
                go(&path[1..], pat)
            }
            ([p, path_rest @ ..], [s, pat_rest @ ..]) if star(s, p) => go(path_rest, pat_rest),
            _ => false,
        }
    }
    go(&split(rel), &split(pattern))
}

fn walk_evidence(
    root: &Path,
    dir: &Path,
    pattern: &str,
    out: &mut Vec<String>,
) -> ApiResult<()> {
    let entries = std::fs::read_dir(dir).map_err(|e| {
        ApiError::invalid(format!("无法读取证据目录 {}：{e}", dir.display()))
    })?;
    for entry in entries {
        let entry = entry.map_err(|e| ApiError::invalid(format!("读取目录项失败：{e}")))?;
        let path = entry.path();
        let meta = entry
            .metadata()
            .map_err(|e| ApiError::invalid(format!("读取元数据失败：{e}")))?;
        if meta.is_symlink() {
            continue;
        }
        if meta.is_dir() {
            walk_evidence(root, &path, pattern, out)?;
            continue;
        }
        if !meta.is_file() {
            continue;
        }
        let Ok(rel) = path.strip_prefix(root) else {
            continue;
        };
        let rel = rel.to_string_lossy().replace('\\', "/");
        if path_matches_glob(&rel, pattern) {
            out.push(rel);
        }
    }
    Ok(())
}
pub fn validate_roles(roles: &[Role]) -> ApiResult<()> {
    if roles.is_empty() || roles.len() > 32 {
        return Err(ApiError::invalid("工作流需要 1–32 个角色"));
    }
    let ids = roles.iter().map(|r| r.id.as_str()).collect::<BTreeSet<_>>();
    if ids.len() != roles.len() || ids.iter().any(|id| !valid_id(id)) {
        return Err(ApiError::invalid(
            "角色标识须唯一，且只能含字母、数字、下划线或连字符",
        ));
    }
    for r in roles {
        if r.title.trim().is_empty()
            || r.title.len() > 600
            || ![
                "orchestrate",
                "implement",
                "implement_remote",
                "merge_verify",
                "hard_case",
                "after_action_review",
                "docs_goals",
                "custom",
            ]
            .contains(&r.duty.as_str())
        {
            return Err(ApiError::invalid("角色名称或职责无效"));
        }
        if r.prompt_path.as_ref().is_some_and(|p| !relative(p))
            || r.prompt_path.is_some() && r.prompt_uri.is_some()
        {
            return Err(ApiError::invalid(
                "提示词路径须相对仓库根目录，且不能同时设置粘贴提示词",
            ));
        }
        if r.prompt_uri.as_ref().is_some_and(|v| {
            !v.starts_with("inline:")
                || v.len() > 256 * 1024
                || v.trim_start_matches("inline:").trim().is_empty()
        }) {
            return Err(ApiError::invalid(
                "粘贴提示词使用 inline:正文，且正文不能为空",
            ));
        }
        if r.evidence_glob.as_ref().is_some_and(|p| !relative(p)) {
            return Err(ApiError::invalid("证据路径必须相对仓库，不能越出仓库"));
        }
        let dependencies = r.depends_on.iter().collect::<BTreeSet<_>>();
        if dependencies.len() != r.depends_on.len()
            || r.depends_on
                .iter()
                .chain(r.escalates_to.iter())
                .any(|id| id == &r.id || !ids.contains(id.as_str()))
        {
            return Err(ApiError::invalid(
                "依赖或升级目标无效：须为其他已存在的角色",
            ));
        }
    }
    fn visit<'a>(
        id: &'a str,
        roles: &'a [Role],
        visiting: &mut BTreeSet<&'a str>,
        done: &mut BTreeSet<&'a str>,
    ) -> bool {
        if done.contains(id) {
            return true;
        }
        if !visiting.insert(id) {
            return false;
        }
        if !roles
            .iter()
            .find(|r| r.id == id)
            .unwrap()
            .depends_on
            .iter()
            .all(|dep| visit(dep, roles, visiting, done))
        {
            return false;
        }
        visiting.remove(id);
        done.insert(id);
        true
    }
    let mut done = BTreeSet::new();
    for r in roles {
        if !visit(&r.id, roles, &mut BTreeSet::new(), &mut done) {
            return Err(ApiError::invalid("角色依赖不能形成循环"));
        }
    }
    Ok(())
}
impl Template {
    pub fn validate(&self) -> ApiResult<()> {
        if self.schema != "kstudio.workflow-template.v1"
            || !valid_id(&self.id)
            || self.title.trim().is_empty()
        {
            return Err(ApiError::invalid("模板版本、标识或名称无效"));
        }
        if self.evidence_glob.as_ref().is_some_and(|p| !relative(p)) {
            return Err(ApiError::invalid("模板证据路径不能越出仓库"));
        }
        validate_roles(&self.roles)
    }
}
pub fn factory() -> Template {
    serde_json::from_str(include_str!(
        "../../share/workflow-templates/parallel-lanes-example.v1.json"
    ))
    .expect("checked-in workflow template")
}

#[derive(Clone)]
pub struct Store {
    dir: PathBuf,
}
fn io_error(e: impl std::fmt::Display) -> ApiError {
    ApiError::operation_failed(format!("工作流数据未保存：{e}"))
}
impl Store {
    pub fn new(profile: &Path) -> Self {
        Self {
            dir: profile.join("workflows"),
        }
    }
    fn load(&self) -> ApiResult<Board> {
        let path = self.dir.join("board.json");
        let file = match File::open(&path) {
            Ok(f) => f,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                return Ok(Board {
                    version: 1,
                    ..Board::default()
                });
            }
            Err(e) => return Err(io_error(e)),
        };
        if std::fs::symlink_metadata(&path)
            .map_err(io_error)?
            .file_type()
            .is_symlink()
            || file.metadata().map_err(io_error)?.len() > LIMIT
        {
            return Err(ApiError::invalid("工作流数据路径或大小无效，原文件已保留"));
        }
        let mut raw = Vec::new();
        file.take(LIMIT + 1)
            .read_to_end(&mut raw)
            .map_err(io_error)?;
        let board: Board = serde_json::from_slice(&raw)
            .map_err(|e| ApiError::invalid(format!("工作流数据无法读取，原文件已保留：{e}")))?;
        if raw.len() as u64 > LIMIT || board.version != 1 {
            return Err(ApiError::invalid(
                "工作流数据版本或大小尚不受支持，原文件已保留",
            ));
        }
        for template in board.templates.values() {
            template.validate()?;
        }
        Ok(board)
    }
    fn update<T>(&self, edit: impl FnOnce(&mut Board) -> ApiResult<T>) -> ApiResult<T> {
        let mut builder = std::fs::DirBuilder::new();
        builder.recursive(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            builder.mode(0o700);
        }
        builder.create(&self.dir).map_err(io_error)?;
        if std::fs::symlink_metadata(&self.dir)
            .map_err(io_error)?
            .file_type()
            .is_symlink()
        {
            return Err(ApiError::invalid("工作流目录不能是符号链接"));
        }
        let lock = self.dir.join("lock");
        if std::fs::symlink_metadata(&lock).is_ok_and(|m| m.file_type().is_symlink()) {
            return Err(ApiError::invalid("工作流锁路径无效"));
        }
        let mut options = OpenOptions::new();
        options.write(true).create(true).truncate(false);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
            options.custom_flags(libc::O_NOFOLLOW);
        }
        let lock = options.open(lock).map_err(io_error)?;
        lock.try_lock().map_err(|_| ApiError {
            code: "busy",
            message: "另一项工作流修改正在保存，请稍后重试".into(),
            hint: None,
            details: None,
        })?;
        let mut board = self.load()?;
        let result = edit(&mut board)?;
        let raw = serde_json::to_vec_pretty(&board).map_err(io_error)?;
        if raw.len() as u64 > LIMIT {
            return Err(ApiError::invalid("工作流数据超过 4 MB，未覆盖已有数据"));
        }
        crate::config::write_atomic(&self.dir.join("board.json"), &raw).map_err(io_error)?;
        Ok(result)
    }
    fn template_in(board: &Board, id: &str) -> ApiResult<Template> {
        if id == DEFAULT_TEMPLATE {
            Ok(factory())
        } else {
            board
                .templates
                .get(id)
                .cloned()
                .ok_or_else(|| ApiError::not_found(format!("模板 {id} 不存在，请重新选择默认模板")))
        }
    }
    pub fn templates(&self) -> ApiResult<(Vec<Template>, Prefs)> {
        let board = self.load()?;
        let mut templates = vec![factory()];
        templates.extend(board.templates.into_values());
        Ok((templates, board.prefs))
    }
    pub fn import_template(&self, template: Template) -> ApiResult<Template> {
        template.validate()?;
        self.update(|board| {
            if template.id == DEFAULT_TEMPLATE || board.templates.contains_key(&template.id) {
                return Err(ApiError::invalid(
                    "模板标识已存在，请使用新的标识；原模板未覆盖",
                ));
            }
            board
                .templates
                .insert(template.id.clone(), template.clone());
            Ok(template)
        })
    }
    pub fn list(&self) -> ApiResult<Vec<Instance>> {
        Ok(self.load()?.instances.into_values().collect())
    }
    pub fn get(&self, id: &str) -> ApiResult<Instance> {
        self.load()?
            .instances
            .remove(id)
            .ok_or_else(|| ApiError::not_found(format!("工作流 {id} 不存在")))
    }
    /// Scan evidence_glob for a role (or every enabled role) and mark matching runs `done`.
    pub fn verify(
        &self,
        id: &str,
        role_id: Option<String>,
        expected_revision: Option<u64>,
    ) -> ApiResult<(Instance, Vec<String>, Vec<(String, String)>)> {
        let current = self.get(id)?;
        if current.state == State::Archived {
            return Err(ApiError::invalid("已归档的工作流不能核对证据"));
        }
        let targets: Vec<String> = match role_id {
            Some(rid) => {
                if !current.roles.iter().any(|r| r.id == rid) {
                    return Err(ApiError::not_found(format!("角色 {rid} 不存在")));
                }
                vec![rid]
            }
            None => current
                .bindings
                .iter()
                .filter(|b| b.enabled)
                .map(|b| b.role_id.clone())
                .collect(),
        };
        let mut verified = Vec::new();
        let mut blocked = Vec::new();
        let mut scans: BTreeMap<String, Vec<String>> = BTreeMap::new();
        for rid in &targets {
            let role = current.roles.iter().find(|r| r.id == *rid).unwrap();
            match current.collect_evidence(role) {
                Ok(files) => {
                    if current.evidence_pattern(role).is_some() && files.is_empty() {
                        blocked.push((
                            rid.clone(),
                            format!(
                                "未找到匹配证据：{}",
                                current.evidence_pattern(role).unwrap_or("")
                            ),
                        ));
                    } else {
                        scans.insert(rid.clone(), files);
                    }
                }
                Err(e) => blocked.push((rid.clone(), e.message)),
            }
        }
        let instance = self.edit(id, expected_revision, |inst| {
            for (rid, files) in &scans {
                let run = inst.runs.entry(rid.clone()).or_insert_with(|| Run {
                    nonce: new_id("run").unwrap_or_else(|_| format!("run-{rid}")),
                    status: "done".into(),
                    workspace_id: None,
                    session_id: None,
                    message: "证据核对通过".into(),
                    evidence: Vec::new(),
                });
                run.status = "done".into();
                run.evidence = files.clone();
                run.message = if files.is_empty() {
                    "无证据 glob，已标记完成".into()
                } else {
                    format!("证据核对通过（{} 个文件）", files.len())
                };
                verified.push(rid.clone());
            }
            Ok(())
        })?;
        Ok((instance, verified, blocked))
    }
    pub fn create(
        &self,
        title: Option<String>,
        template: Option<String>,
        repo_root: Option<String>,
    ) -> ApiResult<Instance> {
        self.update(|board| {
            let template = Self::template_in(
                board,
                template
                    .as_deref()
                    .unwrap_or(&board.prefs.default_template_id),
            )?;
            template.validate()?;
            let now = now();
            let id = new_id("wf")?;
            let title = title
                .filter(|v| !v.trim().is_empty())
                .unwrap_or_else(|| format!("新工作流 {}", board.instances.len() + 1));
            let instance = Instance {
                schema: "kstudio.workflow-instance.v1".into(),
                id: id.clone(),
                title,
                template_id_source: template.id,
                repo_root,
                evidence_glob: template.evidence_glob,
                bindings: template
                    .roles
                    .iter()
                    .map(|r| Binding::empty(&r.id))
                    .collect(),
                roles: template.roles,
                state: State::Draft,
                created_at: now.clone(),
                updated_at: now,
                revision: 1,
                runs: BTreeMap::new(),
            };
            board.instances.insert(id, instance.clone());
            Ok(instance)
        })
    }
    pub fn edit(
        &self,
        id: &str,
        revision: Option<u64>,
        edit: impl FnOnce(&mut Instance) -> ApiResult<()>,
    ) -> ApiResult<Instance> {
        self.update(|board| {
            let instance = board
                .instances
                .get_mut(id)
                .ok_or_else(|| ApiError::not_found("工作流不存在"))?;
            if revision.is_some_and(|r| r != instance.revision) {
                return Err(ApiError {
                    code: "busy",
                    message: "工作流已在另一处修改，请刷新后重试".into(),
                    hint: None,
                    details: None,
                });
            }
            edit(instance)?;
            validate_roles(&instance.roles)?;
            if instance.title.trim().is_empty() || instance.title.len() > 600 {
                return Err(ApiError::invalid("工作流名称不能为空或过长"));
            }
            instance.changed();
            Ok(instance.clone())
        })
    }
    pub fn set_role(
        &self,
        id: &str,
        revision: Option<u64>,
        role: Option<Role>,
        binding: Binding,
    ) -> ApiResult<Instance> {
        self.edit(id, revision, |instance| {
            if instance.active() {
                return Err(ApiError::invalid("运行中的角色不能修改；请先结束当前会话"));
            }
            let slot = instance
                .roles
                .iter_mut()
                .find(|r| r.id == binding.role_id)
                .ok_or_else(|| ApiError::not_found("角色不存在"))?;
            if let Some(role) = role {
                if role.id != binding.role_id {
                    return Err(ApiError::invalid("角色标识不能在绑定时改变"));
                }
                *slot = role;
            }
            let target = instance
                .bindings
                .iter_mut()
                .find(|b| b.role_id == binding.role_id)
                .ok_or_else(|| ApiError::invalid("角色缺少绑定记录"))?;
            *target = binding;
            instance.runs.clear();
            Ok(())
        })
    }
    pub fn save_template(&self, id: &str, title: String) -> ApiResult<Template> {
        self.update(|board| {
            let source = board
                .instances
                .get(id)
                .ok_or_else(|| ApiError::not_found("工作流不存在"))?;
            let template = Template {
                schema: "kstudio.workflow-template.v1".into(),
                id: new_id("tpl")?,
                title,
                description: String::new(),
                evidence_glob: source.evidence_glob.clone(),
                roles: source.roles.clone(),
            };
            template.validate()?;
            board
                .templates
                .insert(template.id.clone(), template.clone());
            Ok(template)
        })
    }
    pub fn set_default(&self, id: &str) -> ApiResult<Prefs> {
        self.update(|board| {
            Self::template_in(board, id)?;
            board.prefs.default_template_id = id.into();
            Ok(board.prefs.clone())
        })
    }
    pub fn delete(&self, id: &str, confirmed: bool) -> ApiResult<Instance> {
        if !confirmed {
            return Err(ApiError::invalid(
                "请确认删除工作流记录；会话和工作区不会被删除",
            ));
        }
        self.update(|board| {
            let instance = board
                .instances
                .get(id)
                .ok_or_else(|| ApiError::not_found("工作流不存在"))?;
            if instance.active() {
                return Err(ApiError::invalid(
                    "工作流仍有运行记录，请先结束会话并核对状态",
                ));
            }
            Ok(board.instances.remove(id).unwrap())
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn fixture() -> (PathBuf, Store) {
        let root = std::env::temp_dir().join(new_id("workflow-test").unwrap());
        (root.clone(), Store::new(&root))
    }
    #[test]
    fn two_instances_and_changed_default_are_independent_and_templates_strip_bindings() {
        let (root, store) = fixture();
        let a = store.create(None, None, None).unwrap();
        let b = store.create(None, None, None).unwrap();
        assert_ne!(a.id, b.id);
        let mut binding = a.bindings[0].clone();
        binding.agent_id = Some("chosen-agent".into());
        binding.environment_ref = Some("chosen-environment".into());
        binding.model = Some("user-model".into());
        let mut role = a.roles[0].clone();
        role.title = "用户职责".into();
        store
            .set_role(&a.id, Some(a.revision), Some(role), binding)
            .unwrap();
        assert!(
            store
                .get(&b.id)
                .unwrap()
                .bindings
                .iter()
                .all(|b| b.agent_id.is_none() && b.environment_ref.is_none())
        );
        let template = store.save_template(&a.id, "我的模板".into()).unwrap();
        let raw = serde_json::to_string(&template).unwrap();
        for forbidden in ["agent_id", "environment_ref", "chosen-agent", "user-model"] {
            assert!(!raw.contains(forbidden));
        }
        store.set_default(&template.id).unwrap();
        let c = store.create(None, None, None).unwrap();
        assert_eq!(c.roles[0].title, "用户职责");
        assert!(
            c.bindings
                .iter()
                .all(|b| b.agent_id.is_none() && b.environment_ref.is_none())
        );
        assert_eq!(store.get(&b.id).unwrap().roles[0].title, b.roles[0].title);
        std::fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn templates_reject_bound_fields_and_dependency_cycles() {
        let mut raw = serde_json::to_value(factory()).unwrap();
        raw["roles"][0]["agent_id"] = serde_json::json!("some-cli");
        assert!(serde_json::from_value::<Template>(raw).is_err());
        let mut template = factory();
        template.roles[0].depends_on = vec!["C".into()];
        assert!(template.validate().is_err());
        let mut template = factory();
        template.roles[0].prompt_path = Some("../outside.md".into());
        assert!(template.validate().is_err());
        factory().validate().unwrap();
        let optional: Template = serde_json::from_str(include_str!(
            "../../share/workflow-templates/krun-abcde.v1.json"
        ))
        .unwrap();
        optional.validate().unwrap();
    }
    #[test]
    fn new_instance_stays_draft_until_bindings_and_prompt_exist() {
        let (root, store) = fixture();
        let a = store.create(None, None, None).unwrap();
        assert_eq!(a.state, State::Draft);
        let role = a.roles.iter().find(|r| r.id == "B").unwrap();
        let missing = a.missing(role);
        for need in ["仓库根目录", "智能体", "环境", "提示词"] {
            assert!(missing.iter().any(|m| m == need), "{need} in {missing:?}");
        }
        assert!(a.startable_roles().is_empty());
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn evidence_glob_gate_blocks_verify_and_dependency_start() {
        let (root, store) = fixture();
        let a = store.create(None, None, None).unwrap();
        let evidence_dir = root.join(".kstudio/evidence/t1");
        std::fs::create_dir_all(&evidence_dir).unwrap();
        store
            .edit(&a.id, None, |inst| {
                inst.repo_root = Some(root.to_string_lossy().into());
                inst.evidence_glob = Some(".kstudio/evidence/*/handoff.json".into());
                if let Some(r) = inst.roles.iter_mut().find(|r| r.id == "B") {
                    r.prompt_uri = Some("inline:build".into());
                }
                if let Some(b) = inst.bindings.iter_mut().find(|b| b.role_id == "B") {
                    b.agent_id = Some("claude".into());
                    b.environment_ref = Some("mac-dev".into());
                    b.workspace_policy = WorkspacePolicy::Cwd;
                }
                Ok(())
            })
            .unwrap();
        let (inst, verified, blocked) = store.verify(&a.id, Some("B".into()), None).unwrap();
        assert!(verified.is_empty(), "{verified:?}");
        assert_eq!(blocked.len(), 1, "{blocked:?}");
        assert!(!inst.role_complete("B"));
        std::fs::write(evidence_dir.join("handoff.json"), "{}").unwrap();
        let (inst, verified, blocked) = store.verify(&a.id, Some("B".into()), None).unwrap();
        assert_eq!(verified, vec!["B".to_string()]);
        assert!(blocked.is_empty());
        assert!(inst.role_complete("B"));
        assert!(inst
            .runs
            .get("B")
            .unwrap()
            .evidence
            .iter()
            .any(|p| p.ends_with("handoff.json")));
        // M still waits on R even after B evidence is done.
        let m = inst.roles.iter().find(|r| r.id == "M").unwrap();
        assert!(!inst.dependencies_ready(m));
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn path_glob_star_and_doublestar() {
        assert!(path_matches_glob(
            ".kstudio/evidence/t1/handoff.json",
            ".kstudio/evidence/*/handoff.json"
        ));
        assert!(path_matches_glob(
            "a/b/c/handoff.json",
            "**/handoff.json"
        ));
        assert!(!path_matches_glob(
            ".kstudio/evidence/t1/other.json",
            ".kstudio/evidence/*/handoff.json"
        ));
    }

    #[test]
    fn startable_roles_require_full_binding_and_ready_dependencies() {
        let (root, store) = fixture();
        let a = store.create(None, None, None).unwrap();
        let prompt = root.join("prompt.md");
        std::fs::write(&prompt, "do the work").unwrap();
        let mut role_b = a.roles.iter().find(|r| r.id == "B").unwrap().clone();
        role_b.prompt_uri = Some("inline:build it".into());
        let binding_b = Binding {
            role_id: "B".into(),
            agent_id: Some("claude".into()),
            model: None,
            environment_ref: Some("mac-dev".into()),
            workspace_policy: WorkspacePolicy::Cwd,
            enabled: true,
        };
        store
            .edit(&a.id, None, |inst| {
                inst.repo_root = Some(root.to_string_lossy().into());
                if let Some(r) = inst.roles.iter_mut().find(|r| r.id == "B") {
                    *r = role_b.clone();
                }
                if let Some(b) = inst.bindings.iter_mut().find(|b| b.role_id == "B") {
                    *b = binding_b.clone();
                }
                Ok(())
            })
            .unwrap();
        let a = store.get(&a.id).unwrap();
        assert_eq!(
            a.startable_roles()
                .iter()
                .map(|r| r.id.as_str())
                .collect::<Vec<_>>(),
            vec!["B"]
        );
        // M depends on B+R; with only B ready, M stays unstartable.
        assert!(!a
            .startable_roles()
            .iter()
            .any(|r| r.id == "M"));
        assert_eq!(a.resolve_prompt(a.roles.iter().find(|r| r.id == "B").unwrap()).unwrap(), "build it");
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn stale_edits_and_corrupt_data_never_overwrite_existing_records() {
        let (root, store) = fixture();
        let a = store.create(None, None, None).unwrap();
        store
            .edit(&a.id, Some(1), |i| {
                i.title = "新名称".into();
                Ok(())
            })
            .unwrap();
        assert_eq!(
            store.edit(&a.id, Some(1), |_| Ok(())).unwrap_err().code,
            "busy"
        );
        assert!(store.delete(&a.id, false).is_err());
        assert_eq!(store.get(&a.id).unwrap().title, "新名称");
        let path = store.dir.join("board.json");
        std::fs::write(&path, b"{bad").unwrap();
        assert!(store.create(None, None, None).is_err());
        assert_eq!(std::fs::read(path).unwrap(), b"{bad");
        std::fs::remove_dir_all(root).unwrap();
    }
}
