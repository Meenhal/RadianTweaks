use anyhow::{Result, bail};
use serde::Deserialize;

use crate::{patch, prefs};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Tweak {
    pub key: String,
    title: String,
    detail: String,
    section: String,
    on_by_default: bool,
}

impl Tweak {
    pub fn is_on(&self) -> bool { prefs::get(&self.key).unwrap_or(self.on_by_default) }
}

fn paused() -> bool { prefs::get("paused").unwrap_or(false) }

#[derive(Deserialize)]
struct Manifest { patches: Vec<Tweak> }

/// In the order Settings shows them.
pub fn all() -> Result<Vec<Tweak>> { Ok(serde_json::from_str::<Manifest>(&patch::manifest()?)?.patches) }

fn plain(name: &str) -> String { name.chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect() }

/// Finds each by key or title, ignoring case, spaces and punctuation. Fails before anything changes.
fn find<'a>(all: &'a [Tweak], names: &[String]) -> Result<Vec<&'a Tweak>> {
    names.iter().map(|name| {
        let wanted = plain(name);
        if let Some(tweak) = all.iter().find(|t| plain(&t.key) == wanted || plain(&t.title) == wanted) { return Ok(tweak) }
        let close: Vec<_> = all.iter().filter(|t| !wanted.is_empty() && plain(&t.title).contains(&wanted)).map(|t| t.title.as_str()).collect();
        if close.is_empty() { bail!("There's no tweak called {name}. `radiantweaks list` shows them all.") }
        bail!("There's no tweak called {name}. Did you mean {}?", close.join(" or "))
    }).collect()
}

pub fn list() -> Result<()> {
    let mut section = String::new();
    if paused() { println!("Every tweak is off until `radiantweaks resume`.\n") }
    for tweak in all()? {
        if tweak.section != section {
            if !section.is_empty() { println!() }
            println!("{}", tweak.section);
        }
        let line = format!("  {} {:<32} {}", if tweak.is_on() { "●" } else { "○" }, tweak.title, tweak.detail);
        println!("{}", line.trim_end());
        section = tweak.section;
    }
    Ok(())
}

pub fn set(names: &[String], choose: impl Fn(bool) -> bool) -> Result<()> {
    let all = all()?;
    for tweak in find(&all, names)? {
        let on = choose(tweak.is_on());
        prefs::set(&tweak.key, on)?;
        println!("{} is {}", tweak.title, if on { "on" } else { "off" });
    }
    if paused() { println!("Tweaks are paused, so run `radiantweaks resume` to use them.") }
    Ok(())
}

pub fn pause(paused: bool) -> Result<()> {
    prefs::set("paused", paused)?;
    println!("{}", if paused { "Every tweak is off. `radiantweaks resume` turns them back on." } else { "Tweaks are back on." });
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tweak(key: &str, title: &str) -> Tweak { Tweak { key: key.into(), title: title.into(), detail: String::new(), section: String::new(), on_by_default: false } }

    #[test]
    fn finds_by_key_or_title_and_suggests() {
        let all = [tweak("hideAddTabButton", "Hide Add Tab Button"), tweak("hideProfileButton", "Hide Profile Button")];
        let found = |name: &str| find(&all, &[name.to_string()]).map(|t| t[0].key.clone()).map_err(|e| e.to_string());
        assert_eq!(found("hideAddTabButton").unwrap(), "hideAddTabButton");
        assert_eq!(found("hide profile button").unwrap(), "hideProfileButton");
        assert!(found("profile").unwrap_err().contains("Did you mean Hide Profile Button?"));
        assert!(found("nothing").unwrap_err().contains("radiantweaks list"));
        assert!(found("").is_err());
    }
}
