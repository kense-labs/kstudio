//! KStudio 的智能体技能（skills/kstudio）：指导 Claude Code、Codex、Hermes
//! 等智能体使用 `kstudio` 命令。技能嵌入二进制，`kstudio skill install`
//! 会安装与当前 KStudio 版本匹配的内容。

use std::path::{Path, PathBuf};

use serde::Serialize;

use crate::config::display_path;

/// 技能文件及其在技能目录中的相对路径。
pub const FILES: &[(&str, &str)] = &[
    ("SKILL.md", include_str!("../skills/kstudio/SKILL.md")),
    (
        "references/sessions-and-boxes.md",
        include_str!("../skills/kstudio/references/sessions-and-boxes.md"),
    ),
    (
        "references/github.md",
        include_str!("../skills/kstudio/references/github.md"),
    ),
    (
        "references/workspaces.md",
        include_str!("../skills/kstudio/references/workspaces.md"),
    ),
    (
        "references/runners.md",
        include_str!("../skills/kstudio/references/runners.md"),
    ),
    (
        "references/machines.md",
        include_str!("../skills/kstudio/references/machines.md"),
    ),
    (
        "references/cloud-and-vms.md",
        include_str!("../skills/kstudio/references/cloud-and-vms.md"),
    ),
];

/// 技能目录名，与 SKILL.md 中的 `name:` 一致。
const NAME: &str = "kstudio";

/// SKILL.md 前置元数据中的来源标识，用于区分 KStudio 技能与用户同名技能。
const MARK: &str = "source: https://github.com/kense-labs/kstudio/tree/main/skills/kstudio";

/// Where agents look for skills, under the home folder: the agent, the folder
/// that says it's on this computer, and its skills folder.
const AGENTS: &[(&str, &str, &str)] = &[
    ("claude", ".claude", ".claude/skills"),
    // Codex's personal skills are in the folder several agents share.
    ("codex", ".codex", ".agents/skills"),
    ("opencode", ".config/opencode", ".config/opencode/skills"),
    ("gemini", ".gemini", ".gemini/skills"),
    ("pi", ".pi", ".pi/agent/skills"),
    ("hermes", ".hermes", ".hermes/skills"),
    // That folder for any other agent that reads it: only when asked for, so
    // one that reads it and its own doesn't get the skill twice.
    ("agents", ".agents", ".agents/skills"),
];

#[derive(Debug, Serialize)]
pub struct Outcome {
    /// The agent, or "dir" for a folder given with --dir.
    pub agent: String,
    /// The skill's folder.
    pub path: String,
    /// "installed" | "updated" | "removed" | "skipped" (something else is
    /// there) | "failed"
    pub result: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub note: Option<String>,
}

/// The skills folders to use: `dir`, the agents asked for, or by default the
/// agents found on this computer (installing) or the folders that have the
/// skill (removing).
pub fn targets(
    agents: &[String],
    dir: Option<PathBuf>,
    installing: bool,
) -> Result<Vec<(String, PathBuf)>, String> {
    if let Some(dir) = dir {
        return Ok(vec![("dir".into(), dir)]);
    }
    let home = dirs::home_dir().ok_or("无法确定你的用户主目录，请传入 --dir。")?;
    let known = || {
        AGENTS
            .iter()
            .map(|(id, ..)| *id)
            .collect::<Vec<_>>()
            .join(", ")
    };
    if !agents.is_empty() {
        return agents
            .iter()
            .map(
                |a| match AGENTS.iter().find(|(id, ..)| id.eq_ignore_ascii_case(a)) {
                    Some((id, _, skills)) => Ok((id.to_string(), home.join(skills))),
                    None => Err(format!(
                        "KStudio 不认识智能体“{a}”（支持：{}）。其他智能体请用 --dir 指定技能目录。",
                        known()
                    )),
                },
            )
            .collect::<Result<_, String>>()
            .map(once);
    }
    let found: Vec<_> = AGENTS
        .iter()
        .filter(|(id, marker, skills)| {
            if installing {
                *id != "agents" && home.join(marker).is_dir()
            } else {
                std::fs::symlink_metadata(home.join(skills).join(NAME)).is_ok()
            }
        })
        .map(|(id, _, skills)| (id.to_string(), home.join(skills)))
        .collect();
    if found.is_empty() && installing {
        return Err(format!(
            "未在此电脑上找到智能体，请使用 --agent（{}）或 --dir。",
            known()
        ));
    }
    Ok(once(found))
}

