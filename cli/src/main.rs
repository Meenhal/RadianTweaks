mod files;
mod patch;
mod prefs;
mod tweaks;

use std::{
    io::{self, IsTerminal, Write},
    path::PathBuf,
    process::ExitCode,
};

use anyhow::{Result, bail};
use clap::{Parser, Subcommand};

/// Turn Radian tweaks on and off, and keep Radian and RadianTweaks up to date.
#[derive(Parser)]
#[command(name = "radiantweaks", version = option_env!("RADIANTWEAKS_VERSION").unwrap_or("built from source"), arg_required_else_help = true)]
struct Cli {
    /// Answer yes to every question
    #[arg(short, long, global = true)]
    yes: bool,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// List the tweaks and whether each is on
    #[command(visible_alias = "ls")]
    List,
    /// Turn tweaks on, by key or title
    #[command(visible_alias = "enable")]
    On { #[arg(required = true, value_name = "TWEAK")] tweaks: Vec<String> },
    /// Turn tweaks off, by key or title
    #[command(visible_alias = "disable")]
    Off { #[arg(required = true, value_name = "TWEAK")] tweaks: Vec<String> },
    /// Turn each tweak on if it's off, and off if it's on
    Toggle { #[arg(required = true, value_name = "TWEAK")] tweaks: Vec<String> },
    /// Turn every tweak off, until `radiantweaks resume`
    Pause,
    /// Turn the tweaks back on as they were
    Resume,
    /// Show versions and which tweaks are on
    Status,
    /// Find problems and fix them
    Doctor,
    /// Save which tweaks are on to a file, or print them
    Export { path: Option<PathBuf> },
    /// Load a file made by `radiantweaks export`
    Import { path: PathBuf },
    /// Install the latest RadianTweaks release
    Update,
    /// Check for a new Radian, and let it update itself
    UpdateRadian,
    /// Put the original Radian back
    #[command(visible_alias = "uninstall")]
    Restore {
        /// Also delete RadianTweaks and its settings
        #[arg(long)]
        purge: bool,
    },
}

unsafe extern "C" {
    fn signal(signal: i32, handler: usize) -> usize;
}

fn main() -> ExitCode {
    // `radiantweaks list | head` ends quietly, like other commands. 13 is SIGPIPE, 0 its default.
    unsafe { signal(13, 0) };
    let cli = Cli::parse();
    match run(cli.command, cli.yes) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("{error:#}");
            ExitCode::FAILURE
        }
    }
}

fn run(command: Command, yes: bool) -> Result<()> {
    match command {
        Command::List => tweaks::list(),
        Command::On { tweaks } => tweaks::set(&tweaks, |_| true),
        Command::Off { tweaks } => tweaks::set(&tweaks, |_| false),
        Command::Toggle { tweaks } => tweaks::set(&tweaks, |on| !on),
        Command::Pause => tweaks::pause(true),
        Command::Resume => tweaks::pause(false),
        Command::Status => status(),
        Command::Doctor => doctor(yes),
        Command::Export { path } => files::export(path),
        Command::Import { path } => files::import(&path),
        Command::Update => {
            patch::run(&["self-update"])?;
            patch::run(&["apply"])
        }
        Command::UpdateRadian => {
            confirm("Radian reopens without tweaks to check for updates, and gets them back when it's done. Continue?", yes)?;
            patch::run(&["update-radian", "--relaunch"])
        }
        Command::Restore { purge } => {
            confirm(if purge { "This removes RadianTweaks and its settings, and relaunches Radian. Continue?" }
                    else { "This takes the tweaks out of Radian and relaunches it. Continue?" }, yes)?;
            let mut arguments = vec!["uninstall"];
            if patch::status()?.open { arguments.push("--relaunch") }
            if purge { arguments.push("--purge") }
            patch::run(&arguments)
        }
    }
}

fn status() -> Result<()> {
    let status = patch::status()?;
    println!("Radian        {}", status.radian.as_deref().unwrap_or("not found"));
    println!("RadianTweaks  {}", status.installed.as_deref().unwrap_or("built from source"));
    println!("In Radian     {}", if status.patched { "yes" } else { "no" });
    if let Some(staged) = status.staged { println!("Waiting       {staged}, until Radian quits") }
    if patch::safe_mode() { println!("Safe mode     on, because Radian crashed twice") }
    println!();
    tweaks::list()
}

fn doctor(yes: bool) -> Result<()> {
    let status = patch::status()?;
    let Some(radian) = status.radian else { bail!("There's no Radian at {}. Install it, then try again.", status.app) };
    if !status.patched {
        println!("RadianTweaks isn't in Radian {radian}.");
        confirm("Put it back?", yes)?;
        return patch::run(if status.open { &["install", "--relaunch"] } else { &["install"] });
    }
    if patch::safe_mode() {
        println!("Radian crashed twice, so the tweaks are off. Turn safe mode off in Radian's Settings > Tweaks.");
        return Ok(());
    }
    println!("No problems found.");
    Ok(())
}

fn confirm(question: &str, yes: bool) -> Result<()> {
    if yes { return Ok(()) }
    if !io::stdin().is_terminal() { bail!("{question} Add --yes to go ahead.") }
    print!("{question} [y/N] ");
    io::stdout().flush()?;
    let mut answer = String::new();
    io::stdin().read_line(&mut answer)?;
    if answer.trim().to_lowercase().starts_with('y') { Ok(()) } else { bail!("Nothing changed.") }
}
