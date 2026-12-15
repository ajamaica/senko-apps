use filmcraft_engine::time::FrameRate;
use serde_json::json;

#[test]
fn real_engine_edits_roundtrips_and_renders_without_the_desktop_ui() {
    let result = senko_filmcraft_probe::probe().expect("headless probe");
    assert_eq!(result["clipsBefore"], 1);
    assert_eq!(result["clipsAfterSplit"], 2);
    assert_eq!(result["undoRestoredSequence"], true);
    assert_eq!(result["projectRoundTrip"], true);
    assert_eq!(result["render"]["width"], 160);
    assert_eq!(result["render"]["height"], 90);
    assert_eq!(result["render"]["rgbaBytes"], 160 * 90 * 4);
    assert_eq!(result["render"]["firstPixel"], json!([175, 69, 31, 255]));
    assert_eq!(result["commandCount"], 693);
}

#[test]
fn fractional_frame_rates_keep_exact_integer_time() {
    for rate in [FrameRate::FPS_23_976, FrameRate::FPS_29_97] {
        let frame = 24 * 60 * 60 * 24;
        assert_eq!(rate.frame_at(rate.tick_of(frame)), frame);
    }
}

#[test]
fn trim_and_undo_restore_source_range_and_timeline_duration() {
    let mut session = senko_filmcraft_probe::sample_session().expect("session");
    let before = session
        .execute("sequence.inspect", json!({}))
        .expect("inspect");
    session
        .execute(
            "timeline.trim",
            json!({
                "clip":before["video"][0]["items"][0]["clip"],
                "edge":"out", "mode":"regular", "deltaFrames":-12,
            }),
        )
        .expect("trim");
    let trimmed = session
        .execute("sequence.inspect", json!({}))
        .expect("inspect");
    assert_eq!(trimmed["durationFrames"], 36);
    session.execute("edit.undo", json!({})).expect("undo");
    assert_eq!(
        session
            .execute("sequence.inspect", json!({}))
            .expect("inspect"),
        before
    );
}

#[test]
fn importing_ungranted_files_fails_without_mutating_the_project() {
    let mut session = senko_filmcraft_probe::sample_session().expect("session");
    let before = session.project.clone();
    assert!(
        session
            .execute("file.import", json!({"paths":["/not-granted.mp4"]}))
            .is_err()
    );
    assert_eq!(session.project, before);
}
