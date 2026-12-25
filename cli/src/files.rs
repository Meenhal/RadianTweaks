//! Saving which tweaks are on, and loading them again.
use std::{fs, path::{Path, PathBuf}};

use anyhow::{Context, Result};
use serde_json::{Map, Value};

use crate::{prefs, tweaks};

pub fn export(path: Option<PathBuf>) -> Result<()> {
    let on: Map<String, Value> = tweaks::all()?.into_iter().map(|tweak| { let on = prefs::get(&tweak.key); (tweak.key, on.into()) }).collect();
    let text = serde_json::to_string_pretty(&serde_json::json!({ "tweaks": on }))? + "\n";
    let Some(path) = path else { print!("{text}"); return Ok(()) };
    fs::write(&path, text).with_context(|| format!("Can't write {}", path.display()))?;
    println!("Saved to {}", path.display());
    Ok(())
}

pub fn import(path: &Path) -> Result<()> {
    let text = fs::read_to_string(path).with_context(|| format!("Can't read {}", path.display()))?;
    let file: Value = serde_json::from_str(&text).ok().unwrap_or_default();
    let saved = file["tweaks"].as_object().with_context(|| format!("{} isn't a file from `radiantweaks export`", path.display()))?;
    let known = tweaks::all()?;
    let mut count = 0;
    for (key, on) in saved {
        // A tweak from a newer version, or one that's gone, is left out.
        let Some(on) = on.as_bool().filter(|_| known.iter().any(|tweak| &tweak.key == key)) else { println!("Skipped {key}"); continue };
        prefs::set(key, on)?;
        count += 1;
    }
    println!("Loaded {count} tweaks from {}", path.display());
    Ok(())
}