/// Each folder once: `codex` and `agents` are the same one.
fn once(mut targets: Vec<(String, PathBuf)>) -> Vec<(String, PathBuf)> {
    let mut seen = std::collections::HashSet::new();
    targets.retain(|(_, dir)| seen.insert(dir.clone()));
    targets
}

/// Writes the skill into a skills folder, replacing an older version of it.
pub fn install(agent: String, skills: &Path) -> Outcome {
    let dir = skills.join(NAME);
    let mut out = Outcome {
        agent,
        path: display_path(&dir),
        result: "installed",
        note: None,
    };
    match state(&dir) {
        State::Absent => {}
        State::Ours => out.result = "updated",
        State::Link(to) => {
            return out.skipped(format!(
                "它是指向 {} 的链接，已保持原样。",
                display_path(&to)
            ));
        }
        State::Other => {
            return out.skipped("该位置已有其他内容（可能是你自己的技能），已保持原样。".into());
        }
    }
    if let Err(e) = write(&dir, out.result == "updated") {
        out.result = "failed";
        out.note = Some(e);
    }
    out
}

fn write(dir: &Path, replacing: bool) -> Result<(), String> {
    // A fresh copy, so files an older version had and this one doesn't go.
    if replacing {
        std::fs::remove_dir_all(dir).map_err(|e| format!("{}: {e}", display_path(dir)))?;
    }
    for (path, text) in FILES {
        let file = dir.join(path);
        std::fs::create_dir_all(file.parent().unwrap_or(dir))
            .and_then(|()| std::fs::write(&file, text))
            .map_err(|e| format!("{}: {e}", display_path(&file)))?;
    }
    Ok(())
}

/// Takes the skill out of a skills folder.
pub fn remove(agent: String, skills: &Path) -> Outcome {
    let dir = skills.join(NAME);
    let mut out = Outcome {
        agent,
        path: display_path(&dir),
        result: "removed",
        note: None,
    };
    match state(&dir) {
        State::Absent => out.note = Some("该位置原本就没有此技能。".into()),
        State::Ours => {
            if let Err(e) = std::fs::remove_dir_all(&dir) {
                out.result = "failed";
                out.note = Some(e.to_string());
            }
        }
        State::Link(to) => {
            return out.skipped(format!(
                "它是指向 {} 的链接，已保持原样。",
                display_path(&to)
            ));
        }
        State::Other => return out.skipped("这不是 KStudio 的技能，已保持原样。".into()),
    }
    out
}

impl Outcome {
    fn skipped(mut self, note: String) -> Self {
        self.result = "skipped";
        self.note = Some(note);
        self
    }
}

enum State {
    Absent,
    /// A copy `install` wrote.
    Ours,
    /// A link, such as one to a checkout's skills/kstudio: the user's to change.
    Link(PathBuf),
    Other,
}

