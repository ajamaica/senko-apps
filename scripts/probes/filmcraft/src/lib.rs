//! Headless feasibility probe, not an app bridge or a production session API.
//! Uses the real FilmCraft engine with procedural media and no host file access.

#![forbid(unsafe_code)]

use filmcraft_engine::{EngineError, Result, Services, Session};
use serde_json::{Value, json};
use std::sync::Arc;

struct NoFiles;

impl Services for NoFiles {
    fn read_file(&self, _: &str) -> std::io::Result<Vec<u8>> {
        Err(std::io::ErrorKind::PermissionDenied.into())
    }

    fn write_file(&self, _: &str, _: &[u8]) -> std::io::Result<()> {
        Err(std::io::ErrorKind::PermissionDenied.into())
    }
}

/// Create a tiny, real two-second sequence with one generated copper clip.
/// This deliberately does not load the desktop demo or exercise ambient files.
pub fn sample_session() -> Result<Session> {
    let mut session = Session::new(Arc::new(NoFiles));
    session.execute("file.newProject", json!({"name":"Senko Videos probe"}))?;
    session.execute(
        "file.newSequence",
        json!({"name":"Sequence", "width":160, "height":90, "fps":24, "video":1, "audio":1}),
    )?;
    let item = session.execute(
        "file.newColorMatte",
        json!({"color":"#af451f", "seconds":2}),
    )?["item"]
        .as_u64()
        .ok_or_else(|| EngineError::Other("matte creation returned no item".into()))?;
    session.execute(
        "timeline.place",
        json!({"item":item, "track":"V1", "time":0, "video":true, "audio":false}),
    )?;
    Ok(session)
}

/// Exercise editing, undo/redo, native project serialization and CPU rendering.
/// Returns command metadata for the feature inventory, without exposing execution
/// through any native or agent interface.
pub fn probe() -> Result<Value> {
    let mut session = sample_session()?;
    let before = session.execute("sequence.inspect", json!({}))?;
    session.execute(
        "sequence.addEdit",
        json!({"time":session.sequence_rate().tick_of(24).0}),
    )?;
    let split = session.execute("sequence.inspect", json!({}))?;
    session.execute("edit.undo", json!({}))?;
    let undone = session.execute("sequence.inspect", json!({}))?;
    session.execute("edit.redo", json!({}))?;
    let bytes =
        filmcraft_format::encode_with_view(&session.project, Some(&session.project_view()), false);
    let loaded = filmcraft_format::decode(&bytes).map_err(|e| EngineError::Other(e.to_string()))?;
    let mut reopened = Session::new(Arc::new(NoFiles));
    reopened.project = Arc::new(loaded.project);
    if let Some(view) = loaded.view {
        reopened.restore_project_view(view);
    }
    let frame = reopened.try_render_program_at(1.0, filmcraft_engine::time::Tick::ZERO)?;
    let rgba = frame.to_rgba8();
    let commands = session.execute("command.list", json!({}))?;
    Ok(json!({
        "upstreamRevision":"0800a8b0aa4a703ba42172f415b45a61f8d8a5e1",
        "commandCount":commands.as_array().map_or(0, Vec::len),
        "ticksPerSecond":filmcraft_engine::time::TICKS_PER_SECOND,
        "clipsBefore":before["video"][0]["items"].as_array().map_or(0, Vec::len),
        "clipsAfterSplit":split["video"][0]["items"].as_array().map_or(0, Vec::len),
        "undoRestoredSequence":before == undone,
        "projectRoundTrip":reopened.project == session.project,
        "render":{"width":frame.w,"height":frame.h,"rgbaBytes":rgba.len(),"firstPixel":rgba.get(..4)},
        "commands":commands,
    }))
}
