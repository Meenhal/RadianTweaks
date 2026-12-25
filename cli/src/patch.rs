//! radianpatch, which does everything that changes Radian or RadianTweaks' own files.
use std::{env, fs, path::PathBuf, process::Command};

use anyhow::{Context, Result, bail};
use serde::Deserialize;

#[derive(Deserialize)]
pub struct Status {
    pub app: String,
    pub radian: Option<String>,
    pub patched: bool,
    pub open: bool,
    pub installed: Option<String>,
    pub staged: Option<String>,
}

pub fn home() -> PathBuf {
    env::var_os("RADIANPATCH_HOME").filter(|home| !home.is_empty()).map(PathBuf::from)
        .unwrap_or_else(|| env::home_dir().unwrap_or_default().join("Library/Application Support/RadianTweaks"))
}

fn tool(arguments: &[&str]) -> Command {
    let mut command = Command::new(home().join("bin/radianpatch"));
    command.args(arguments);
    command
}

const MISSING: &str = "RadianTweaks isn't installed properly. Run install.sh again.";

/// Runs it with its output shown. It has already said what went wrong when it fails.
pub fn run(arguments: &[&str]) -> Result<()> {
    if tool(arguments).status().context(MISSING)?.success() { Ok(()) } else { std::process::exit(1) }
}

pub fn status() -> Result<Status> {
    let output = tool(&["status"]).output().context(MISSING)?;
    if !output.status.success() { bail!(MISSING) }
    Ok(serde_json::from_slice(&output.stdout)?)
}

pub fn safe_mode() -> bool {
    let Ok(output) = Command::new("/usr/bin/plutil").args(["-extract", "level", "raw", "-o", "-"]).arg(home().join("safe-mode.plist")).output() else { return false };
    String::from_utf8_lossy(&output.stdout).trim().parse::<i32>().is_ok_and(|level| level > 0)
}

pub fn manifest() -> Result<String> {
    fs::read_to_string(home().join("patches.json")).context(MISSING)
}