fn state(dir: &Path) -> State {
    match std::fs::symlink_metadata(dir) {
        Err(_) => State::Absent,
        Ok(m) if m.file_type().is_symlink() => {
            State::Link(std::fs::read_link(dir).unwrap_or_default())
        }
        Ok(m)
            if m.is_dir()
                && std::fs::read_to_string(dir.join("SKILL.md"))
                    .is_ok_and(|s| s.contains(MARK)) =>
        {
            State::Ours
        }
        Ok(_) => State::Other,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bundles_every_file_in_the_folder() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("skills")
            .join(NAME);
        let mut on_disk = Vec::new();
        let mut stack = vec![root.clone()];
        while let Some(dir) = stack.pop() {
            for entry in std::fs::read_dir(&dir).unwrap().flatten() {
                let path = entry.path();
                if entry.file_name().to_string_lossy().starts_with('.') {
                    continue;
                } else if path.is_dir() {
                    stack.push(path);
                } else {
                    on_disk.push(
                        path.strip_prefix(&root)
                            .unwrap()
                            .to_string_lossy()
                            .replace('\\', "/"),
                    );
                }
            }
        }
        on_disk.sort();
        let mut bundled: Vec<String> = FILES.iter().map(|(p, _)| p.to_string()).collect();
        bundled.sort();
        assert_eq!(on_disk, bundled, "skills/kstudio 与 skill::FILES 不一致");
    }

    #[test]
    fn frontmatter_is_valid() {
        let skill = FILES[0].1;
        let front = skill
            .strip_prefix("---\n")
            .and_then(|s| s.split_once("\n---\n"))
            .map(|(f, _)| f)
            .expect("SKILL.md starts with frontmatter");
        assert!(front.lines().any(|l| l == format!("name: {NAME}")));
        let description = front
            .lines()
            .find_map(|l| l.strip_prefix("description: "))
            .expect("a description");
        assert!(
            !description.is_empty() && description.chars().count() <= 1024,
            "a description of at most 1024 characters"
        );
        assert!(front.contains(MARK));
    }

    #[test]
    fn links_point_at_bundled_files() {
        for (path, text) in FILES {
            let base = Path::new(path).parent().unwrap();
            for link in text
                .split("](")
                .skip(1)
                .filter_map(|s| s.split_once(')'))
                .map(|(l, _)| l)
            {
                if link.starts_with("http") {
                    continue;
                }
                let file = link.split('#').next().unwrap();
                let target = base.join(file).to_string_lossy().replace('\\', "/");
                assert!(
                    FILES.iter().any(|(p, _)| *p == target),
                    "{path} links to {link}, which isn't bundled"
                );
            }
        }
    }

    #[test]
    fn installs_updates_and_removes() {
        let skills = std::env::temp_dir().join(format!("kstudio-skill-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&skills);
        let dir = skills.join(NAME);

        assert_eq!(install("dir".into(), &skills).result, "installed");
        for (path, text) in FILES {
            assert_eq!(std::fs::read_to_string(dir.join(path)).unwrap(), *text);
        }
        std::fs::write(
            dir.join("references").join("old.md"),
            "from an older version",
        )
        .unwrap();
        assert_eq!(install("dir".into(), &skills).result, "updated");
        assert!(
            !dir.join("references").join("old.md").exists(),
            "an update leaves no stale files"
        );

        assert_eq!(remove("dir".into(), &skills).result, "removed");
        assert!(!dir.exists());
        assert!(
            remove("dir".into(), &skills).note.is_some(),
            "removing it again says it wasn't there"
        );

        // A skill of the user's own with the same name stays.
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(
            dir.join("SKILL.md"),
            "---\nname: kstudio\ndescription: mine\n---\n",
        )
        .unwrap();
        assert_eq!(install("dir".into(), &skills).result, "skipped");
        assert_eq!(remove("dir".into(), &skills).result, "skipped");
        assert_eq!(
            std::fs::read_to_string(dir.join("SKILL.md")).unwrap(),
            "---\nname: kstudio\ndescription: mine\n---\n"
        );

        let _ = std::fs::remove_dir_all(&skills);
    }

    #[test]
    fn knows_the_agents_asked_for() {
        let t = targets(&["Claude".into(), "hermes".into()], None, true).unwrap();
        assert_eq!(
            t.iter().map(|(a, _)| a.as_str()).collect::<Vec<_>>(),
            ["claude", "hermes"]
        );
        assert!(t[1].1.ends_with(".hermes/skills"));
        assert!(targets(&["nope".into()], None, true).is_err());
        // Codex's folder is the shared one, and a folder is used once.
        let t = targets(&["codex".into(), "agents".into()], None, true).unwrap();
        assert_eq!(t.len(), 1);
        assert!(t[0].1.ends_with(".agents/skills"));
        let dir = PathBuf::from("/tmp/skills");
        assert_eq!(
            targets(&[], Some(dir.clone()), true).unwrap(),
            vec![("dir".to_string(), dir)]
        );
    }

    /// Hermes and the shared `.agents` folder are skill readers, not CLIs
    /// KStudio starts; every other target must exist in the registry.
    #[test]
    fn skill_targets_match_the_agent_registry() {
        for (id, _, _) in AGENTS {
            if *id == "hermes" || *id == "agents" {
                continue;
            }
            assert!(
                crate::fleet::sessions::agent(id).is_some(),
                "skill 目标 {id} 不在 AGENTS 注册表中"
            );
        }
    }
}
